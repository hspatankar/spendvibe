# frozen_string_literal: true

require "csv"
require "roo"
require "tempfile"
require "securerandom"

# Smart .xlsx & .csv bank statement importer matched directly against PostgreSQL
# BankAccounts, IncomeTypes, ExpenseTypes, PaymentModes, and Transactions.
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
    [ /\b(RENT|NOBROKER|HOUSE\s*RENT|LANDLORD)\b/i, "Rent" ],
    [ /\b(UBER|\bOLA\b|RAPIDO|IRCTC|RAILWAY|METRO|PETROL|DIESEL|FUEL|HPCL|BPCL|IOCL|INDIAN\s*OIL|SHELL|FASTAG|TOLL|PARKING)\b/i, "Transport & Fuel" ],
    [ /\b(AMAZON|FLIPKART|MYNTRA|AJIO|MEESHO|NYKAA|TATA\s*CLIQ|ZUDIO|WESTSIDE|DECATHLON|IKEA|CROMA|RELIANCE\s*DIGITAL)\b/i, "Shopping" ],
    [ /\b(APOLLO|PHARMACY|PHARMEASY|1MG|NETMEDS|HOSPITAL|CLINIC|DOCTOR|MEDICAL|PATHOLOGY|LAB|DIAGNOSTIC|DENTAL|HEALTH)\b/i, "Health & Medical" ],
    [ /\b(EMI|LOAN|HOME\s*LOAN|CAR\s*LOAN|BAJAJ\s*FIN|HDFC\s*LTD|CREDIT\s*CARD\s*BILL|\bCRED\b)\b/i, "EMI / Loan" ],
    [ /\b(SIP|MUTUAL\s*FUND|ZERODHA|GROWW|UPSTOX|INDMONEY|KUVERA|\bCOIN\b|\bPPF\b|\bNPS\b|\bEPF\b|BSE|NSE|CDSL|NSDL|DEMAT|ICCL)\b/i, "Investments" ],
    [ /\b(NETFLIX|SPOTIFY|AMAZON\s*PRIME|HOTSTAR|DISNEY|YOUTUBE|BOOKMYSHOW|PVR|INOX|MOVIE|SONYLIV|ZEE5|APPLE\.COM)\b/i, "Entertainment" ],
    [ /\b(MAKEMYTRIP|MMT|GOIBIBO|CLEARTRIP|EASEMYTRIP|INDIGO|AIR\s*INDIA|VISTARA|AKASA|AGODA|AIRBNB|OYO|FLIGHT|HOTEL\s*BOOK)\b/i, "Travel" ],
    [ /\b(SCHOOL|COLLEGE|TUITION|COURSE|UDEMY|COURSERA|\bFEES\b|BOOKS|EDUCATION)\b/i, "Education" ]
  ].freeze

  class ParseError < StandardError; end

  def self.parse_upload(uploaded_file, default_account_id:, existing_transactions:)
    filename = uploaded_file.original_filename.to_s
    lower = filename.downcase
    if lower.end_with?(".xls") && !lower.end_with?(".xlsx")
      raise ParseError, "Legacy .xls format isn't supported. Save as .xlsx or .csv in Excel/Sheets and upload again."
    end

    default_acct = BankAccount.find_by(id: default_account_id) || BankAccount.active.first
    raise ParseError, "Create at least one bank account before importing statements." unless default_acct

    file_acct = BankAccount.find_matching(filename)
    parsed_rows = []
    detected_account = file_acct || default_acct

    if lower.end_with?(".csv") || lower.end_with?(".txt")
      raw = uploaded_file.read.to_s.force_encoding("UTF-8").scrub
      matrix = parse_csv_matrix(raw)
      preamble = matrix.first(15).map { |r| r.join(" ") }.join(" ")
      detected_account = file_acct || BankAccount.find_matching(preamble) || default_acct
      res = parse_matrix(matrix, detected_account.id, filename)
      raise ParseError, "Could not detect Date and Debit/Credit/Amount columns in this CSV." unless res[:detected_header]
      parsed_rows = res[:rows]
    elsif lower.end_with?(".xlsx")
      Tempfile.create([ "spendvibe_imp_", ".xlsx" ], binmode: true) do |tf|
        tf.write(uploaded_file.read)
        tf.flush
        xlsx = Roo::Spreadsheet.open(tf.path, extension: :xlsx)
        first_acct = nil

        xlsx.sheets.each do |sheet_name|
          clean = sheet_name.to_s.strip
          next if %w[summary dashboard categories budgets].include?(clean.downcase)
          sheet = xlsx.sheet(sheet_name)
          matrix = sheet_to_matrix(sheet)
          preamble = matrix.first(15).map { |r| r.map(&:to_s).join(" ") }.join(" ")
          acct = BankAccount.find_matching(clean) || file_acct || BankAccount.find_matching(preamble) || default_acct

          res = parse_matrix(matrix, acct.id, clean)
          if res[:detected_header] && res[:rows].any?
            first_acct ||= acct
            parsed_rows.concat(res[:rows])
          end
        end
        detected_account = first_acct if first_acct
      end
      raise ParseError, "No valid transactions found in this .xlsx file." if parsed_rows.empty?
    else
      raise ParseError, "Unsupported file type. Upload an .xlsx or .csv statement."
    end

    {
      file_name: filename,
      detected_account_id: detected_account.id,
      rows: tag_duplicates(parsed_rows, existing_transactions)
    }
  end

  def self.detect_mode(narration, explicit = nil)
    return explicit.strip if explicit.present?
    text = narration.to_s
    MODE_RULES.each { |re, mode| return mode if text.match?(re) }
    "UPI"
  end

  def self.detect_category(narration, tx_type, explicit = nil)
    return explicit.strip if explicit.present?
    text = narration.to_s
    rules = tx_type == "income" ? INCOME_CAT_RULES : EXPENSE_CAT_RULES
    rules.each { |re, cat| return cat if text.match?(re) }
    tx_type == "income" ? "Other Income" : "Other Expense"
  end

  def self.parse_csv_matrix(text)
    clean = text.to_s.sub(/\A\xEF\xBB\xBF/, "")
    sample = clean.lines.first(10).join
    sep = ","
    sep = "\t" if sample.count("\t") > sample.count(",") && sample.count("\t") > sample.count(";")
    sep = ";" if sample.count(";") > sample.count(",") && sample.count(";") > sample.count("\t")
    CSV.parse(clean, col_sep: sep, liberal_parsing: true).map { |r| r.map { |c| c.to_s.strip } }
  rescue CSV::MalformedCSVError
    clean.lines.map { |l| l.chomp.split(sep).map(&:strip) }
  end

  def self.sheet_to_matrix(sheet)
    return [] if sheet.last_row.to_i.zero? || sheet.last_column.to_i.zero?
    (1..sheet.last_row.to_i).map { |r| (1..[ 25, sheet.last_column.to_i ].min).map { |c| sheet.cell(r, c) } }
  end

  def self.normalize_header(val)
    val.to_s.downcase.gsub(/[_\-.\/\\():]+/, " ").gsub(/\s+/, " ").strip
  end

  def self.detect_header(matrix)
    best = nil
    matrix.first(35).each_with_index do |row, r|
      cols = {}; score = 0
      row.first(25).each_with_index do |raw, c|
        h = normalize_header(raw)
        next if h.blank?
        if cols[:id].nil? && %w[id tx\ id transaction\ id].include?(h) then cols[:id] = c; score += 1
        elsif cols[:date].nil? && (h == "date" || h.include?("txn date") || h.include?("transaction date") || h == "tran date" || h == "posting date") then cols[:date] = c; score += 4
        elsif cols[:value_date].nil? && %w[value\ date val\ date value\ dt].include?(h) then cols[:value_date] = c; score += 1
        elsif cols[:description].nil? && (h.include?("narration") || h.include?("description") || h.include?("particular") || h == "details" || h == "merchant") then cols[:description] = c; score += 3
        elsif cols[:ref].nil? && (h.include?("ref no") || h.include?("chq") || h.include?("cheque") || h.include?("utr")) then cols[:ref] = c; score += 1
        elsif cols[:notes].nil? && (h.include?("note") || h.include?("remark") || h == "memo") then cols[:notes] = c; score += 1
        elsif cols[:category].nil? && h.include?("category") then cols[:category] = c; score += 2
        elsif cols[:mode].nil? && (h.include?("payment mode") || h == "mode" || h.include?("payment method")) then cols[:mode] = c; score += 1
        elsif cols[:type].nil? && %w[type tx\ type dr\ cr cr\ dr debit\ credit indicator].include?(h) then cols[:type] = c; score += 2
        elsif cols[:debit].nil? && (h.include?("debit") || h.include?("withdrawal") || h.include?("expense") || %w[dr dr\ amt dr\ amount paid\ out spent].include?(h)) then cols[:debit] = c; score += 3
        elsif cols[:credit].nil? && (h.include?("credit") || h.include?("deposit") || h.include?("income") || %w[cr cr\ amt cr\ amount paid\ in received].include?(h)) then cols[:credit] = c; score += 3
        elsif cols[:amount].nil? && (h == "amount" || h.start_with?("amount ") || h == "txn amount") then cols[:amount] = c; score += 3
        end
      end
      if cols[:date].nil? && cols[:value_date] then cols[:date] = cols[:value_date]; score += 3 end
      if cols[:date] && (cols[:debit] || cols[:credit] || cols[:amount]) && score >= 6
        best = { header_row: r, cols: cols, score: score } if best.nil? || score > best[:score]
      end
    end
    best
  end

  def self.parse_matrix(matrix, bank_account_id, source_label)
    detected = detect_header(matrix)
    return { rows: [], detected_header: false } unless detected
    cols = detected[:cols]
    rows = []

    ((detected[:header_row] + 1)...matrix.size).each do |r|
      line = matrix[r] || []
      raw_desc = cols[:description] ? line[cols[:description]].to_s.strip : ""
      raw_cat = cols[:category] ? line[cols[:category]].to_s.strip : ""
      raw_type = cols[:type] ? line[cols[:type]].to_s.strip : ""
      ud = raw_desc.upcase
      next if %w[TOTAL GRAND\ TOTAL].include?(ud) || ud.start_with?("OPENING BALANCE", "CLOSING BALANCE", "BROUGHT FORWARD", "CARRIED FORWARD", "END OF STATEMENT")
      next if raw_cat.upcase == "TOTAL" || raw_type.upcase == "TOTAL"

      date = SpendVibeConstants.parse_flexible_date(line[cols[:date]])
      next unless date

      debit = cols[:debit] ? SpendVibeConstants.parse_flexible_number(line[cols[:debit]]).abs : 0.0
      credit = cols[:credit] ? SpendVibeConstants.parse_flexible_number(line[cols[:credit]]).abs : 0.0
      gen = cols[:amount] ? SpendVibeConstants.parse_flexible_number(line[cols[:amount]]) : 0.0

      tx_type = "expense"
      amount = 0.0
      if credit > 0 && debit.zero?
        tx_type = "income"; amount = credit
      elsif debit > 0 && credit.zero?
        tx_type = "expense"; amount = debit
      elsif credit > 0 && debit > 0
        tx_type = raw_type.downcase.match?(/inc|cr|dep/) ? "income" : "expense"
        amount = tx_type == "income" ? credit : debit
      elsif gen != 0
        tl = raw_type.downcase.strip
        raw_s = line[cols[:amount]].to_s.downcase
        tx_type = (tl == "cr" || tl.match?(/credit|inc|dep/) || raw_s.match?(/\bcr\b/)) ? "income" : "expense"
        amount = gen.abs
      end

      amount = SpendVibeConstants.round_money(amount)
      next if amount <= 0

      ref = cols[:ref] ? line[cols[:ref]].to_s.strip : ""
      ref = "" if %w[0 -].include?(ref)
      notes = cols[:notes] ? line[cols[:notes]].to_s.strip : ""
      combined = "#{raw_desc} #{ref} #{notes}"
      cat = detect_category(combined, tx_type, raw_cat)
      mode = detect_mode(combined, cols[:mode] ? line[cols[:mode]].to_s.strip : nil)
      desc = raw_desc.gsub(/\s+/, " ").gsub(/\A[\s\-\/:|]+|[\s\-\/:|]+\z/, "").strip
      desc = cat if desc.blank?

      rows << {
        "temp_id" => "imp_#{rows.size}_#{SecureRandom.hex(2)}",
        "source_id" => cols[:id] ? line[cols[:id]].to_s.strip : "",
        "bank_account_id" => bank_account_id,
        "tx_date" => date.strftime("%Y-%m-%d"),
        "tx_type" => tx_type,
        "category" => cat,
        "mode" => mode,
        "description" => desc[0, 180],
        "reference_no" => ref[0, 100],
        "notes" => notes[0, 300],
        "amount" => amount,
        "source_sheet" => source_label,
        "dup_status" => "new",
        "selected" => true
      }
    end
    { rows: rows, detected_header: true }
  end

  def self.tag_duplicates(rows, existing_transactions)
    existing_uids = existing_transactions.map(&:external_uid).to_set
    pool = existing_transactions.map do |t|
      { bank_account_id: t.bank_account_id, tx_date: t.tx_date, tx_type: t.tx_type, amount: t.amount.to_f.round(2), used: false }
    end

    rows.map do |row|
      if row["source_id"].present? && existing_uids.include?(row["source_id"])
        next row.merge("dup_status" => "duplicate", "selected" => false)
      end

      r_date = Date.parse(row["tx_date"]) rescue nil
      r_amt = row["amount"].to_f.round(2)
      r_acct = row["bank_account_id"].to_i

      exact = r_date && pool.find do |p|
        !p[:used] && p[:bank_account_id] == r_acct && p[:tx_date] == r_date && p[:tx_type] == row["tx_type"] && (p[:amount] - r_amt).abs < 0.01
      end
      if exact
        exact[:used] = true
        next row.merge("dup_status" => "duplicate", "selected" => false)
      end

      similar = r_date && pool.find do |p|
        !p[:used] && p[:bank_account_id] == r_acct && p[:tx_type] == row["tx_type"] && (p[:amount] - r_amt).abs < 0.01 && (p[:tx_date] - r_date).abs <= 2
      end
      similar ? row.merge("dup_status" => "similar", "selected" => true) : row.merge("dup_status" => "new", "selected" => true)
    end
  end
end
