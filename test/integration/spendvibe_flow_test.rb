# frozen_string_literal: true

require "test_helper"

class SpendvibeFlowTest < ActionDispatch::IntegrationTest
  test "full local workbook flow: add income/expense, opening balance, CSV import, download .xlsx, zero financial data in cookies" do
    # 1. Welcome page
    get root_path
    assert_response :success
    assert_includes response.body, "Connect Google Drive"

    # 2. Start blank 4-sheet workbook
    post blank_workbook_path
    assert_redirected_to root_path
    follow_redirect!
    assert_response :success
    assert_includes response.body, "SBI"
    assert_includes response.body, "HDFC"
    assert_includes response.body, "Janata Sahakari"

    # 3. Update opening balances
    patch opening_balances_path, params: {
      opening_balances: { "SBI" => "10000", "HDFC" => "5000", "Janata Sahakari" => "12000" }
    }
    assert_redirected_to root_path(bank: "ALL")
    post transactions_path, params: {
      type: "Income", bank: "SBI", date: "2026-12-01", category: "Salary",
      mode: "NEFT / IMPS", description: "Monthly Salary", amount: "80000"
    }
    assert_redirected_to root_path(bank: "ALL", month: "2026-12")

    post transactions_path, params: {
      type: "Expense", bank: "HDFC", date: "2026-12-10", category: "Groceries",
      mode: "UPI", description: "BigBasket", amount: "3500"
    }
    assert_redirected_to root_path(bank: "ALL", month: "2026-12")

    follow_redirect!
    assert_response :success
    assert_includes response.body, "Monthly Salary"
    assert_includes response.body, "BigBasket"

    # Verify ZERO financial data in cookie header!
    cookie_header = response.headers["Set-Cookie"].to_s
    refute_includes cookie_header, "Monthly Salary"
    refute_includes cookie_header, "BigBasket"
    refute_includes cookie_header, "80000"

    # 5. Upload CSV statement with 1 duplicate + 1 new entry
    csv_body = "Date,Narration,Withdrawal Amt.,Deposit Amt.\n" \
               "10/12/2026,BIGBASKET ORDER,3500.00,\n" \
               "12/12/2026,UPI/DR/SWIGGY DINNER,620.00,\n"
    Tempfile.create([ "hdfc_stmt_", ".csv" ]) do |tf|
      tf.write(csv_body)
      tf.flush
      upload = Rack::Test::UploadedFile.new(tf.path, "text/csv", original_filename: "hdfc_dec.csv")
      post preview_import_path, params: { file: upload, default_bank: "HDFC" }
      assert_redirected_to new_import_path
    end

    follow_redirect!
    assert_response :success
    assert_includes response.body, "Duplicate"
    assert_includes response.body, "SWIGGY DINNER"

    # Read temp import row temp_ids from server-side preview HTML and confirm only SWIGGY
    ds = DriveSession.order(:created_at).last
    pending = JSON.parse(File.read(Rails.root.join("tmp", "imports", "#{ds.session_key}.json")))
    rows_params = {}
    pending["rows"].each do |r|
      rows_params[r["temp_id"]] = {
        "selected" => r["dup_status"] == "duplicate" ? "0" : "1",
        "bank" => r["bank"],
        "category" => r["category"]
      }
    end
    post confirm_import_path, params: { rows: rows_params }
    assert_redirected_to root_path(bank: "ALL", month: "2026-12")
    follow_redirect!
    assert_response :success
    assert_includes response.body, "SWIGGY DINNER"

    # 6. Download real .xlsx and verify 3 transactions across 4 sheets
    get download_workbook_path
    assert_response :success
    assert_equal GoogleDriveService::XLSX_MIME, response.media_type
    parsed = XlsxParser.parse_binary(response.body)
    assert_equal 3, parsed[:transactions].size
    assert_equal 10_000.0, parsed[:opening_balances]["SBI"]

    # 7. Drive settings page loads cleanly
    get drive_settings_path
    assert_response :success
    assert_includes response.body, "/auth/google/callback"
  end
end
