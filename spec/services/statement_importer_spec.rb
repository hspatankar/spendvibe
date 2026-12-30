# frozen_string_literal: true

require "rails_helper"
require "tempfile"
require "rack/test"

RSpec.describe StatementImporter do
  let!(:sbi_bank) { Bank.create!(name: "SBI", short_code: "SBI", color_hex: "#2563eb") }
  let!(:hdfc_bank) { Bank.create!(name: "HDFC", short_code: "HDFC", color_hex: "#7c3aed") }
  let!(:sbi) { BankAccount.create!(bank: sbi_bank, name: "SBI", sheet_name: "SBI", color_hex: "#2563eb") }
  let!(:hdfc) { BankAccount.create!(bank: hdfc_bank, name: "HDFC", sheet_name: "HDFC", color_hex: "#7c3aed") }
  let!(:food) { ExpenseType.create!(name: "Food & Dining", color_hex: "#f97316") }

  describe ".detect_mode and .detect_category" do
    it "respects explicit values and falls back to keyword rules and defaults" do
      expect(described_class.detect_mode("SWIGGY", "Cash")).to eq("Cash")
      expect(described_class.detect_mode("UPI/DR/SWIGGY@OKAXIS")).to eq("UPI")
      expect(described_class.detect_mode("NEFT SALARY")).to eq("NEFT / IMPS")
      expect(described_class.detect_mode("ATM CASH WDL")).to eq("Cash")
      expect(described_class.detect_mode("Unknown merchant")).to eq("UPI")

      expect(described_class.detect_category("SWIGGY", "expense", "Custom")).to eq("Custom")
      expect(described_class.detect_category("SALARY CREDIT", "income")).to eq("Salary")
      expect(described_class.detect_category("MISC CREDIT", "income")).to eq("Other Income")
      expect(described_class.detect_category("DMART GROCERIES", "expense")).to eq("Groceries")
      expect(described_class.detect_category("UNKNOWN DEBIT", "expense")).to eq("Other Expense")
    end
  end

  describe ".parse_csv_matrix" do
    it "handles UTF-8 BOM, quoted commas, semicolons, tabs, and malformed rows" do
      csv = "\xEF\xBB\xBFDate,Narration,Debit,Credit\n02/12/2026,\"DMART, BANER\",2450.75,\n"
      matrix = described_class.parse_csv_matrix(csv)
      expect(matrix[0]).to eq([ "Date", "Narration", "Debit", "Credit" ])
      expect(matrix[1][1]).to eq("DMART, BANER")

      tsv = "Date\tNarration\tDebit\tCredit\n02/12/2026\tSwiggy\t300\t\n"
      expect(described_class.parse_csv_matrix(tsv)[1][1]).to eq("Swiggy")

      semi = "Date;Narration;Debit;Credit\n02/12/2026;Uber;150;\n"
      expect(described_class.parse_csv_matrix(semi)[1][1]).to eq("Uber")
    end
  end

  describe ".parse_matrix and .tag_duplicates" do
    it "auto-categorizes, skips balance/total rows, supports single Amount + Type, and tags duplicates 1-to-1" do
      Transaction.create!(bank_account: sbi, external_uid: "known_uid", tx_type: "expense", tx_date: Date.new(2026, 12, 10), amount: 50, description: "Tea", expense_type: food)
      Transaction.create!(bank_account: sbi, tx_type: "expense", tx_date: Date.new(2026, 12, 6), amount: 480, description: "Swiggy", expense_type: food)

      matrix = [
        [ "ID", "Txn Date", "Description", "Type", "Amount", "Notes" ],
        [ "known_uid", "10/12/2026", "Tea UID", "DR", "50.00", "" ],
        [ "", "01/12/2026", "NEFT SALARY DEC", "CR", "95,000.00", "" ],
        [ "", "05/12/2026", "UPI/DR/SWIGGY", "DR", "480.00", "" ],
        [ "", "10/12/2026", "UPI/DR/TEA 1", "DR", "75.00", "" ],
        [ "", "10/12/2026", "OPENING BALANCE", "", "1000.00", "" ],
        [ "", "10/12/2026", "TOTAL", "", "95580.00", "" ]
      ]

      parsed = described_class.parse_matrix(matrix, sbi.id, "SBI.xlsx")
      expect(parsed[:detected_header]).to be true
      expect(parsed[:rows].size).to eq(4)
      expect(parsed[:rows][1]["tx_type"]).to eq("income")
      expect(parsed[:rows][1]["category"]).to eq("Salary")

      tagged = described_class.tag_duplicates(parsed[:rows], Transaction.all.to_a)
      expect(tagged[0]["dup_status"]).to eq("duplicate")
      expect(tagged[0]["selected"]).to be false
      expect(tagged[1]["dup_status"]).to eq("new")
      expect(tagged[2]["dup_status"]).to eq("similar")
      expect(tagged[3]["dup_status"]).to eq("new")
    end

    it "returns detected_header: false when required columns are missing" do
      res = described_class.parse_matrix([ [ "Foo", "Bar" ], [ "1", "2" ] ], sbi.id, "bad.csv")
      expect(res).to eq(rows: [], detected_header: false)
    end
  end

  describe ".parse_upload" do
    def uploaded_file(content, filename, content_type)
      tf = Tempfile.new([ "imp_", File.extname(filename) ], binmode: true)
      tf.write(content)
      tf.flush
      Rack::Test::UploadedFile.new(tf.path, content_type, original_filename: filename)
    end

    it "rejects legacy .xls and unsupported extensions" do
      expect do
        described_class.parse_upload(uploaded_file("x", "old.xls", "application/vnd.ms-excel"), default_account_id: sbi.id, existing_transactions: [])
      end.to raise_error(described_class::ParseError, /Legacy \.xls/)

      expect do
        described_class.parse_upload(uploaded_file("x", "doc.pdf", "application/pdf"), default_account_id: sbi.id, existing_transactions: [])
      end.to raise_error(described_class::ParseError, /Unsupported file type/)
    end

    it "raises ParseError when no bank account exists" do
      BankAccount.destroy_all
      expect do
        described_class.parse_upload(uploaded_file("Date,Amount\n01/12/2026,10\n", "a.csv", "text/csv"), default_account_id: nil, existing_transactions: [])
      end.to raise_error(described_class::ParseError, /at least one bank account/)
    end

    it "parses CSV and detects account from filename, and parses .xlsx skipping summary sheets" do
      csv = "Date,Narration,Withdrawal Amt.,Deposit Amt.\n02/12/2026,SWIGGY,350.00,\n"
      res = described_class.parse_upload(uploaded_file(csv, "hdfc_dec.csv", "text/csv"), default_account_id: sbi.id, existing_transactions: [])
      expect(res[:detected_account_id]).to eq(hdfc.id)
      expect(res[:rows].size).to eq(1)

      xlsx_bytes = XlsxBuilder.build_from_database
      Transaction.create!(bank_account: sbi, tx_type: "expense", tx_date: Date.new(2026, 12, 1), amount: 250, description: "Lunch", expense_type: food)
      xlsx_bytes = XlsxBuilder.build_from_database

      xlsx_res = described_class.parse_upload(uploaded_file(xlsx_bytes, "statement.xlsx", GoogleDriveService::XLSX_MIME), default_account_id: hdfc.id, existing_transactions: Transaction.all.to_a)
      expect(xlsx_res[:detected_account_id]).to eq(sbi.id)
      expect(xlsx_res[:rows].first["dup_status"]).to eq("duplicate")
    end
  end
end
