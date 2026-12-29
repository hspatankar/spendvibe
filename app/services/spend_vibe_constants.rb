# frozen_string_literal: true

require "securerandom"
require "date"

module SpendVibeConstants
  SUMMARY_SHEET = "Summary"

  BANKS = [
    {
      id: "SBI",
      name: "SBI",
      full_name: "State Bank of India",
      color: "#2563eb",
      excel_hex: "2563EB",
      excel_light_hex: "EFF6FF"
    },
    {
      id: "HDFC",
      name: "HDFC",
      full_name: "HDFC Bank",
      color: "#7c3aed",
      excel_hex: "7C3AED",
      excel_light_hex: "F5F3FF"
    },
    {
      id: "Janata Sahakari",
      name: "Janata Sahakari",
      full_name: "Janata Sahakari Bank",
      color: "#0d9488",
      excel_hex: "0D9488",
      excel_light_hex: "F0FDFA"
    }
  ].freeze

  BANK_NAMES = BANKS.map { |b| b[:id] }.freeze
  BANK_MAP = BANKS.index_by { |b| b[:id] }.freeze

  INCOME_CATEGORIES = [
    "Salary",
    "Bank Interest",
    "Dividend",
    "Freelance",
    "Bonus",
    "Refund / Cashback",
    "Rental Income",
    "Transfer In",
    "Other Income"
  ].freeze

  EXPENSE_CATEGORIES = [
    "Food & Dining",
    "Groceries",
    "Bills & Utilities",
    "Rent",
    "Transport & Fuel",
    "Shopping",
    "Health & Medical",
    "EMI / Loan",
    "Investments",
    "Entertainment",
    "Travel",
    "Education",
    "Transfer Out",
    "Other Expense"
  ].freeze

  PAYMENT_MODES = [
    "UPI",
    "Net Banking",
    "Debit Card",
    "Credit Card",
    "NEFT / IMPS",
    "Auto-Debit",
    "Cash",
    "Cheque",
    "Other"
  ].freeze

  CATEGORY_COLORS = {
    "Salary" => "#059669",
    "Bank Interest" => "#0d9488",
    "Dividend" => "#0284c7",
    "Freelance" => "#2563eb",
    "Bonus" => "#10b981",
    "Refund / Cashback" => "#14b8a6",
    "Rental Income" => "#0891b2",
    "Transfer In" => "#64748b",
    "Other Income" => "#34d399",
    "Food & Dining" => "#f97316",
    "Groceries" => "#84cc16",
    "Bills & Utilities" => "#0ea5e9",
    "Rent" => "#6366f1",
    "Transport & Fuel" => "#eab308",
    "Shopping" => "#ec4899",
    "Health & Medical" => "#ef4444",
    "EMI / Loan" => "#8b5cf6",
    "Investments" => "#14b8a6",
    "Entertainment" => "#a855f7",
    "Travel" => "#06b6d4",
    "Education" => "#3b82f6",
    "Transfer Out" => "#64748b",
    "Other Expense" => "#f43f5e"
  }.freeze

  module_function

  def round_money(value)
    value.to_f.round(2)
  end

  def format_inr(value, sign: false, compact: false)
    num = value.to_f
    neg = num < 0
    abs = num.abs
    whole, dec = (compact ? format("%.0f", abs) : format("%.2f", abs)).split(".")
    grouped = indian_group_digits(whole)
    formatted = compact ? "₹#{grouped}" : "₹#{grouped}.#{dec}"
    return "-#{formatted}" if neg
    return "+#{formatted}" if sign && num > 0
    formatted
  end

  def format_short_inr(value)
    num = value.to_f
    sign = num < 0 ? "-" : ""
    abs = num.abs
    return "#{sign}₹#{format('%.1f', abs / 1e7)}Cr" if abs >= 1e7
    return "#{sign}₹#{format('%.1f', abs / 1e5)}L" if abs >= 1e5
    return "#{sign}₹#{format('%.1f', abs / 1e3)}k" if abs >= 1e3
    "#{sign}₹#{abs.round}"
  end

  def indian_group_digits(digits)
    return digits if digits.length <= 3
    last3 = digits[-3, 3]
    rest = digits[0...-3]
    rest_grouped = rest.reverse.scan(/.{1,2}/).join(",").reverse
    "#{rest_grouped},#{last3}"
  end

  def color_for_category(category, type)
    CATEGORY_COLORS[category] || (type == "Income" ? "#10b981" : "#f43f5e")
  end

  def generate_id
    "tx_#{SecureRandom.hex(4)}"
  end

  def current_month_key
    Date.current.strftime("%Y-%m")
  end

  def month_label(month_key)
    return "All Time" if month_key.blank? || month_key == "all"
    y, m = month_key.split("-").map(&:to_i)
    return month_key if y.zero? || m.zero?
    Date.new(y, m, 1).strftime("%B %Y")
  rescue Date::Error
    month_key
  end

  def short_month_label(month_key)
    y, m = month_key.to_s.split("-").map(&:to_i)
    return month_key if y.zero? || m.zero?
    Date.new(y, m, 1).strftime("%b '%y")
  rescue Date::Error
    month_key
  end

  def shift_month(month_key, delta)
    base = (month_key.present? && month_key != "all") ? month_key : current_month_key
    y, m = base.split("-").map(&:to_i)
    (Date.new(y, m, 1) >> delta).strftime("%Y-%m")
  rescue Date::Error
    current_month_key
  end

  def match_bank_name(sheet_name)
    clean = sheet_name.to_s.strip.downcase
    BANKS.each do |b|
      return b[:id] if b[:id].downcase == clean
    end
    return "SBI" if clean.include?("sbi") || clean.include?("state bank")
    return "HDFC" if clean.include?("hdfc")
    return "Janata Sahakari" if clean.include?("janata") || clean.include?("sahakari") || clean.include?("jsb")
    nil
  end

  def extract_drive_file_id(input)
    raw = input.to_s.strip
    return "" if raw.blank?
    return Regexp.last_match(1) if raw =~ %r{/d/([a-zA-Z0-9_-]{15,})}
    return Regexp.last_match(1) if raw =~ /[?&]id=([a-zA-Z0-9_-]{15,})/
    return raw if raw.match?(/\A[a-zA-Z0-9_-]{15,}\z/)
    ""
  end

  def parse_flexible_date(raw)
    return nil if raw.nil? || raw == ""
    return raw if raw.is_a?(Date) && !raw.is_a?(DateTime)
    return raw.to_date if raw.is_a?(Time) || raw.is_a?(DateTime)

    if raw.is_a?(Numeric) && raw > 1 && raw < 100_000
      return Date.new(1899, 12, 30) + raw.to_i
    end

    str = raw.to_s.strip
    return nil if str.blank?

    # YYYY-MM-DD or YYYY/MM/DD
    if (m = str.match(%r{\A(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})}))
      return Date.new(m[1].to_i, m[2].to_i, m[3].to_i)
    end

    # DD/MM/YYYY or DD-MM-YYYY (Indian default)
    if (m = str.match(%r{\A(\d{1,2})[-/.](\d{1,2})[-/.](\d{2,4})\z}))
      y = m[3].to_i
      y += 2000 if y < 100
      return Date.new(y, m[2].to_i, m[1].to_i)
    end

    Date.parse(str)
  rescue ArgumentError, Date::Error
    nil
  end

  def parse_flexible_number(raw)
    return 0.0 if raw.nil? || raw == ""
    return round_money(raw) if raw.is_a?(Numeric)

    cleaned = raw.to_s
      .gsub(/[₹$,\s]/, "")
      .gsub(/INR/i, "")
      .gsub(/\b(CR|DR)\b/i, "")
      .strip
    cleaned = "-#{Regexp.last_match(1)}" if cleaned =~ /\A\((.+)\)\z/
    return 0.0 unless cleaned.match?(/\A-?\d+(\.\d+)?\z/)
    round_money(cleaned.to_f)
  end

  def sort_transactions(list)
    list.sort_by { |tx| [ tx[:date].to_s, tx[:created_at].to_s, tx[:id].to_s ] }
  end

  def compute_bank_totals(transactions, opening_balances)
    BANKS.each_with_object({}) do |bank, acc|
      id = bank[:id]
      opening = round_money(opening_balances[id] || 0)
      txs = sort_transactions(transactions.select { |t| t[:bank] == id })
      income = round_money(txs.sum { |t| t[:type] == "Income" ? t[:amount].to_f : 0.0 })
      expense = round_money(txs.sum { |t| t[:type] == "Expense" ? t[:amount].to_f : 0.0 })
      net = round_money(income - expense)
      closing = round_money(opening + net)
      acc[id] = {
        opening: opening,
        income: income,
        expense: expense,
        net: net,
        closing: closing,
        count: txs.size,
        txs: txs
      }
    end
  end

  def build_monthly_stats(transactions)
    grouped = Hash.new { |h, k| h[k] = { income: 0.0, expense: 0.0 } }
    transactions.each do |tx|
      key = tx[:date].to_s[0, 7]
      next unless key.match?(/\A\d{4}-\d{2}\z/)
      if tx[:type] == "Income"
        grouped[key][:income] += tx[:amount].to_f
      else
        grouped[key][:expense] += tx[:amount].to_f
      end
    end

    grouped.keys.sort.map do |month|
      inc = round_money(grouped[month][:income])
      exp = round_money(grouped[month][:expense])
      net = round_money(inc - exp)
      {
        month: month,
        income: inc,
        expense: exp,
        net: net,
        savings_rate: inc > 0 ? (net / inc) : 0.0
      }
    end
  end

  def build_category_stats(transactions, type)
    totals = Hash.new { |h, k| h[k] = { amount: 0.0, count: 0 } }
    grand = 0.0
    transactions.each do |tx|
      next unless tx[:type] == type
      cat = tx[:category].presence || (type == "Income" ? "Other Income" : "Other Expense")
      amt = tx[:amount].to_f
      totals[cat][:amount] += amt
      totals[cat][:count] += 1
      grand += amt
    end

    rows = totals.map do |cat, info|
      amt = round_money(info[:amount])
      {
        category: cat,
        amount: amt,
        count: info[:count],
        share: grand > 0 ? (amt / grand) : 0.0
      }
    end.sort_by { |r| -r[:amount] }

    { total: round_money(grand), rows: rows }
  end
end
