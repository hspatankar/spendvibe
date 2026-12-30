# frozen_string_literal: true

require "rails_helper"
require "tempfile"
require "rack/test"

RSpec.describe "Imports", type: :request do
  let(:user) { User.create!(email: "imp@spendvibe.local", password: "password123", password_confirmation: "password123") }
  let!(:bank) { Bank.create!(name: "ICICI", color_hex: "#ea580c") }
  let!(:acct) { BankAccount.create!(bank: bank, name: "ICICI Salary", sheet_name: "ICICI Salary") }
  let!(:food) { ExpenseType.create!(name: "Food & Dining", color_hex: "#f97316") }

  before { sign_in user }

  after do
    DriveSession.find_each do |ds|
      path = Rails.root.join("tmp", "imports", "#{ds.session_key}.json")
      File.delete(path) if File.exist?(path)
    end
  end

  it "alerts when preview is submitted without a file or with an invalid file" do
    post preview_import_path
    expect(response).to redirect_to(new_import_path)
    expect(flash[:alert]).to include("Choose an .xlsx or .csv")

    Tempfile.create([ "bad_", ".xls" ]) do |tf|
      tf.write("binary")
      tf.flush
      upload = Rack::Test::UploadedFile.new(tf.path, "application/vnd.ms-excel", original_filename: "old.xls")
      post preview_import_path, params: { file: upload, default_account_id: acct.id }
      expect(response).to redirect_to(new_import_path)
      expect(flash[:alert]).to include("Legacy .xls")
    end
  end

  it "alerts when confirming with no pending import" do
    post confirm_import_path
    expect(response).to redirect_to(new_import_path)
    expect(flash[:alert]).to include("No pending import")
  end

  it "previews CSV with duplicate tagging, imports selected rows, and supports cancel" do
    Transaction.create!(bank_account: acct, tx_type: "expense", tx_date: Date.new(2026, 12, 10), amount: 2500, description: "Render Server", expense_type: food)

    csv_body = "Date,Narration,Withdrawal Amt.,Deposit Amt.\n" \
               "10/12/2026,RENDER SERVER,2500.00,\n" \
               "14/12/2026,UPI/DR/SWIGGY DINNER,550.00,\n"

    Tempfile.create([ "icici_stmt_", ".csv" ]) do |tf|
      tf.write(csv_body)
      tf.flush
      upload = Rack::Test::UploadedFile.new(tf.path, "text/csv", original_filename: "icici.csv")
      post preview_import_path, params: { file: upload, default_account_id: acct.id }
    end

    expect(response).to redirect_to(new_import_path)
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Duplicate")

    # Confirming with zero selected rows alerts
    post confirm_import_path, params: { rows: {} }
    expect(response).to redirect_to(new_import_path)
    expect(flash[:alert]).to include("Select at least one row")

    ds = DriveSession.order(:created_at).last
    pending = JSON.parse(File.read(Rails.root.join("tmp", "imports", "#{ds.session_key}.json")))
    rows_params = pending["rows"].each_with_object({}) do |r, h|
      h[r["temp_id"]] = { "selected" => r["dup_status"] == "duplicate" ? "0" : "1", "bank_account_id" => r["bank_account_id"], "category" => r["category"] }
    end

    expect { post confirm_import_path, params: { rows: rows_params } }.to change(Transaction, :count).by(1)
    expect(response).to redirect_to(root_path(account_id: "all", month: "2026-12"))
    expect(SyncLog.where(direction: "import", status: "success").count).to eq(1)

    delete cancel_import_path
    expect(response).to redirect_to(root_path)
  end
end
