# frozen_string_literal: true

# Idempotent seed data for SpendVibe PostgreSQL database.

banks_data = [
  { name: "SBI", short_code: "SBI", full_name: "State Bank of India", color_hex: "#2563eb" },
  { name: "HDFC", short_code: "HDFC", full_name: "HDFC Bank", color_hex: "#7c3aed" },
  { name: "Janata Sahakari", short_code: "JSB", full_name: "Janata Sahakari Bank", color_hex: "#0d9488" }
]

banks_data.each_with_index do |attrs, idx|
  bank = Bank.find_or_create_by!(name: attrs[:name]) do |b|
    b.short_code = attrs[:short_code]
    b.full_name = attrs[:full_name]
    b.color_hex = attrs[:color_hex]
  end

  BankAccount.find_or_create_by!(bank: bank, name: attrs[:name]) do |acct|
    acct.sheet_name = attrs[:name]
    acct.account_type = "Savings"
    acct.opening_balance = 0
    acct.color_hex = attrs[:color_hex]
    acct.position = idx + 1
  end
end

income_types = [
  [ "Salary", "#059669", "Monthly salary & payroll" ],
  [ "Bank Interest", "#0d9488", "Savings / FD interest" ],
  [ "Dividend", "#0284c7", "Equity & ETF dividends" ],
  [ "Freelance", "#2563eb", "Consulting & side income" ],
  [ "Bonus", "#10b981", "Performance bonus & incentives" ],
  [ "Refund / Cashback", "#14b8a6", "Order refunds & card cashback" ],
  [ "Rental Income", "#0891b2", "Property rent received" ],
  [ "Transfer In", "#64748b", "Self transfer from another account" ],
  [ "Other Income", "#34d399", "Miscellaneous inflows" ]
]

income_types.each do |name, color, desc|
  IncomeType.find_or_create_by!(name: name) do |it|
    it.color_hex = color
    it.description = desc
    it.is_default = true
  end
end

expense_types = [
  [ "Food & Dining", "#f97316", "Restaurants, delivery, cafes" ],
  [ "Groceries", "#84cc16", "Supermarket, milk, vegetables" ],
  [ "Bills & Utilities", "#0ea5e9", "Electricity, broadband, mobile, gas" ],
  [ "Rent", "#6366f1", "House / office rent" ],
  [ "Transport & Fuel", "#eab308", "Petrol, cab, metro, rail, toll" ],
  [ "Shopping", "#ec4899", "Clothing, electronics, online orders" ],
  [ "Health & Medical", "#ef4444", "Pharmacy, clinic, diagnostics" ],
  [ "EMI / Loan", "#8b5cf6", "Home, car, or personal EMIs" ],
  [ "Investments", "#14b8a6", "SIP, mutual funds, stocks, PPF" ],
  [ "Entertainment", "#a855f7", "Movies, streaming, outings" ],
  [ "Travel", "#06b6d4", "Flights, hotels, trips" ],
  [ "Education", "#3b82f6", "Courses, fees, books" ],
  [ "Transfer Out", "#64748b", "Self transfer to another account" ],
  [ "Other Expense", "#f43f5e", "Miscellaneous outflows" ]
]

expense_types.each do |name, color, desc|
  ExpenseType.find_or_create_by!(name: name) do |et|
    et.color_hex = color
    et.description = desc
    et.is_default = true
  end
end

%w[UPI Net\ Banking Debit\ Card Credit\ Card NEFT\ /\ IMPS Auto-Debit Cash Cheque Other].each do |name|
  PaymentMode.find_or_create_by!(name: name)
end

puts "Seeded #{Bank.count} banks, #{BankAccount.count} accounts, #{IncomeType.count} income types, #{ExpenseType.count} expense types, #{PaymentMode.count} payment modes."
