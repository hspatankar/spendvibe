# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2027_01_02_040137) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "bank_accounts", force: :cascade do |t|
    t.bigint "bank_id", null: false
    t.string "name", null: false
    t.string "sheet_name", null: false
    t.string "account_type", default: "Savings", null: false
    t.string "account_number_last4", limit: 8
    t.decimal "opening_balance", precision: 14, scale: 2, default: "0.0", null: false
    t.string "color_hex", default: "#2563eb", null: false
    t.text "notes"
    t.boolean "active", default: true, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["bank_id", "name"], name: "index_bank_accounts_on_bank_id_and_name", unique: true
    t.index ["bank_id"], name: "index_bank_accounts_on_bank_id"
    t.index ["sheet_name"], name: "index_bank_accounts_on_sheet_name", unique: true
  end

  create_table "banks", force: :cascade do |t|
    t.string "name", null: false
    t.string "short_code"
    t.string "full_name"
    t.string "color_hex", default: "#2563eb", null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_banks_on_name", unique: true
  end

  create_table "drive_sessions", force: :cascade do |t|
    t.string "session_key", null: false
    t.string "mode", default: "welcome", null: false
    t.text "client_id_encrypted"
    t.text "client_secret_encrypted"
    t.text "access_token_encrypted"
    t.text "refresh_token_encrypted"
    t.datetime "token_expires_at"
    t.string "scope"
    t.string "drive_file_id"
    t.string "drive_folder_name", default: "SpendVibe", null: false
    t.string "drive_file_name", default: "SpendVibe.xlsx", null: false
    t.string "drive_web_view_link"
    t.string "drive_mime_type"
    t.string "remote_modified_time"
    t.string "remote_md5"
    t.string "account_email"
    t.boolean "use_full_scope", default: false, null: false
    t.datetime "last_synced_at"
    t.string "local_file_name", default: "SpendVibe.xlsx", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["session_key"], name: "index_drive_sessions_on_session_key", unique: true
  end

  create_table "expense_types", force: :cascade do |t|
    t.string "name", null: false
    t.string "color_hex", default: "#e11d48", null: false
    t.decimal "monthly_budget", precision: 14, scale: 2
    t.string "description"
    t.boolean "is_default", default: false, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_expense_types_on_name", unique: true
  end

  create_table "income_types", force: :cascade do |t|
    t.string "name", null: false
    t.string "color_hex", default: "#059669", null: false
    t.string "description"
    t.boolean "is_default", default: false, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_income_types_on_name", unique: true
  end

  create_table "payment_modes", force: :cascade do |t|
    t.string "name", null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_payment_modes_on_name", unique: true
  end

  create_table "sync_logs", force: :cascade do |t|
    t.bigint "drive_session_id"
    t.string "direction", null: false
    t.string "status", null: false
    t.integer "records_count", default: 0, null: false
    t.text "summary"
    t.string "drive_file_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_sync_logs_on_created_at"
    t.index ["drive_session_id"], name: "index_sync_logs_on_drive_session_id"
  end

  create_table "transactions", force: :cascade do |t|
    t.bigint "bank_account_id", null: false
    t.bigint "income_type_id"
    t.bigint "expense_type_id"
    t.bigint "payment_mode_id"
    t.string "external_uid", null: false
    t.string "tx_type", null: false
    t.date "tx_date", null: false
    t.decimal "amount", precision: 14, scale: 2, null: false
    t.string "description", null: false
    t.string "reference_no"
    t.text "notes"
    t.datetime "synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "transfer_group_id"
    t.index ["bank_account_id", "tx_date"], name: "index_transactions_on_bank_account_id_and_tx_date"
    t.index ["bank_account_id"], name: "index_transactions_on_bank_account_id"
    t.index ["expense_type_id"], name: "index_transactions_on_expense_type_id"
    t.index ["external_uid"], name: "index_transactions_on_external_uid", unique: true
    t.index ["income_type_id"], name: "index_transactions_on_income_type_id"
    t.index ["payment_mode_id"], name: "index_transactions_on_payment_mode_id"
    t.index ["synced_at"], name: "index_transactions_on_synced_at"
    t.index ["transfer_group_id"], name: "index_transactions_on_transfer_group_id"
    t.index ["tx_date"], name: "index_transactions_on_tx_date"
    t.index ["tx_type"], name: "index_transactions_on_tx_type"
  end

  create_table "users", force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at"
    t.datetime "remember_created_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
  end

  create_table "yearly_opening_balances", force: :cascade do |t|
    t.bigint "bank_account_id", null: false
    t.integer "year", null: false
    t.decimal "opening_balance", precision: 14, scale: 2, default: "0.0", null: false
    t.string "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["bank_account_id", "year"], name: "index_yearly_opening_balances_on_bank_account_id_and_year", unique: true
    t.index ["bank_account_id"], name: "index_yearly_opening_balances_on_bank_account_id"
  end

  add_foreign_key "bank_accounts", "banks"
  add_foreign_key "sync_logs", "drive_sessions"
  add_foreign_key "transactions", "bank_accounts"
  add_foreign_key "transactions", "expense_types"
  add_foreign_key "transactions", "income_types"
  add_foreign_key "transactions", "payment_modes"
  add_foreign_key "yearly_opening_balances", "bank_accounts"
end
