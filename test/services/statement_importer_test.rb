# frozen_string_literal: true

require "test_helper"

class StatementImporterTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_seed
  end

  test "parses SBI statement, auto-categorizes, and performs 1-to-1 duplicate detection against PostgreSQL" do
    sbi = BankAccount.find_by!(sheet_name: "SBI")
    food = ExpenseType.find_by!(name: "Food & Dining")
    Transaction.create!(bank_account: sbi, tx_type: "expense", tx_date: Date.new(2026, 12, 10), amount: 50, description: "Tea", expense_type: food)
    Transaction.create!(bank_account: sbi, tx_type: "expense", tx_date: Date.new(2026, 12, 6), amount: 480, description: "Swiggy", expense_type: food)

    matrix = [
      [ "Txn Date", "Description", "Ref No.", "Debit", "Credit", "Balance" ],
      [ "01/12/2026", "NEFT SALARY DEC", "N1", "", "95,000.00", "1,20,000.00" ],
      [ "05/12/2026", "UPI/DR/SWIGGY", "U1", "480.00", "", "1,19,520.00" ],
      [ "10/12/2026", "UPI/DR/TEA 1", "U2", "50.00", "", "1,19,470.00" ],
      [ "10/12/2026", "UPI/DR/TEA 2", "U3", "50.00", "", "1,19,420.00" ]
    ]

    parsed = StatementImporter.parse_matrix(matrix, sbi.id, "SBI.xlsx")
    assert_equal 4, parsed[:rows].size
    assert_equal "Salary", parsed[:rows][0]["category"]
    assert_equal "NEFT / IMPS", parsed[:rows][0]["mode"]

    tagged = StatementImporter.tag_duplicates(parsed[:rows], Transaction.all.to_a)
    assert_equal "new", tagged[0]["dup_status"]
    assert_equal "similar", tagged[1]["dup_status"]
    assert_equal "duplicate", tagged[2]["dup_status"]
    assert_equal false, tagged[2]["selected"]
    assert_equal "new", tagged[3]["dup_status"]
    assert_equal true, tagged[3]["selected"]
  end

  test "parses HDFC CSV with UTF-8 BOM and quoted commas" do
    hdfc = BankAccount.find_by!(sheet_name: "HDFC")
    csv = "\xEF\xBB\xBFDate,Narration,Chq./Ref.No.,Withdrawal Amt.,Deposit Amt.\n" \
          "02/12/2026,\"DMART, BANER PUNE\",R1,2450.75,\n" \
          "04/12/2026,\"DIVIDEND TCS LTD\",R2,,1200.00\n"

    matrix = StatementImporter.parse_csv_matrix(csv)
    parsed = StatementImporter.parse_matrix(matrix, hdfc.id, "hdfc.csv")
    assert_equal 2, parsed[:rows].size
    assert_equal "Groceries", parsed[:rows][0]["category"]
    assert_equal "Dividend", parsed[:rows][1]["category"]
    assert_equal "income", parsed[:rows][1]["tx_type"]
  end
end
