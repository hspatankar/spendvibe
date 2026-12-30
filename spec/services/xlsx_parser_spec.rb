# frozen_string_literal: true

require "rails_helper"
require "caxlsx"

RSpec.describe XlsxParser do
  def build_custom_xlsx(&block)
    pkg = Axlsx::Package.new
    yield pkg.workbook
    pkg.to_stream.read
  end

  it "skips non-account sheets and parses opening balances plus Debit/Credit and Amount sheets" do
    binary = build_custom_xlsx do |wb|
      wb.add_worksheet(name: "Summary") { |ws| ws.add_row [ "Summary" ] }
      wb.add_worksheet(name: "Dashboard") { |ws| ws.add_row [ "Dashboard" ] }
      wb.add_worksheet(name: "Categories") { |ws| ws.add_row [ "Categories" ] }
      wb.add_worksheet(name: "Opening Balances") do |ws|
        ws.add_row [ "Year", "Account Sheet", "Opening Balance (₹)", "Notes" ]
        ws.add_row [ 2026, "HDFC", 75_000.50, "Carry forward" ]
        ws.add_row [ 1995, "InvalidYear", 100, "Skip" ]
        ws.add_row [ 2026, "", 100, "Skip" ]
      end
      wb.add_worksheet(name: "HDFC") do |ws|
        ws.add_row [ "Opening Balance", 12_500 ]
        ws.add_row [ "" ]
        ws.add_row [ "ID", "Date", "Type", "Category", "Description", "Payment Mode", "Income", "Expense", "Notes" ]
        ws.add_row [ "tx_1", "2026-12-01", "Income", "Salary", "Dec Pay", "UPI", 80_000, nil, "Bonus incl" ]
        ws.add_row [ "tx_2", "2026-12-02", "Expense", "Food", "Cafe", "UPI", nil, 450, "" ]
        ws.add_row [ "", "2026-12-02", "", "", "TOTAL", "", 80_000, 450, "" ]
      end
      wb.add_worksheet(name: "Cash") do |ws|
        ws.add_row [ "Opening Balance" ]
        ws.add_row [ 2_000 ]
        ws.add_row [ "Date", "Type", "Details", "Amount" ]
        ws.add_row [ "05/12/2026", "Credit", "Refund", 300 ]
        ws.add_row [ "06/12/2026", "Debit", "Auto", 120 ]
      end
      wb.add_worksheet(name: "NoHeaders") do |ws|
        ws.add_row [ "Random", "Stuff" ]
        ws.add_row [ "A", "B" ]
      end
    end

    parsed = described_class.parse_binary(binary)

    expect(parsed[:yearly_opening_balances]).to eq([
      { year: 2026, account_label: "HDFC", opening_balance: 75_000.5, notes: "Carry forward" }
    ])
    expect(parsed[:sheets].map { |s| s[:sheet_name] }).to eq([ "HDFC", "Cash" ])

    hdfc = parsed[:sheets].find { |s| s[:sheet_name] == "HDFC" }
    expect(hdfc[:opening_balance]).to eq(12_500.0)
    expect(hdfc[:rows].size).to eq(2)
    expect(hdfc[:rows][0]).to include(external_uid: "tx_1", tx_type: "income", amount: 80_000.0, category: "Salary")

    cash = parsed[:sheets].find { |s| s[:sheet_name] == "Cash" }
    expect(cash[:opening_balance]).to eq(2_000.0)
    expect(cash[:rows].map { |r| [ r[:tx_type], r[:amount] ] }).to eq([ [ "income", 300.0 ], [ "expense", 120.0 ] ])
  end
end
