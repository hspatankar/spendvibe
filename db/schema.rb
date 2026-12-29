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

ActiveRecord::Schema[8.1].define(version: 2026_12_30_000100) do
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
end
