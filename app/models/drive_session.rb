# frozen_string_literal: true

# Stores ONLY encrypted server-side Google OAuth connection & Drive file pointers.
# ZERO financial data (transactions, balances, categories) is ever stored in the database.
class DriveSession < ApplicationRecord
  validates :session_key, presence: true, uniqueness: true
  validates :mode, inclusion: { in: %w[welcome drive local] }

  def self.encryptor
    secret = Rails.application.key_generator.generate_key("spendvibe_drive_session_v1", 32)
    ActiveSupport::MessageEncryptor.new(secret, serializer: JSON)
  end

  def self.for_key(key)
    return nil if key.blank?
    find_by(session_key: key)
  end

  # Environment helpers (supports GOOGLE_CLIENT_ID/GOOGLE_CLIENT_SECRET or CLIENT_ID/CLIENT_SECRET)
  def env_client_id
    ENV["GOOGLE_CLIENT_ID"].to_s.strip.presence || ENV["CLIENT_ID"].to_s.strip.presence
  end

  def env_client_secret
    ENV["GOOGLE_CLIENT_SECRET"].to_s.strip.presence || ENV["CLIENT_SECRET"].to_s.strip.presence
  end

  # Encrypted attribute helpers
  def oauth_client_id
    env_client_id || decrypt_value(client_id_encrypted).presence
  end

  def oauth_client_id=(val)
    self.client_id_encrypted = encrypt_value(val.to_s.strip.presence)
  end

  def oauth_client_secret
    env_client_secret || decrypt_value(client_secret_encrypted).presence
  end

  def oauth_client_secret=(val)
    self.client_secret_encrypted = encrypt_value(val.to_s.strip.presence)
  end

  def access_token
    decrypt_value(access_token_encrypted)
  end

  def access_token=(val)
    self.access_token_encrypted = encrypt_value(val.presence)
  end

  def refresh_token
    decrypt_value(refresh_token_encrypted)
  end

  def refresh_token=(val)
    self.refresh_token_encrypted = encrypt_value(val.presence)
  end

  def oauth_configured?
    oauth_client_id.present? && oauth_client_secret.present?
  end

  def env_oauth_configured?
    env_client_id.present? && env_client_secret.present?
  end

  def token_valid?
    access_token.present? && token_expires_at.present? && Time.current < (token_expires_at - 45.seconds)
  end

  def connected_to_drive?
    mode == "drive" && (token_valid? || refresh_token.present?)
  end

  def desired_scope
    use_full_scope? ? GoogleDriveService::SCOPE_FULL : GoogleDriveService::SCOPE_FILE
  end

  def effective_file_id
    drive_file_id.presence || ENV["GOOGLE_DRIVE_FILE_ID"].to_s.strip.presence
  end

  def read_only_sheet?
    drive_mime_type == GoogleDriveService::GSHEET_MIME
  end

  def local_workbook_path
    dir = Rails.root.join("tmp", "workbooks")
    FileUtils.mkdir_p(dir)
    safe_key = session_key.to_s.gsub(/[^a-zA-Z0-9_-]/, "")
    dir.join("#{safe_key}.xlsx")
  end

  def clear_local_workbook!
    path = local_workbook_path
    File.delete(path) if File.exist?(path)
  end

  def disconnect_drive!
    update!(
      mode: "welcome",
      access_token: nil,
      refresh_token: nil,
      token_expires_at: nil,
      scope: nil,
      remote_modified_time: nil,
      remote_md5: nil,
      account_email: nil,
      drive_mime_type: nil,
      last_synced_at: nil
    )
  end

  def forget_all!
    clear_local_workbook!
    update!(
      mode: "welcome",
      client_id_encrypted: nil,
      client_secret_encrypted: nil,
      access_token_encrypted: nil,
      refresh_token_encrypted: nil,
      token_expires_at: nil,
      scope: nil,
      drive_file_id: nil,
      drive_folder_name: ENV["GOOGLE_DRIVE_FOLDER"].presence || "SpendVibe",
      drive_file_name: ENV["GOOGLE_DRIVE_FILENAME"].presence || "SpendVibe.xlsx",
      drive_web_view_link: nil,
      drive_mime_type: nil,
      remote_modified_time: nil,
      remote_md5: nil,
      account_email: nil,
      use_full_scope: ActiveModel::Type::Boolean.new.cast(ENV["GOOGLE_USE_FULL_SCOPE"]) || false,
      last_synced_at: nil
    )
  end

  private

  def encrypt_value(val)
    return nil if val.blank?
    self.class.encryptor.encrypt_and_sign(val)
  end

  def decrypt_value(cipher)
    return nil if cipher.blank?
    self.class.encryptor.decrypt_and_verify(cipher)
  rescue ActiveSupport::MessageEncryptor::InvalidMessage, ActiveSupport::MessageVerifier::InvalidSignature
    nil
  end
end
