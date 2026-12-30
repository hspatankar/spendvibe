# frozen_string_literal: true

require "test_helper"

class SpendvibeFlowTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    Rails.application.load_seed
    @user = User.create!(email: "tester@spendvibe.local", password: "password123", password_confirmation: "password123")
  end

  test "redirects unauthenticated visitors to Devise sign in page" do
    get root_path
    assert_redirected_to new_user_session_path

    follow_redirect!
    assert_response :success
    assert_includes response.body, "Sign in to SpendVibe"
    refute_includes response.body, "Connect Drive"
  end

  test "full PostgreSQL workflow: add bank & account, add income/expense types & budgets, transactions, CSV import, sync center & xlsx download" do
    sign_in @user

    # 1. Dashboard loads seeded accounts
    get root_path
    assert_response :success
    assert_includes response.body, "SBI"
    assert_includes response.body, "HDFC"
    assert_includes response.body, "Janata Sahakari"

    # 2. Add a new bank & bank account
    post banks_path, params: { bank: { name: "ICICI", full_name: "ICICI Bank", short_code: "ICICI", color_hex: "#ea580c" } }
    assert_redirected_to bank_accounts_path
    icici = Bank.find_by!(name: "ICICI")

    post bank_accounts_path, params: {
      bank_account: {
        bank_id: icici.id, name: "ICICI Salary", sheet_name: "ICICI Salary",
        account_type: "Savings", account_number_last4: "4321", opening_balance: "20000", color_hex: "#ea580c"
      }
    }
    assert_redirected_to bank_accounts_path
    icici_acct = BankAccount.find_by!(sheet_name: "ICICI Salary")

    # 3. Add custom income type, expense type with budget, and payment mode
    post income_types_path, params: { income_type: { name: "Consulting", color_hex: "#0ea5e9" } }
    post expense_types_path, params: { expense_type: { name: "Cloud Hosting", color_hex: "#9333ea", monthly_budget: "5000" } }
    post payment_modes_path, params: { payment_mode: { name: "Corporate Card" } }

    # 4. Add income & expense transactions (should be marked unsynced / pending)
    post transactions_path, params: {
      tx_type: "income", bank_account_id: icici_acct.id, tx_date: "2026-12-01",
      amount: "100000", description: "Client Retainer", income_type_id: IncomeType.find_by!(name: "Consulting").id,
      payment_mode_id: PaymentMode.find_by!(name: "NEFT / IMPS").id
    }
    post transactions_path, params: {
      tx_type: "expense", bank_account_id: icici_acct.id, tx_date: "2026-12-10",
      amount: "2500", description: "Render Server", expense_type_id: ExpenseType.find_by!(name: "Cloud Hosting").id,
      payment_mode_id: PaymentMode.find_by!(name: "Corporate Card").id
    }
    assert_equal 2, Transaction.unsynced.count

    # Check cookie has ZERO financial data
    follow_redirect!
    assert_response :success
    assert_includes response.body, "Render Server"
    assert_includes response.body, "Cloud Hosting"
    refute_includes response.headers["Set-Cookie"].to_s, "Render Server"

    # 5. CSV statement import with 1 duplicate + 1 new entry
    csv_body = "Date,Narration,Withdrawal Amt.,Deposit Amt.\n" \
               "10/12/2026,RENDER SERVER,2500.00,\n" \
               "14/12/2026,UPI/DR/SWIGGY DINNER,550.00,\n"
    Tempfile.create([ "icici_stmt_", ".csv" ]) do |tf|
      tf.write(csv_body)
      tf.flush
      upload = Rack::Test::UploadedFile.new(tf.path, "text/csv", original_filename: "icici_dec.csv")
      post preview_import_path, params: { file: upload, default_account_id: icici_acct.id }
      assert_redirected_to new_import_path
    end
    follow_redirect!
    assert_response :success
    assert_includes response.body, "Duplicate"

    ds = DriveSession.order(:created_at).last
    pending = JSON.parse(File.read(Rails.root.join("tmp", "imports", "#{ds.session_key}.json")))
    rows_params = {}
    pending["rows"].each do |r|
      rows_params[r["temp_id"]] = { "selected" => r["dup_status"] == "duplicate" ? "0" : "1", "bank_account_id" => r["bank_account_id"], "category" => r["category"] }
    end
    post confirm_import_path, params: { rows: rows_params }
    assert_equal 3, Transaction.count

    # 6. Sync center shows 3 pending & Download .xlsx exports all 4 accounts + Summary + Categories
    get sync_path
    assert_response :success
    assert_includes response.body, "Summary + Opening Balances + 4 accounts + Categories"
    assert_includes response.body, "3 total entries in Postgres"

    get download_workbook_path
    assert_response :success
    assert_equal GoogleDriveService::XLSX_MIME, response.media_type
    assert_equal 1, SyncLog.where(direction: "export").count

    parsed = XlsxParser.parse_binary(response.body)
    assert_equal 4, parsed[:sheets].size
    icici_rows = parsed[:sheets].find { |s| s[:sheet_name] == "ICICI Salary" }[:rows]
    assert_equal 3, icici_rows.size
  end
end
