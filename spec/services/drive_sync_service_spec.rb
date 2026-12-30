# frozen_string_literal: true

require "rails_helper"

RSpec.describe DriveSyncService do
  let!(:bank) { Bank.create!(name: "SBI", short_code: "SBI", full_name: "State Bank of India", color_hex: "#2563eb") }
  let!(:sbi) { BankAccount.create!(bank: bank, name: "SBI", sheet_name: "SBI", opening_balance: 10_000, color_hex: "#2563eb") }
  let!(:salary) { IncomeType.create!(name: "Salary", color_hex: "#059669") }
  let!(:food) { ExpenseType.create!(name: "Food & Dining", color_hex: "#f97316") }
  let!(:upi) { PaymentMode.create!(name: "UPI") }
  let(:ds) do
    DriveSession.create!(
      session_key: "sync-spec-#{SecureRandom.hex(4)}",
      mode: "drive",
      drive_file_id: "file-123456789012345",
      drive_file_name: "SpendVibe.xlsx",
      access_token: "tok",
      refresh_token: "ref",
      token_expires_at: 1.hour.from_now
    )
  end

  describe "#push!" do
    it "pushes workbook bytes to an existing linked file, marks transactions synced, and logs success" do
      tx = Transaction.create!(bank_account: sbi, tx_type: "expense", tx_date: Date.new(2026, 12, 5), amount: 450, description: "Dinner", expense_type: food)
      drive = instance_double(GoogleDriveService)
      allow(GoogleDriveService).to receive(:new).with(ds).and_return(drive)
      expect(drive).to receive(:push_workbook!).with(instance_of(String), force: false).and_return("id" => ds.drive_file_id, "name" => "SpendVibe.xlsx")

      result = described_class.new(ds).push!

      expect(result[:ok]).to be true
      expect(result[:count]).to eq(1)
      expect(tx.reload.synced?).to be true
      expect(ds.reload.last_synced_at).to be_present

      log = SyncLog.order(:created_at).last
      expect(log.direction).to eq("push")
      expect(log.status).to eq("success")
    end

    it "creates a new file via connect_and_pull! when no effective_file_id is set" do
      ds.update!(drive_file_id: nil)
      allow(ds).to receive(:effective_file_id).and_return(nil)
      drive = instance_double(GoogleDriveService)
      allow(GoogleDriveService).to receive(:new).with(ds).and_return(drive)
      expect(drive).to receive(:connect_and_pull!).and_yield.and_return(created: true, meta: { "id" => "new-id", "name" => "SpendVibe.xlsx" })

      result = described_class.new(ds).push!
      expect(result[:ok]).to be true
    end

    it "pushes after connect_and_pull! finds an existing remote file" do
      ds.update!(drive_file_id: nil)
      allow(ds).to receive(:effective_file_id).and_return(nil)
      drive = instance_double(GoogleDriveService)
      allow(GoogleDriveService).to receive(:new).with(ds).and_return(drive)
      expect(drive).to receive(:connect_and_pull!).and_return(created: false, meta: { "id" => "existing-id", "name" => "SpendVibe.xlsx" })
      expect(drive).to receive(:push_workbook!).with(instance_of(String), force: true).and_return("id" => "existing-id", "name" => "SpendVibe.xlsx")

      result = described_class.new(ds).push!(force: true)
      expect(result[:ok]).to be true
    end

    it "logs conflict on ConflictError and re-raises" do
      drive = instance_double(GoogleDriveService)
      allow(GoogleDriveService).to receive(:new).with(ds).and_return(drive)
      allow(drive).to receive(:push_workbook!).and_raise(GoogleDriveService::ConflictError, "Remote modified")

      expect { described_class.new(ds).push! }.to raise_error(GoogleDriveService::ConflictError)
      expect(SyncLog.order(:created_at).last.status).to eq("conflict")
    end

    it "logs failed on generic error and re-raises" do
      drive = instance_double(GoogleDriveService)
      allow(GoogleDriveService).to receive(:new).with(ds).and_return(drive)
      allow(drive).to receive(:push_workbook!).and_raise(GoogleDriveService::Error, "Network down")

      expect { described_class.new(ds).push! }.to raise_error(GoogleDriveService::Error)
      expect(SyncLog.order(:created_at).last.status).to eq("failed")
    end
  end

  describe "#pull!" do
    it "updates existing tx by UID, matches UID-less tx 1-to-1, creates new accounts/txs, and upserts yearly opening balances" do
      existing = Transaction.create!(external_uid: "uid_existing", bank_account: sbi, tx_type: "expense", tx_date: Date.new(2026, 12, 1), amount: 100, description: "Old Desc", expense_type: food)
      untagged = Transaction.create!(external_uid: "uid_local_only", bank_account: sbi, tx_type: "income", tx_date: Date.new(2026, 12, 2), amount: 500, description: "Local Cash", income_type: salary)

      parsed_payload = {
        sheets: [
          {
            sheet_name: "SBI",
            opening_balance: 20_000.0,
            rows: [
              { external_uid: "uid_existing", tx_date: Date.new(2026, 12, 1), tx_type: "expense", category: "Food & Dining", description: "Updated Desc", mode: "UPI", amount: 150.0, notes: "Edited" },
              { external_uid: "", tx_date: Date.new(2026, 12, 2), tx_type: "income", category: "Salary", description: "Typed in Excel", mode: "UPI", amount: 500.0, notes: "" },
              { external_uid: "uid_new", tx_date: Date.new(2026, 12, 3), tx_type: "income", category: "Bonus", description: "Year End Bonus", mode: "NEFT / IMPS", amount: 15_000.0, notes: "" }
            ]
          },
          {
            sheet_name: "ICICI Wealth",
            opening_balance: 50_000.0,
            rows: [
              { external_uid: "uid_icici", tx_date: Date.new(2026, 12, 4), tx_type: "expense", category: "Travel", description: "Flight", mode: "Credit Card", amount: 4_000.0, notes: "" }
            ]
          }
        ],
        yearly_opening_balances: [
          { year: 2026, account_label: "SBI", opening_balance: 30_000.0, notes: "FY start" },
          { year: 2026, account_label: "Missing Account", opening_balance: 1_000.0, notes: "Ignored" }
        ]
      }

      drive = instance_double(GoogleDriveService)
      allow(GoogleDriveService).to receive(:new).with(ds).and_return(drive)
      allow(drive).to receive(:pull_latest!).and_return("fake-xlsx-bytes")
      allow(XlsxParser).to receive(:parse_binary).with("fake-xlsx-bytes").and_return(parsed_payload)

      result = described_class.new(ds).pull!

      expect(result[:ok]).to be true
      expect(result[:created]).to eq(2)
      expect(result[:updated]).to eq(1)
      expect(result[:created_accounts]).to eq(1)

      expect(sbi.reload.opening_balance).to eq(20_000.to_d)
      expect(existing.reload.description).to eq("Updated Desc")
      expect(existing.amount).to eq(150.to_d)
      expect(untagged.reload.description).to eq("Local Cash")
      expect(Transaction.find_by!(external_uid: "uid_new")).to be_synced
      expect(BankAccount.find_by!(sheet_name: "ICICI Wealth").opening_balance).to eq(50_000.to_d)
      expect(sbi.yearly_opening_balances.find_by!(year: 2026).opening_balance).to eq(30_000.to_d)

      log = SyncLog.order(:created_at).last
      expect(log.direction).to eq("pull")
      expect(log.status).to eq("success")
    end

    it "marks updated existing transactions as synced after pull" do
      pending "Existing bug: Transaction#mark_unsynced_if_changed clears synced_at during DriveSyncService#pull! update!"
      existing = Transaction.create!(external_uid: "uid_sync_check", bank_account: sbi, tx_type: "expense", tx_date: Date.new(2026, 12, 1), amount: 100, description: "Old", expense_type: food)
      drive = instance_double(GoogleDriveService, pull_latest!: "bytes")
      allow(GoogleDriveService).to receive(:new).with(ds).and_return(drive)
      allow(XlsxParser).to receive(:parse_binary).and_return(
        sheets: [ { sheet_name: "SBI", opening_balance: 10_000.0, rows: [
          { external_uid: "uid_sync_check", tx_date: Date.new(2026, 12, 1), tx_type: "expense", category: "Food & Dining", description: "New", mode: "UPI", amount: 120.0, notes: "" }
        ] } ],
        yearly_opening_balances: []
      )

      described_class.new(ds).pull!
      expect(existing.reload).to be_synced
    end

    it "logs failed SyncLog and re-raises on error" do
      drive = instance_double(GoogleDriveService)
      allow(GoogleDriveService).to receive(:new).with(ds).and_return(drive)
      allow(drive).to receive(:pull_latest!).and_raise(GoogleDriveService::Error, "Download failed")

      expect { described_class.new(ds).pull! }.to raise_error(GoogleDriveService::Error, "Download failed")
      expect(SyncLog.order(:created_at).last.status).to eq("failed")
    end
  end
end
