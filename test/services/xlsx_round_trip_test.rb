# frozen_string_literal: true

require "test_helper"

class XlsxRoundTripTest < ActiveSupport::TestCase
  test "builds styled 4-sheet .xlsx with live formulas and parses back identically" do
    opening = { "SBI" => 15_000.0, "HDFC" => 8_000.0, "Janata Sahakari" => 25_000.0 }
    txs = [
      { id: "t1", bank: "SBI", date: "2026-12-01", type: "Income", category: "Salary", mode: "NEFT / IMPS", description: "Dec Salary", amount: 90_000.0, notes: "Employer" },
      { id: "t2", bank: "SBI", date: "2026-12-05", type: "Expense", category: "Rent", mode: "UPI", description: "Harish's Rent", amount: 22_000.0, notes: "Flat" },
      { id: "t3", bank: "HDFC", date: "2026-12-08", type: "Expense", category: "Groceries", mode: "Credit Card", description: "DMart", amount: 3_450.25, notes: "" }
    ]

    binary = XlsxBuilder.build(transactions: txs, opening_balances: opening)
    assert binary.bytesize > 1_000, "Expected valid binary .xlsx payload"

    # Verify raw sheets & REAL <f> formulas inside generated .xlsx ZIP
    Tempfile.create([ "verify_", ".xlsx" ], binmode: true) do |tf|
      tf.write(binary)
      tf.flush
      book = Roo::Spreadsheet.open(tf.path, extension: :xlsx)
      assert_equal [ "Summary", "SBI", "HDFC", "Janata Sahakari" ], book.sheets
      assert_equal 15_000.0, book.sheet("SBI").cell(4, 1).to_f

      Zip::File.open(tf.path) do |zip|
        summary_xml = zip.read("xl/worksheets/sheet1.xml")
        assert_includes summary_xml, "<f>&#39;SBI&#39;!A4</f>"
        assert_includes summary_xml, "<f>&#39;Janata Sahakari&#39;!I4</f>"
        assert_includes summary_xml, "<f>SUM(B6:B8)</f>"
        assert_includes summary_xml, "<mergeCell ref='A15:D15'>"
        assert_includes summary_xml, "<mergeCell ref='A20:D20'>"

        sbi_xml = zip.read("xl/worksheets/sheet2.xml")
        assert_includes sbi_xml, "<f>SUM(G7:G8)</f>"
        assert_includes sbi_xml, "<f>A4+G7-H7</f>"
        assert_includes sbi_xml, "<f>I7+G8-H8</f>"
        assert_includes sbi_xml, "<f>A4+C4-E4</f>"
      end
    end

    # Parse back through XlsxParser
    parsed = XlsxParser.parse_binary(binary)
    assert_equal 15_000.0, parsed[:opening_balances]["SBI"]
    assert_equal 8_000.0, parsed[:opening_balances]["HDFC"]
    assert_equal 25_000.0, parsed[:opening_balances]["Janata Sahakari"]
    assert_equal 3, parsed[:transactions].size
    assert_empty parsed[:warnings]

    rent = parsed[:transactions].find { |t| t[:id] == "t2" }
    assert_equal "Harish's Rent", rent[:description]
    assert_equal 22_000.0, rent[:amount]

    running = WorkbookStore.compute_running_balances(parsed[:transactions], parsed[:opening_balances])
    assert_equal 105_000.0, running["t1"]
    assert_equal 83_000.0, running["t2"]
    assert_equal 4_549.75, running["t3"]
  end
end
