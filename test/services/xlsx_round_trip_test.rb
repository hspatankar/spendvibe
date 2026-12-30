# frozen_string_literal: true

require "test_helper"

class XlsxRoundTripTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_seed
  end

  test "builds dynamic styled .xlsx including custom user-added bank account and real formulas" do
    icici = Bank.create!(name: "ICICI", short_code: "ICICI", full_name: "ICICI Bank", color_hex: "#ea580c")
    icici_acct = BankAccount.create!(bank: icici, name: "ICICI Wealth", sheet_name: "ICICI Wealth", account_type: "Savings", opening_balance: 50_000, color_hex: "#ea580c", position: 10)
    sbi_acct = BankAccount.find_by!(sheet_name: "SBI")
    sbi_acct.update!(opening_balance: 15_000)

    salary = IncomeType.find_by!(name: "Salary")
    rent = ExpenseType.find_by!(name: "Rent")
    upi = PaymentMode.find_by!(name: "UPI")

    Transaction.create!(bank_account: sbi_acct, tx_type: "income", tx_date: Date.new(2026, 12, 1), amount: 90_000, description: "Dec Salary", income_type: salary, payment_mode: upi)
    Transaction.create!(bank_account: sbi_acct, tx_type: "expense", tx_date: Date.new(2026, 12, 5), amount: 22_000, description: "Harish's Rent", expense_type: rent, payment_mode: upi)
    Transaction.create!(bank_account: icici_acct, tx_type: "expense", tx_date: Date.new(2026, 12, 8), amount: 4_500.50, description: "Flight", expense_type: ExpenseType.find_by!(name: "Travel"), payment_mode: upi)

    binary = XlsxBuilder.build_from_database
    assert binary.bytesize > 2_000

    Tempfile.create([ "pg_xlsx_", ".xlsx" ], binmode: true) do |tf|
      tf.write(binary)
      tf.flush
      book = Roo::Spreadsheet.open(tf.path, extension: :xlsx)
      assert_equal [ "Summary", "Opening Balances", "SBI", "HDFC", "Janata Sahakari", "ICICI Wealth", "Categories" ], book.sheets

      Zip::File.open(tf.path) do |zip|
        summary_xml = zip.read("xl/worksheets/sheet1.xml")
        assert_includes summary_xml, "<f>&#39;SBI&#39;!A4</f>"
        assert_includes summary_xml, "<f>&#39;ICICI Wealth&#39;!I4</f>"
        assert_includes summary_xml, "<f>SUM(C6:C9)</f>"

        sbi_xml = zip.read("xl/worksheets/sheet3.xml")
        assert_includes sbi_xml, "<f>A4+G7-H7</f>"
        assert_includes sbi_xml, "<f>I7+G8-H8</f>"
      end
    end

    parsed = XlsxParser.parse_binary(binary)
    assert_equal 4, parsed[:sheets].size
    icici_sheet = parsed[:sheets].find { |s| s[:sheet_name] == "ICICI Wealth" }
    assert_equal 50_000.0, icici_sheet[:opening_balance]
    assert_equal 1, icici_sheet[:rows].size
    assert_equal 4_500.5, icici_sheet[:rows].first[:amount]
  end
end
