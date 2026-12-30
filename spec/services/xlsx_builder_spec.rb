# frozen_string_literal: true

require "rails_helper"
require "tempfile"
require "zip"

RSpec.describe XlsxBuilder do
  let!(:sbi_bank) { Bank.create!(name: "SBI", short_code: "SBI", full_name: "State Bank of India", color_hex: "#2563eb") }
  let!(:icici_bank) { Bank.create!(name: "ICICI", short_code: "ICICI", full_name: "ICICI Bank", color_hex: "#ea580c") }
  let!(:sbi) { BankAccount.create!(bank: sbi_bank, name: "SBI", sheet_name: "SBI", opening_balance: 15_000, color_hex: "#2563eb", position: 1) }
  let!(:icici) { BankAccount.create!(bank: icici_bank, name: "ICICI Wealth", sheet_name: "ICICI Wealth", opening_balance: 50_000, account_number_last4: "9876", color_hex: "#ea580c", position: 2) }
  let!(:salary) { IncomeType.create!(name: "Salary", color_hex: "#059669", description: "Monthly pay") }
  let!(:rent) { ExpenseType.create!(name: "Rent", color_hex: "#6366f1", monthly_budget: 25_000, description: "Flat rent") }
  let!(:archived_exp) { ExpenseType.create!(name: "Legacy", color_hex: "#64748b", active: false) }
  let!(:upi) { PaymentMode.create!(name: "UPI") }

  it "builds a multi-sheet styled .xlsx with live formulas, yearly opening balances, and categories" do
    sbi.yearly_opening_balances.create!(year: 2026, opening_balance: 40_000, notes: "FY start")
    Transaction.create!(bank_account: sbi, tx_type: "income", tx_date: Date.new(2026, 12, 1), amount: 90_000, description: "Dec Salary", income_type: salary, payment_mode: upi)
    Transaction.create!(bank_account: sbi, tx_type: "expense", tx_date: Date.new(2026, 12, 5), amount: 22_000, description: "Harish's Rent", expense_type: rent, payment_mode: upi)

    binary = described_class.build_from_database
    expect(binary.bytesize).to be > 2_000

    Tempfile.create([ "builder_spec_", ".xlsx" ], binmode: true) do |tf|
      tf.write(binary)
      tf.flush
      book = Roo::Spreadsheet.open(tf.path, extension: :xlsx)
      expect(book.sheets).to eq([ "Summary", "Opening Balances", "SBI", "ICICI Wealth", "Categories" ])

      Zip::File.open(tf.path) do |zip|
        summary_xml = zip.read("xl/worksheets/sheet1.xml")
        expect(summary_xml).to include("<f>&#39;SBI&#39;!A4</f>")
        expect(summary_xml).to include("<f>&#39;ICICI Wealth&#39;!I4</f>")
        expect(summary_xml).to include("<f>SUM(C6:C7)</f>")

        sbi_xml = zip.read("xl/worksheets/sheet3.xml")
        expect(sbi_xml).to include("<f>A4+G7-H7</f>")
        expect(sbi_xml).to include("<f>I7+G8-H8</f>")

        cat_xml = zip.read("xl/worksheets/sheet5.xml")
        expect(cat_xml).to include("Archived")
      end
    end

    parsed = XlsxParser.parse_binary(binary)
    expect(parsed[:yearly_opening_balances]).to include(
      hash_including(year: 2026, account_label: "SBI", opening_balance: 40_000.0, notes: "FY start")
    )
    expect(parsed[:sheets].find { |s| s[:sheet_name] == "ICICI Wealth" }[:rows]).to eq([])
  end
end
