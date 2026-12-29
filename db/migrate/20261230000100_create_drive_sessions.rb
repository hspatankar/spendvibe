class CreateDriveSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :drive_sessions do |t|
      t.string :session_key, null: false
      t.string :mode, null: false, default: "welcome" # welcome | drive | local

      # Encrypted Google OAuth credentials/tokens (ZERO financial data ever stored here)
      t.text :client_id_encrypted
      t.text :client_secret_encrypted
      t.text :access_token_encrypted
      t.text :refresh_token_encrypted
      t.datetime :token_expires_at
      t.string :scope

      # Drive .xlsx file pointer & optimistic concurrency metadata
      t.string :drive_file_id
      t.string :drive_folder_name, null: false, default: "SpendVibe"
      t.string :drive_file_name, null: false, default: "SpendVibe.xlsx"
      t.string :drive_web_view_link
      t.string :drive_mime_type
      t.string :remote_modified_time
      t.string :remote_md5
      t.string :account_email
      t.boolean :use_full_scope, null: false, default: false
      t.datetime :last_synced_at

      # Local .xlsx mode filename (bytes stored temporarily in tmp/workbooks/<session_key>.xlsx)
      t.string :local_file_name, null: false, default: "SpendVibe.xlsx"

      t.timestamps
    end

    add_index :drive_sessions, :session_key, unique: true
  end
end
