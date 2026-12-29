# frozen_string_literal: true

require "roo"
require "tempfile"

# Flexible .xlsx parser using Roo.
# Reads SpendVibe workbooks (Summary, SBI, HDFC, Janata Sahakari)
# AND gracefully handles manual edits made in Excel or Google Sheets.
class XlsxParser
  def self.parse_binary(binary_bytes)
    Tempfile.create([ "spendvibe_read_", ".xlsx" ], binmode: true) do |tf|
      tf.write(binary_bytes)
      tf.flush
      parse_file(tf.path)
    end
  end

  def self.parse_file(path)
    xlsx = Roo::Spreadsheet.open(path, extension: :xlsx)
    opening_balances = SpendVibeConstants::BANK_NAMES.index_with { 0.0 }
    transactions = []
    sheets_found = []
    warnings = []
    used_ids = Set.new

    xlsx.sheets.each do |sheet_name|
      clean_name = sheet_name.to_s.strip
      next if %w[summary dashboard].include?(clean_name.downcase)

      bank_id = SpendVibeConstants.match_bank_name(clean_name)
      next unless bank_id

      sheets_found << bank_id
      sheet = xlsx.sheet(sheet_name)
      opening_balances[bank_id] = find_opening_balance(sheet)

      mapping = detect_header_mapping(sheet)
      unless mapping
        warnings << "Could not detect transaction headers in sheet '#{clean_name}'."
        next
      end

      header_row = mapping[:header_row]
      cols = mapping[:cols]

      ((header_row + 1)..sheet.last_row.to_i).each do |r|
        row_data = extract_row(sheet, r, cols)
        next unless row_data

        id = row_data[:id]
        id = SpendVibeConstants.generate_id if id.blank? || used_ids.include?(id)
        id = SpendVibeConstants.generate_id while used_ids.include?(id)
        used_ids.add(id)

        transactions << row_data.merge(
          id: id,
          bank: bank_id,
          created_at: "#{row_data[:date]}T00:00:#{format('%02d', r % 60)}.000Z"
        )
      end
    end

    missing = SpendVibeConstants::BANK_NAMES - sheets_found
    if missing.any? && sheets_found.any?
      warnings << "Missing sheet(s): #{missing.join(', ')}. They will be added on next save."
    end

    {
      opening_balances: opening_balances,
      transactions: SpendVibeConstants.sort_transactions(transactions),
      sheets_found: sheets_found,
      warnings: warnings
    }
  end

  def self.find_opening_balance(sheet)
    last_scan = [ 10, sheet.last_row.to_i ].min
    (1..last_scan).each do |r|
      last_col = [ 12, sheet.last_column.to_i ].min
      (1..last_col).each do |c|
        txt = sheet.cell(r, c).to_s.strip.downcase
        next unless txt == "opening balance" || txt.start_with?("opening bal")

        below = r + 1 <= sheet.last_row.to_i ? sheet.cell(r + 1, c) : nil
        right = c + 1 <= sheet.last_column.to_i ? sheet.cell(r, c + 1) : nil
        if below.present? && below.to_s.strip.downcase != "opening balance"
          return SpendVibeConstants.parse_flexible_number(below)
        elsif right.present?
          return SpendVibeConstants.parse_flexible_number(right)
        end
      end
    end
    0.0
  end

  def self.detect_header_mapping(sheet)
    max_scan = [ 20, sheet.last_row.to_i ].min
    max_col = [ 20, sheet.last_column.to_i ].min

    (1..max_scan).each do |r|
      cols = {}
      (1..max_col).each do |c|
        h = sheet.cell(r, c).to_s.downcase.gsub(/\s+/, " ").strip
        next if h.blank?

        if %w[id tx\ id transaction\ id].include?(h)
          cols[:id] = c
        elsif h == "date" || h.include?("txn date") || h.include?("transaction date")
          cols[:date] = c
        elsif %w[type tx\ type].include?(h)
          cols[:type] = c
        elsif h.include?("category")
          cols[:category] = c
        elsif h.include?("description") || h.include?("narration") || h.include?("particular") || h == "merchant" || h == "details"
          cols[:description] = c
        elsif h.include?("mode") || h.include?("payment") || h.include?("method")
          cols[:mode] = c
        elsif h.start_with?("income") || h.start_with?("credit") || h.include?("deposit") || h == "cr"
          cols[:income] = c
        elsif h.start_with?("expense") || h.start_with?("debit") || h.include?("withdraw") || h == "dr"
          cols[:expense] = c
        elsif h == "amount" || h.start_with?("amount ")
          cols[:amount] = c
        elsif h.include?("note") || h.include?("remark") || h.include?("memo")
          cols[:notes] = c
        end
      end

      has_date = cols[:date].present?
      has_money = cols[:income].present? || cols[:expense].present? || cols[:amount].present?
      return { header_row: r, cols: cols } if has_date && has_money
    end

    nil
  end

  def self.extract_row(sheet, r, cols)
    raw_desc = cols[:description] ? sheet.cell(r, cols[:description]).to_s.strip : ""
    raw_cat = cols[:category] ? sheet.cell(r, cols[:category]).to_s.strip : ""
    raw_type = cols[:type] ? sheet.cell(r, cols[:type]).to_s.strip : ""
    raw_mode = cols[:mode] ? sheet.cell(r, cols[:mode]).to_s.strip : ""
    raw_notes = cols[:notes] ? sheet.cell(r, cols[:notes]).to_s.strip : ""
    raw_id = cols[:id] ? sheet.cell(r, cols[:id]).to_s.strip : ""

    return nil if %w[TOTAL GRAND\ TOTAL].include?(raw_desc.upcase) || raw_cat.upcase == "TOTAL" || raw_type.upcase == "TOTAL"

    date = SpendVibeConstants.parse_flexible_date(cols[:date] ? sheet.cell(r, cols[:date]) : nil)
    return nil unless date

    inc_amt = cols[:income] ? SpendVibeConstants.parse_flexible_number(sheet.cell(r, cols[:income])).abs : 0.0
    exp_amt = cols[:expense] ? SpendVibeConstants.parse_flexible_number(sheet.cell(r, cols[:expense])).abs : 0.0
    gen_amt = cols[:amount] ? SpendVibeConstants.parse_flexible_number(sheet.cell(r, cols[:amount])) : 0.0

    type = "Expense"
    amount = 0.0

    if inc_amt > 0 && exp_amt.zero?
      type = "Income"
      amount = inc_amt
    elsif exp_amt > 0 && inc_amt.zero?
      type = "Expense"
      amount = exp_amt
    elsif inc_amt > 0 || exp_amt > 0
      if raw_type.downcase.include?("inc") || raw_type.downcase.include?("cr")
        type = "Income"
        amount = inc_amt > 0 ? inc_amt : exp_amt
      else
        type = exp_amt >= inc_amt ? "Expense" : "Income"
        amount = [ exp_amt, inc_amt ].max
      end
    elsif gen_amt != 0
      tl = raw_type.downcase
      if tl.include?("inc") || tl.include?("cr") || tl.include?("dep")
        type = "Income"
        amount = gen_amt.abs
      elsif tl.include?("exp") || tl.include?("dr") || tl.include?("deb") || gen_amt < 0
        type = "Expense"
        amount = gen_amt.abs
      else
        type = "Income"
        amount = gen_amt.abs
      end
    end

    amount = SpendVibeConstants.round_money(amount)
    return nil if amount <= 0

    {
      id: raw_id,
      date: date.strftime("%Y-%m-%d"),
      type: type,
      category: raw_cat.presence || (type == "Income" ? "Other Income" : "Other Expense"),
      description: raw_desc.presence || raw_cat.presence || type,
      mode: raw_mode.presence || "UPI",
      amount: amount,
      notes: raw_notes
    }
  end
end
