# frozen_string_literal: true

require "test_helper"

class StatementImporterTest < ActiveSupport::TestCase
  test "parses SBI preamble statement, auto-categorizes, and applies 1-to-1 dedupe" do
    matrix = [
      [ "Account Name", "Harish Patankar" ],
      [ "Branch", "Pune Main" ],
      [],
      [ "Txn Date", "Value Date", "Description", "Ref No./Cheque No.", "Debit", "Credit", "Balance" ],
      [ "01/12/2026", "01/12/2026", "BY TRANSFER-NEFT*SALARY DEC 2026", "NEFT123", "", "95,000.00", "1,20,000.00" ],
      [ "05/12/2026", "05/12/2026", "UPI/DR/SWIGGY BANGALORE", "UTR456", "480.00", "", "1,19,520.00" ],
      [ "10/12/2026", "10/12/2026", "UPI/DR/TEA STALL 1", "UTR789", "50.00", "", "1,19,470.00" ],
      [ "10/12/2026", "10/12/2026", "UPI/DR/TEA STALL 2", "UTR790", "50.00", "", "1,19,420.00" ],
      [ "15/12/2026", "15/12/2026", "INT.PD:SB INTEREST", "-", "", "340.50", "1,19,760.50" ],
      [ "", "", "CLOSING BALANCE", "", "", "", "1,19,760.50" ]
    ]

    parsed = StatementImporter.parse_matrix(matrix, "SBI", "SBI_Dec.xlsx")
    assert parsed[:detected_header]
    rows = parsed[:rows]
    assert_equal 5, rows.size
    assert_equal "Salary", rows[0]["category"]
    assert_equal "NEFT / IMPS", rows[0]["mode"]
    assert_equal "Food & Dining", rows[1]["category"]
    assert_equal "UPI", rows[1]["mode"]
    assert_equal "Bank Interest", rows[4]["category"]

    existing = [
      { id: "e1", bank: "SBI", date: "2026-12-10", type: "Expense", amount: 50.0 },
      { id: "e2", bank: "SBI", date: "2026-12-06", type: "Expense", amount: 480.0 }
    ]
    tagged = StatementImporter.tag_duplicates(rows, existing)
    assert_equal "duplicate", tagged[2]["dup_status"]
    assert_equal false, tagged[2]["selected"]
    assert_equal "new", tagged[3]["dup_status"]
    assert_equal true, tagged[3]["selected"]
    assert_equal "similar", tagged[1]["dup_status"]
    assert_equal true, tagged[1]["selected"]
  end

  test "parses HDFC CSV with UTF-8 BOM and quoted commas" do
    csv = "\xEF\xBB\xBFDate,Narration,Chq./Ref.No.,Value Dt,Withdrawal Amt.,Deposit Amt.,Closing Balance\n" \
          "02/12/2026,\"DMART, BANER PUNE\",REF1,02/12/2026,2450.75,,50000.00\n" \
          "04/12/2026,\"DIVIDEND TCS LTD\",REF2,04/12/2026,,1200.00,51200.00\n"

    matrix = StatementImporter.parse_csv_matrix(csv)
    parsed = StatementImporter.parse_matrix(matrix, "HDFC", "hdfc.csv")
    assert_equal 2, parsed[:rows].size
    assert_equal "Groceries", parsed[:rows][0]["category"]
    assert_equal 2450.75, parsed[:rows][0]["amount"]
    assert_equal "Dividend", parsed[:rows][1]["category"]
    assert_equal "Income", parsed[:rows][1]["type"]
  end
end
