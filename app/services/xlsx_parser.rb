# frozen_string_literal: true

require "roo"
require "tempfile"

# Reads any multi-sheet SpendVibe .xlsx workbook (including custom bank account sheets)
# so Pull from Drive can cleanly merge into PostgreSQL.
class XlsxParser
  SKIP_SHEETS = %w[summary dashboard categories budgets overview opening\ balances].freeze

  def self.parse_binary(binary_bytes)
    Tempfile.create([ "spendvibe_pull_", ".xlsx" ], binmode: true) do |tf|
      tf.write(binary_bytes)
      tf.flush
      parse_file(tf.path)
    end
  end

  def self.parse_file(path)
    xlsx = Roo::Spreadsheet.open(path, extension: :xlsx)
    sheets = []
    yearly_opening_balances = []

    xlsx.sheets.each do |sheet_name|
      clean_name = sheet_name.to_s.strip
      if clean_name.downcase == "opening balances"
        yearly_opening_balances.concat(parse_opening_balances_sheet(xlsx.sheet(sheet_name)))
        next
      end
      next if SKIP_SHEETS.include?(clean_name.downcase)

      sheet = xlsx.sheet(sheet_name)
      next if sheet.last_row.to_i < 2

      opening_balance = find_opening_balance(sheet)
      mapping = detect_header_mapping(sheet)
      next unless mapping

      rows = []
      ((mapping[:header_row] + 1)..sheet.last_row.to_i).each do |r|
        extracted = extract_row(sheet, r, mapping[:cols])
        rows << extracted if extracted
      end

      sheets << {
        sheet_name: clean_name,
        opening_balance: opening_balance,
        rows: rows
      }
    end

    { sheets: sheets, yearly_opening_balances: yearly_opening_balances }
  end

  def self.parse_opening_balances_sheet(sheet)
    return [] if sheet.last_row.to_i < 2

    hdr_row = nil
    cols = {}
    (1..[ 10, sheet.last_row.to_i ].min).each do |r|
      row_cols = {}
      (1..[ 10, sheet.last_column.to_i ].min).each do |c|
        h = sheet.cell(r, c).to_s.downcase.strip
        row_cols[:year] = c if h == "year"
        row_cols[:account] = c if h.include?("account") || h.include?("sheet")
        row_cols[:opening_balance] = c if h.include?("opening")
        row_cols[:notes] = c if h.include?("note")
      end
      if row_cols[:year] && row_cols[:account] && row_cols[:opening_balance]
        hdr_row = r
        cols = row_cols
        break
      end
    end
    return [] unless hdr_row

    result = []
    ((hdr_row + 1)..sheet.last_row.to_i).each do |r|
      yr = sheet.cell(r, cols[:year]).to_i
      acct_label = sheet.cell(r, cols[:account]).to_s.strip
      next if yr < 2000 || yr > 2100 || acct_label.blank?

      bal = SpendVibeConstants.parse_flexible_number(sheet.cell(r, cols[:opening_balance]))
      notes = cols[:notes] ? sheet.cell(r, cols[:notes]).to_s.strip.presence : nil
      result << { year: yr, account_label: acct_label, opening_balance: bal, notes: notes }
    end
    result
  end

  def self.find_opening_balance(sheet)
    last_scan = [ 10, sheet.last_row.to_i ].min
    (1..last_scan).each do |r|
      (1..[ 12, sheet.last_column.to_i ].min).each do |c|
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
      return { header_row: r, cols: cols } if cols[:date] && (cols[:income] || cols[:expense] || cols[:amount])
    end
    nil
  end

  def self.extract_row(sheet, r, cols)
    raw_desc = cols[:description] ? sheet.cell(r, cols[:description]).to_s.strip : ""
    raw_cat = cols[:category] ? sheet.cell(r, cols[:category]).to_s.strip : ""
    raw_type = cols[:type] ? sheet.cell(r, cols[:type]).to_s.strip : ""
    return nil if %w[TOTAL GRAND\ TOTAL].include?(raw_desc.upcase) || raw_cat.upcase == "TOTAL" || raw_type.upcase == "TOTAL"

    date = SpendVibeConstants.parse_flexible_date(sheet.cell(r, cols[:date]))
    return nil unless date

    inc = cols[:income] ? SpendVibeConstants.parse_flexible_number(sheet.cell(r, cols[:income])).abs : 0.0
    exp = cols[:expense] ? SpendVibeConstants.parse_flexible_number(sheet.cell(r, cols[:expense])).abs : 0.0
    gen = cols[:amount] ? SpendVibeConstants.parse_flexible_number(sheet.cell(r, cols[:amount])) : 0.0

    tx_type = "expense"
    amount = 0.0
    if inc > 0 && exp.zero?
      tx_type = "income"; amount = inc
    elsif exp > 0 && inc.zero?
      tx_type = "expense"; amount = exp
    elsif inc > 0 || exp > 0
      tx_type = raw_type.downcase.include?("inc") ? "income" : "expense"
      amount = tx_type == "income" ? inc : exp
    elsif gen != 0
      tl = raw_type.downcase
      tx_type = (tl.include?("inc") || tl.include?("cr") || tl.include?("dep")) ? "income" : "expense"
      amount = gen.abs
    end
    amount = SpendVibeConstants.round_money(amount)
    return nil if amount <= 0

    {
      external_uid: cols[:id] ? sheet.cell(r, cols[:id]).to_s.strip : "",
      tx_date: date,
      tx_type: tx_type,
      category: raw_cat.presence || (tx_type == "income" ? "Other Income" : "Other Expense"),
      description: raw_desc.presence || raw_cat.presence || tx_type.capitalize,
      mode: cols[:mode] ? sheet.cell(r, cols[:mode]).to_s.strip : "",
      amount: amount,
      notes: cols[:notes] ? sheet.cell(r, cols[:notes]).to_s.strip : ""
    }
  end
end
