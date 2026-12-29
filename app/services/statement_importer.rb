# frozen_string_literal: true

require "csv"
require "roo"
require "tempfile"
require "securerandom"

# Smart .xlsx & .csv bank statement importer for SBI, HDFC, Janata Sahakari & generic banks.
# Features preamble-skipping header detection, Indian narration auto-categorization,
# payment mode detection, and 1-to-1 duplicate tagging.
class StatementImporter
  MODE_RULES = [
    [ /\bUPI\b|@OK|@YBL|@IBL|@AXL|@PAYTM|GOOGLEPAY|GPAY|PHONEPE|BHIM/i, "UPI" ],
    [ /\b(NEFT|IMPS|RTGS|IFT)\b/i, "NEFT / IMPS" ],
    [ /\b(NACH|ACH|ECS|AUTODEBIT|AUTO[\s-]*DEBIT|MANDATE|\bSI\b)/i, "Auto-Debit" ],
    [ /\b(ATM|CASH\s*WDL|CASH\s*DEPOSIT|CDM|CR\s*CASH|SELF)\b/i, "Cash" ],
    [ /\b(CHQ|CHEQUE|CLG|CLEARING)\b/i, "Cheque" ],
    [ /\b(CREDIT\s*CARD|CC\s*PMT|\bCRED\b)/i, "Credit Card" ],
    [ /\b(POS|DEBIT\s*CARD|ECOM|CARD\s*TXN)\b/i, "Debit Card" ],
    [ /\b(NET\s*BANK|INB|MBK|MOBILE\s*BANK)\b/i, "Net Banking" ]
  ].freeze

  INCOME_CAT_RULES = [
    [ /\b(SALARY|\bSAL\b|PAYROLL|STIPEND)\b/i, "Salary" ],
    [ /\b(INT\.?\s*PD|INTEREST|SB\s*INT|FD\s*INT|INT\s*CR)\b/i, "Bank Interest" ],
    [ /\b(DIVIDEND|\bDIV\b|IDCW)\b/i, "Dividend" ],
    [ /\b(REFUND|CASHBACK|REVERSAL|\bREV\b|CHARGEBACK)\b/i, "Refund / Cashback" ],
    [ /\b(RENT|LEASE)\b/i, "Rental Income" ],
    [ /\b(BONUS|INCENTIVE|REWARD)\b/i, "Bonus" ],
    [ /\b(FREELANCE|CONSULT|INVOICE)\b/i, "Freelance" ]
  ].freeze

  EXPENSE_CAT_RULES = [
    [ /\b(SWIGGY|ZOMATO|DOMINOS|MCDONALD|KFC|BURGER|CAFE|STARBUCKS|RESTAURANT|HOTEL|FOOD|PIZZA|BAKERY|\bTEA\b|COFFEE)\b/i, "Food & Dining" ],
    [ /\b(DMART|D-MART|BIGBASKET|BLINKIT|ZEPTO|INSTAMART|GROFER|GROCER|SUPERMARKET|VEGETABLE|MILK|DAIRY|RELIANCE\s*FRESH|MORE\s*RETAIL|SPENCER)\b/i, "Groceries" ],
    [ /\b(MSEDCL|BESCOM|MAHADISCOM|ELECTRIC|TATA\s*POWER|ADANI\s*ELEC|\bGAS\b|MAHANAGAR|IGL|WATER|BROADBAND|ACT\s*FIBER|AIRTEL|JIO|VODAFONE|\bVI\b|RECHARGE|POSTPAID|PREPAID|DTH|TATA\s*PLAY|BILLPAY|BBPS|UTILITY)\b/i, "Bills & Utilities" ],
    [ /\b(\bRENT\b|NOBROKER|HOUSE\s*RENT|LANDLORD)\b/i, "Rent" ],
    [ /\b(UBER|\bOLA\b|RAPIDO|IRCTC|RAILWAY|METRO|PETROL|DIESEL|FUEL|HPCL|BPCL|IOCL|INDIAN\s*OIL|SHELL|FASTAG|TOLL|PARKING)\b/i, "Transport & Fuel" ],
    [ /\b(AMAZON|FLIPKART|MYNTRA|AJIO|MEESHO|NYKAA|TATA\s*CLIQ|ZUDIO|WESTSIDE|DECATHLON|IKEA|CROMA|RELIANCE\s*DIGITAL)\b/i, "Shopping" ],
    [ /\b(APOLLO|PHARMACY|PHARMEASY|1MG|NETMEDS|HOSPITAL|CLINIC|DOCTOR|MEDICAL|PATHOLOGY|LAB|DIAGNOSTIC|DENTAL|HEALTH)\b/i, "Health & Medical" ],
    [ /\b(\bEMI\b|LOAN|HOME\s*LOAN|CAR\s*LOAN|BAJAJ\s*FIN|HDFC\s*LTD|CREDIT\s*CARD\s*BILL|\bCRED\b)\b/i, "EMI / Loan" ],
    [ /\b(\bSIP\b|MUTUAL\s*FUND|ZERODHA|GROWW|UPSTOX|INDMONEY|KUVERA|\bCOIN\b|\bPPF\b|\bNPS\b|\bEPF\b|BSE|NSE|CDSL|NSDL|DEMAT|ICCL|CLEARING\s*CORP)\b/i, "Investments" ],
    [ /\b(NETFLIX|SPOTIFY|AMAZON\s*PRIME|HOTSTAR|DISNEY|YOUTUBE|BOOKMYSHOW|PVR|INOX|MOVIE|SONYLIV|ZEE5|APPLE\.COM)\b/i, "Entertainment" ],
    [ /\b(MAKEMYTRIP|MMT|GOIBIBO|CLEARTRIP|EASEMYTRIP|INDIGO|AIR\s*INDIA|VISTARA|AKASA|AGODA|AIRBNB|OYO|FLIGHT|HOTEL\s*BOOK)\b/i, "Travel" ],
    [ /\b(SCHOOL|COLLEGE|TUITION|COURSE|UDEMY|COURSERA|\bFEES\b|BOOKS|EDUCATION)\b/i, "Education" ]
  ].freeze

  class ParseError < StandardError; end

  def self.parse_upload(uploaded_file, default_bank: "SBI", existing_transactions: [])
    filename = uploaded_file.original_filename.to_s
    lower = filename.downcase

    if lower.end_with?(".xls") && !lower.end_with?(".xlsx")
      raise ParseError, "Legacy .xls format isn't supported. Open the file in Excel or Google Sheets, save as .xlsx or .csv, and upload again."
    end

    file_bank_hint = detect_bank_hint(filename)
    fallback_bank = file_bank_hint || default_bank.presence || "SBI"
    parsed_rows = []
    detected_bank = fallback_bank
    sheets_scanned = []

    if lower.end_with?(".csv") || lower.end_with?(".txt")
      raw = uploaded_file.read.to_s.force_encoding("UTF-8").scrub
      matrix = parse_csv_matrix(raw)
      preamble = matrix.first(15).map { |r| r.join(" ") }.join(" ")
      detected_bank = file_bank_hint || detect_bank_hint(preamble) || fallback_bank
      res = parse_matrix(matrix, detected_bank, filename)
      raise ParseError, "Could not find Date and Debit/Credit/Amount columns in this CSV file." unless res[:detected_header]
      parsed_rows = res[:rows]
      sheets_scanned << filename
    elsif lower.end_with?(".xlsx")
      Tempfile.create([ "spendvibe_imp_", ".xlsx" ], binmode: true) do |tf|
        tf.write(uploaded_file.read)
        tf.flush
        xlsx = Roo::Spreadsheet.open(tf.path, extension: :xlsx)
        first_bank = nil

        xlsx.sheets.each do |sheet_name|
          clean_sheet = sheet_name.to_s.strip
          next if %w[summary dashboard].include?(clean_sheet.downcase)

          sheet = xlsx.sheet(sheet_name)
          matrix = sheet_to_matrix(sheet)
          preamble = matrix.first(15).map { |r| r.map(&:to_s).join(" ") }.join(" ")
          sheet_bank = SpendVibeConstants.match_bank_name(clean_sheet) ||
                       file_bank_hint ||
                       detect_bank_hint(preamble) ||
                       fallback_bank

          res = parse_matrix(matrix, sheet_bank, clean_sheet)
          if res[:detected_header] && res[:rows].any?
            first_bank ||= sheet_bank
            sheets_scanned << clean_sheet
            parsed_rows.concat(res[:rows])
          end
        end

        detected_bank = first_bank if first_bank
      end
      if parsed_rows.empty?
        raise ParseError, "No valid transactions found in this .xlsx file. Check that it has Date and Income/Expense (or Debit/Credit/Amount) columns."
      end
    else
      raise ParseError, "Unsupported file type. Upload an .xlsx or .csv bank statement."
    end

    {
      file_name: filename,
      detected_bank: detected_bank,
      sheets_scanned: sheets_scanned,
      rows: tag_duplicates(parsed_rows, existing_transactions)
    }
  end

  def self.detect_bank_hint(text)
    s = text.to_s.downcase
    return nil if s.blank?
    return "Janata Sahakari" if s.include?("janata") || s.include?("sahakari") || s.include?("jsb")
    return "HDFC" if s.include?("hdfc")
    return "SBI" if s.include?("sbi") || s.include?("state bank")
    nil
  end

  def self.detect_mode(narration, explicit_mode = nil)
    return explicit_mode if explicit_mode.present? && SpendVibeConstants::PAYMENT_MODES.include?(explicit_mode)
    text = narration.to_s
    MODE_RULES.each { |re, mode| return mode if text.match?(re) }
    explicit_mode.presence || "UPI"
  end

  def self.detect_category(narration, type, explicit_cat = nil)
    return explicit_cat.strip if explicit_cat.present?
    text = narration.to_s
    rules = type == "Income" ? INCOME_CAT_RULES : EXPENSE_CAT_RULES
    rules.each { |re, cat| return cat if text.match?(re) }
    type == "Income" ? "Other Income" : "Other Expense"
  end

  def self.parse_csv_matrix(text)
    clean = text.to_s.sub(/\A\xEF\xBB\xBF/, "")
    sample = clean.lines.first(10).join
    commas = sample.count(",")
    tabs = sample.count("\t")
    semis = sample.count(";")
    sep = ","
    sep = "\t" if tabs > commas && tabs > semis
    sep = ";" if semis > commas && semis > tabs

    CSV.parse(clean, col_sep: sep, liberal_parsing: true).map { |row| row.map { |c| c.to_s.strip } }
  rescue CSV::MalformedCSVError
    clean.lines.map { |l| l.chomp.split(sep).map(&:strip) }
  end

  def self.sheet_to_matrix(sheet)
    last_row = sheet.last_row.to_i
    last_col = [ 25, sheet.last_column.to_i ].min
    return [] if last_row.zero? || last_col.zero?
    (1..last_row).map do |r|
      (1..last_col).map { |c| sheet.cell(r, c) }
    end
  end

  def self.normalize_header(val)
    val.to_s.downcase.gsub(/[_\-.\/\\():]+/, " ").gsub(/\s+/, " ").strip
  end

  def self.detect_header(matrix)
    best = nil
    matrix.first(35).each_with_index do |row, r|
      cols = {}
      score = 0

      row.first(25).each_with_index do |raw, c|
        h = normalize_header(raw)
        next if h.blank?

        if cols[:id].nil? && %w[id tx\ id transaction\ id].include?(h)
          cols[:id] = c; score += 1
        elsif cols[:date].nil? && (h == "date" || h.include?("txn date") || h.include?("transaction date") || h == "tran date" || h == "posting date")
          cols[:date] = c; score += 4
        elsif cols[:value_date].nil? && %w[value\ date val\ date value\ dt].include?(h)
          cols[:value_date] = c; score += 1
        elsif cols[:description].nil? && (h.include?("narration") || h.include?("description") || h.include?("particular") || h == "details" || h.include?("transaction detail") || h == "merchant")
          cols[:description] = c; score += 3
        elsif cols[:notes].nil? && (h.include?("ref no") || h.include?("chq") || h.include?("cheque") || h.include?("utr") || h.include?("note") || h.include?("remark") || h == "memo")
          cols[:notes] = c; score += 1
        elsif cols[:category].nil? && h.include?("category")
          cols[:category] = c; score += 2
        elsif cols[:mode].nil? && (h.include?("payment mode") || h == "mode" || h.include?("payment method") || h == "channel")
          cols[:mode] = c; score += 1
        elsif cols[:type].nil? && %w[type tx\ type dr\ cr cr\ dr debit\ credit indicator].include?(h)
          cols[:type] = c; score += 2
        elsif cols[:debit].nil? && (h.include?("debit") || h.include?("withdrawal") || h.include?("expense") || %w[dr dr\ amt dr\ amount paid\ out spent].include?(h))
          cols[:debit] = c; score += 3
        elsif cols[:credit].nil? && (h.include?("credit") || h.include?("deposit") || h.include?("income") || %w[cr cr\ amt cr\ amount paid\ in received].include?(h))
          cols[:credit] = c; score += 3
        elsif cols[:amount].nil? && (h == "amount" || h.start_with?("amount ") || h == "txn amount" || h == "transaction amount")
          cols[:amount] = c; score += 3
        end
      end

      if cols[:date].nil? && !cols[:value_date].nil?
        cols[:date] = cols[:value_date]
        score += 3
      end

      has_money = !cols[:debit].nil? || !cols[:credit].nil? || !cols[:amount].nil?
      if !cols[:date].nil? && has_money && score >= 6
        best = { header_row: r, cols: cols, score: score } if best.nil? || score > best[:score]
      end
    end
    best
  end

  def self.parse_matrix(matrix, bank_id, source_label)
    detected = detect_header(matrix)
    return { rows: [], detected_header: false } unless detected

    cols = detected[:cols]
    rows = []

    ((detected[:header_row] + 1)...matrix.size).each do |r|
      line = matrix[r] || []
      next if line.empty?

      raw_desc = cols[:description] ? line[cols[:description]].to_s.strip : ""
      raw_cat = cols[:category] ? line[cols[:category]].to_s.strip : ""
      raw_type = cols[:type] ? line[cols[:type]].to_s.strip : ""
      raw_mode = cols[:mode] ? line[cols[:mode]].to_s.strip : ""
      raw_notes = cols[:notes] ? line[cols[:notes]].to_s.strip : ""
      raw_id = cols[:id] ? line[cols[:id]].to_s.strip : ""

      ud = raw_desc.upcase
      next if %w[TOTAL GRAND\ TOTAL].include?(ud) ||
              ud.start_with?("OPENING BALANCE", "CLOSING BALANCE", "BROUGHT FORWARD", "CARRIED FORWARD", "END OF STATEMENT") ||
              ud.include?("STATEMENT SUMMARY") ||
              raw_cat.upcase == "TOTAL" || raw_type.upcase == "TOTAL"

      date = SpendVibeConstants.parse_flexible_date(line[cols[:date]])
      next unless date

      debit = cols[:debit] ? SpendVibeConstants.parse_flexible_number(line[cols[:debit]]).abs : 0.0
      credit = cols[:credit] ? SpendVibeConstants.parse_flexible_number(line[cols[:credit]]).abs : 0.0
      gen_amt = cols[:amount] ? SpendVibeConstants.parse_flexible_number(line[cols[:amount]]) : 0.0

      type = "Expense"
      amount = 0.0

      if credit > 0 && debit.zero?
        type = "Income"; amount = credit
      elsif debit > 0 && credit.zero?
        type = "Expense"; amount = debit
      elsif credit > 0 && debit > 0
        tl = raw_type.downcase
        if tl.include?("inc") || tl.include?("cr") || tl.include?("dep")
          type = "Income"; amount = credit
        else
          type = debit >= credit ? "Expense" : "Income"
          amount = [ debit, credit ].max
        end
      elsif gen_amt != 0
        tl = raw_type.downcase.strip
        raw_amt_s = line[cols[:amount]].to_s.downcase
        if tl == "cr" || tl.include?("credit") || tl.include?("inc") || tl.include?("dep") || raw_amt_s.match?(/\bcr\b/)
          type = "Income"; amount = gen_amt.abs
        elsif tl == "dr" || tl.include?("debit") || tl.include?("exp") || tl.include?("wdl") || raw_amt_s.match?(/\bdr\b/)
          type = "Expense"; amount = gen_amt.abs
        elsif gen_amt < 0
          type = "Expense"; amount = gen_amt.abs
        else
          type = "Expense"; amount = gen_amt.abs
        end
      end

      amount = SpendVibeConstants.round_money(amount)
      next if amount <= 0

      combined = "#{raw_desc} #{raw_notes}"
      category = detect_category(combined, type, raw_cat)
      mode = detect_mode(combined, raw_mode)
      desc = raw_desc.gsub(/\s+/, " ").gsub(/\A[\s\-\/:|]+|[\s\-\/:|]+\z/, "").strip
      desc = category if desc.blank?
      notes = (%w[0 -].include?(raw_notes) ? "" : raw_notes)[0, 300]

      rows << {
        "temp_id" => "imp_#{rows.size}_#{SecureRandom.hex(2)}",
        "source_id" => raw_id,
        "bank" => bank_id,
        "date" => date.strftime("%Y-%m-%d"),
        "type" => type,
        "category" => category,
        "mode" => mode,
        "description" => desc[0, 140],
        "notes" => notes.to_s,
        "amount" => amount,
        "source_sheet" => source_label,
        "dup_status" => "new",
        "selected" => true
      }
    end

    { rows: rows, detected_header: true }
  end

  def self.tag_duplicates(rows, existing_transactions)
    existing_ids = existing_transactions.map { |t| t[:id] || t["id"] }.compact.to_set
    pool = existing_transactions.map do |t|
      {
        bank: t[:bank] || t["bank"],
        date: (t[:date] || t["date"]).to_s,
        type: t[:type] || t["type"],
        amount: SpendVibeConstants.round_money(t[:amount] || t["amount"]),
        used: false
      }
    end

    rows.map do |row|
      src_id = row["source_id"].to_s
      if src_id.present? && existing_ids.include?(src_id)
        next row.merge("dup_status" => "duplicate", "selected" => false)
      end

      row_amt = SpendVibeConstants.round_money(row["amount"])
      exact = pool.find do |p|
        !p[:used] &&
          p[:bank] == row["bank"] &&
          p[:date] == row["date"] &&
          p[:type] == row["type"] &&
          (p[:amount] - row_amt).abs < 0.01
      end

      if exact
        exact[:used] = true
        next row.merge("dup_status" => "duplicate", "selected" => false)
      end

      row_date = Date.parse(row["date"]) rescue nil
      similar = row_date && pool.find do |p|
        next false if p[:used]
        next false unless p[:bank] == row["bank"] && p[:type] == row["type"] && (p[:amount] - row_amt).abs < 0.01
        p_date = Date.parse(p[:date]) rescue nil
        p_date && (p_date - row_date).abs <= 2
      end

      if similar
        row.merge("dup_status" => "similar", "selected" => true)
      else
        row.merge("dup_status" => "new", "selected" => true)
      end
    end
  end
end
