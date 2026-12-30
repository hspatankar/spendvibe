# frozen_string_literal: true

require "rails_helper"

RSpec.describe DriveSession, type: :model do
  let(:session_key) { "ds-#{SecureRandom.hex(4)}" }
  let(:ds) { described_class.create!(session_key: session_key) }

  around do |example|
    keys = %w[GOOGLE_CLIENT_ID GOOGLE_CLIENT_SECRET CLIENT_ID CLIENT_SECRET GOOGLE_DRIVE_FILE_ID GOOGLE_USE_FULL_SCOPE]
    backup = keys.index_with { |k| ENV[k] }
    keys.each { |k| ENV.delete(k) }
    example.run
  ensure
    backup.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end

  describe "validations and .for_key" do
    it "validates session_key presence/uniqueness and mode inclusion" do
      expect(described_class.new(session_key: nil)).not_to be_valid
      expect(described_class.new(session_key: ds.session_key)).not_to be_valid
      expect(described_class.new(session_key: "other", mode: "invalid")).not_to be_valid
    end

    it "finds by session_key and returns nil for blank keys" do
      expect(described_class.for_key(ds.session_key)).to eq(ds)
      expect(described_class.for_key("")).to be_nil
      expect(described_class.for_key("missing")).to be_nil
    end
  end

  describe "encrypted attributes and env precedence" do
    it "encrypts and decrypts client credentials and tokens" do
      ds.oauth_client_id = "db-client-id"
      ds.oauth_client_secret = "db-client-secret"
      ds.access_token = "acc-tok"
      ds.refresh_token = "ref-tok"
      ds.save!
      ds.reload

      expect(ds.client_id_encrypted).not_to eq("db-client-id")
      expect(ds.oauth_client_id).to eq("db-client-id")
      expect(ds.oauth_client_secret).to eq("db-client-secret")
      expect(ds.access_token).to eq("acc-tok")
      expect(ds.refresh_token).to eq("ref-tok")
      expect(ds.oauth_configured?).to be true
      expect(ds.env_oauth_configured?).to be false
    end

    it "returns nil when encrypted values are tampered with" do
      ds.update!(access_token_encrypted: "not-a-valid-ciphertext")
      expect(ds.access_token).to be_nil
    end

    it "prefers ENV credentials over stored encrypted values and supports CLIENT_ID/CLIENT_SECRET aliases" do
      ds.oauth_client_id = "db-id"
      ds.oauth_client_secret = "db-secret"
      ds.save!

      ENV["CLIENT_ID"] = "env-id"
      ENV["CLIENT_SECRET"] = "env-secret"

      expect(ds.env_oauth_configured?).to be true
      expect(ds.oauth_client_id).to eq("env-id")
      expect(ds.oauth_client_secret).to eq("env-secret")

      ENV["GOOGLE_CLIENT_ID"] = "google-id"
      ENV["GOOGLE_CLIENT_SECRET"] = "google-secret"
      expect(ds.oauth_client_id).to eq("google-id")
      expect(ds.oauth_client_secret).to eq("google-secret")
    end

    it "resolves effective_file_id from record first then ENV" do
      ENV["GOOGLE_DRIVE_FILE_ID"] = "env-file-id-12345"
      expect(ds.effective_file_id).to eq("env-file-id-12345")

      ds.drive_file_id = "db-file-id-67890"
      expect(ds.effective_file_id).to eq("db-file-id-67890")
    end
  end

  describe "connection and scope helpers" do
    it "evaluates token_valid? with a 45-second buffer" do
      ds.access_token = "tok"
      ds.token_expires_at = 60.seconds.from_now
      expect(ds.token_valid?).to be true

      ds.token_expires_at = 30.seconds.from_now
      expect(ds.token_valid?).to be false
    end

    it "evaluates connected_to_drive?, desired_scope, and read_only_sheet?" do
      ds.mode = "drive"
      ds.refresh_token = "ref"
      expect(ds.connected_to_drive?).to be true

      ds.mode = "welcome"
      expect(ds.connected_to_drive?).to be false

      ds.use_full_scope = false
      expect(ds.desired_scope).to eq(GoogleDriveService::SCOPE_FILE)
      ds.use_full_scope = true
      expect(ds.desired_scope).to eq(GoogleDriveService::SCOPE_FULL)

      ds.drive_mime_type = GoogleDriveService::GSHEET_MIME
      expect(ds.read_only_sheet?).to be true
      ds.drive_mime_type = GoogleDriveService::XLSX_MIME
      expect(ds.read_only_sheet?).to be false
    end
  end

  describe "workbook cleanup, #disconnect_drive!, and #forget_all!" do
    it "creates local_workbook_path and clears the file if present" do
      path = ds.local_workbook_path
      File.binwrite(path, "xlsx")
      expect(File.exist?(path)).to be true

      ds.clear_local_workbook!
      expect(File.exist?(path)).to be false
    end

    it "disconnects drive while preserving oauth credentials and file pointer" do
      ds.update!(
        mode: "drive",
        oauth_client_id: "cid",
        oauth_client_secret: "csec",
        access_token: "acc",
        refresh_token: "ref",
        token_expires_at: 1.hour.from_now,
        drive_file_id: "file-123",
        account_email: "user@example.com",
        scope: "drive.file",
        remote_md5: "abc",
        remote_modified_time: "2026-12-30T00:00:00Z",
        last_synced_at: Time.current
      )

      ds.disconnect_drive!
      ds.reload

      expect(ds.mode).to eq("welcome")
      expect(ds.access_token).to be_nil
      expect(ds.refresh_token).to be_nil
      expect(ds.account_email).to be_nil
      expect(ds.oauth_client_id).to eq("cid")
      expect(ds.drive_file_id).to eq("file-123")
    end

    it "forgets all saved credentials, tokens, file pointers, and local workbook" do
      path = ds.local_workbook_path
      File.binwrite(path, "xlsx")
      ds.update!(
        mode: "drive",
        oauth_client_id: "cid",
        oauth_client_secret: "csec",
        access_token: "acc",
        refresh_token: "ref",
        drive_file_id: "file-123",
        drive_web_view_link: "https://drive.google.com/file/d/file-123/view",
        account_email: "user@example.com"
      )

      ds.forget_all!
      ds.reload

      expect(File.exist?(path)).to be false
      expect(ds.mode).to eq("welcome")
      expect(ds.client_id_encrypted).to be_nil
      expect(ds.client_secret_encrypted).to be_nil
      expect(ds.drive_file_id).to be_nil
      expect(ds.drive_web_view_link).to be_nil
      expect(ds.account_email).to be_nil
    end
  end
end
