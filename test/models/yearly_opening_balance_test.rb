# frozen_string_literal: true

require "test_helper"

class YearlyOpeningBalanceTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_seed
    @sbi = BankAccount.find_by!(sheet_name: "SBI")
    @sbi.update!(opening_balance: 10_000)
  end

  test "uses yearly override when present and falls back to default otherwise" do
    assert_equal 10_000.to_d, @sbi.opening_balance_for_year(2025)
    @sbi.yearly_opening_balances.create!(year: 2026, opening_balance: 55_000, notes: "Jan 1 statement")
    assert_equal 55_000.to_d, @sbi.opening_balance_for_year(2026)
    assert_equal 10_000.to_d, @sbi.opening_balance_for_year(2025)
  end

  test "computes closing balance for a specific year accurately" do
    @sbi.yearly_opening_balances.create!(year: 2025, opening_balance: 20_000)
    salary = IncomeType.find_by!(name: "Salary")
    food = ExpenseType.find_by!(name: "Food & Dining")
    @sbi.transactions.create!(external_uid: "y1", tx_type: "income", tx_date: Date.new(2025, 3, 1), amount: 50_000, description: "Mar Salary", income_type: salary)
    @sbi.transactions.create!(external_uid: "y2", tx_type: "expense", tx_date: Date.new(2025, 6, 15), amount: 12_000, description: "Dining", expense_type: food)
    @sbi.transactions.create!(external_uid: "y3", tx_type: "expense", tx_date: Date.new(2026, 1, 5), amount: 5_000, description: "Next Year", expense_type: food)

    assert_equal 58_000.to_d, @sbi.closing_balance_for_year(2025)
  end

  test "round-trips yearly opening balances through XlsxBuilder and XlsxParser" do
    @sbi.yearly_opening_balances.create!(year: 2025, opening_balance: 40_000, notes: "FY start")
    @sbi.yearly_opening_balances.create!(year: 2026, opening_balance: 85_500.50, notes: "Carried forward")

    binary = XlsxBuilder.build_from_database
    parsed = XlsxParser.parse_binary(binary)
    sbi_2025 = parsed[:yearly_opening_balances].find { |r| r[:account_label] == "SBI" && r[:year] == 2025 }
    sbi_2026 = parsed[:yearly_opening_balances].find { |r| r[:account_label] == "SBI" && r[:year] == 2026 }

    assert_not_nil sbi_2025
    assert_equal 40_000.0, sbi_2025[:opening_balance]
    assert_equal "FY start", sbi_2025[:notes]

    assert_not_nil sbi_2026
    assert_equal 85_500.5, sbi_2026[:opening_balance]
    assert_equal "Carried forward", sbi_2026[:notes]
  end
end
