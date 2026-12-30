# frozen_string_literal: true

require "rails_helper"

RSpec.describe GoogleDriveService do
  around do |example|
    keys = %w[GOOGLE_CLIENT_ID GOOGLE_CLIENT_SECRET CLIENT_ID CLIENT_SECRET]
    backup = keys.index_with { |k| ENV[k] }
    keys.each { |k| ENV.delete(k) }
    example.run
  ensure
    backup.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end

  let(:ds) do
    DriveSession.create!(
      session_key: "gdrive-spec-#{SecureRandom.hex(4)}",
      mode: "drive",
      oauth_client_id: "client-id",
      oauth_client_secret: "client-secret",
      access_token: "valid-access-token",
      refresh_token: "valid-refresh-token",
      token_expires_at: 1.hour.from_now,
      drive_file_id: "file_123456789012345",
      drive_file_name: "SpendVibe.xlsx",
      drive_folder_name: "SpendVibe"
    )
  end

  def fake_response(code, body)
    klass = case code.to_s
    when "200", "201" then Net::HTTPOK
    when "401" then Net::HTTPUnauthorized
    when "500" then Net::HTTPInternalServerError
    else Net::HTTPBadRequest
    end
    res = klass.new("1.1", code.to_s, "")
    allow(res).to receive(:body).and_return(body)
    res
  end

  describe "#authorization_url" do
    it "builds Google OAuth2 authorization URL with offline consent and selected scope" do
      url = described_class.new(ds).authorization_url(redirect_uri: "http://localhost:3000/auth/google/callback", state: "abc")
      uri = URI.parse(url)
      params = URI.decode_www_form(uri.query).to_h

      expect(uri.host).to eq("accounts.google.com")
      expect(params["client_id"]).to eq("client-id")
      expect(params["redirect_uri"]).to eq("http://localhost:3000/auth/google/callback")
      expect(params["response_type"]).to eq("code")
      expect(params["access_type"]).to eq("offline")
      expect(params["prompt"]).to eq("consent")
      expect(params["scope"]).to eq("#{GoogleDriveService::SCOPE_FILE} email")
      expect(params["state"]).to eq("abc")
    end
  end

  describe "#exchange_code!" do
    it "stores tokens and fetches the user account email" do
      service = described_class.new(ds)
      allow(service).to receive(:http_request) do |uri, _req|
        if uri.host == "oauth2.googleapis.com"
          fake_response(200, JSON.generate(access_token: "new-acc", refresh_token: "new-ref", expires_in: 3600, scope: "drive.file"))
        else
          fake_response(200, JSON.generate(user: { emailAddress: "harish@example.com" }))
        end
      end

      service.exchange_code!(code: "auth-code", redirect_uri: "http://localhost:3000/auth/google/callback")
      ds.reload

      expect(ds.access_token).to eq("new-acc")
      expect(ds.refresh_token).to eq("new-ref")
      expect(ds.scope).to eq("drive.file")
      expect(ds.account_email).to eq("harish@example.com")
    end
  end

  describe "#ensure_valid_token!" do
    it "returns existing token when valid" do
      expect(described_class.new(ds).ensure_valid_token!).to eq("valid-access-token")
    end

    it "refreshes expired token using refresh_token" do
      ds.update!(token_expires_at: 10.minutes.ago)
      service = described_class.new(ds)
      allow(service).to receive(:http_request).and_return(
        fake_response(200, JSON.generate(access_token: "refreshed-tok", expires_in: 3600))
      )

      expect(service.ensure_valid_token!).to eq("refreshed-tok")
      expect(ds.reload.access_token).to eq("refreshed-tok")
    end

    it "raises AuthError when refresh_token is missing or refresh fails" do
      ds.update!(token_expires_at: 10.minutes.ago, refresh_token: nil)
      expect { described_class.new(ds).ensure_valid_token! }.to raise_error(GoogleDriveService::AuthError, /disconnected/)

      ds.update!(refresh_token: "revoked")
      service = described_class.new(ds)
      allow(service).to receive(:http_request).and_return(
        fake_response(401, JSON.generate(error_description: "Token revoked"))
      )
      expect { service.ensure_valid_token! }.to raise_error(GoogleDriveService::AuthError, /expired or was revoked/)
    end
  end

  describe "#connect_and_pull! and #pull_latest!" do
    it "downloads linked file metadata and bytes" do
      service = described_class.new(ds)
      allow(service).to receive(:http_request) do |uri, _req|
        if uri.query.to_s.include?("fields=")
          fake_response(200, JSON.generate(id: ds.drive_file_id, name: "SpendVibe.xlsx", mimeType: GoogleDriveService::XLSX_MIME, md5Checksum: "m1", modifiedTime: "t1", trashed: false))
        else
          fake_response(200, "PK-xlsx-bytes")
        end
      end

      res = service.connect_and_pull! { "initial" }
      expect(res[:created]).to be false
      expect(res[:bytes]).to eq("PK-xlsx-bytes")
      expect(ds.reload.remote_md5).to eq("m1")
    end

    it "exports native Google Sheets as xlsx during pull_latest!" do
      service = described_class.new(ds)
      captured_url = nil
      allow(service).to receive(:http_request) do |uri, _req|
        if uri.query.to_s.include?("fields=")
          fake_response(200, JSON.generate(id: ds.drive_file_id, name: "MySheet", mimeType: GoogleDriveService::GSHEET_MIME, trashed: false))
        else
          captured_url = uri.to_s
          fake_response(200, "exported-xlsx")
        end
      end

      expect(service.pull_latest!).to eq("exported-xlsx")
      expect(captured_url).to include("/export?mimeType=")
    end

    it "raises Error when file is trashed or missing" do
      service = described_class.new(ds)
      allow(service).to receive(:http_request).and_return(
        fake_response(200, JSON.generate(id: ds.drive_file_id, name: "Trash.xlsx", trashed: true))
      )
      expect { service.pull_latest! }.to raise_error(GoogleDriveService::Error, /Trash/)

      ds.update!(drive_file_id: nil)
      allow(ds).to receive(:effective_file_id).and_return(nil)
      expect { service.pull_latest! }.to raise_error(GoogleDriveService::Error, /No Google Drive file is linked/)
    end

    it "finds existing workbook by name when no file ID is linked" do
      ds.update!(drive_file_id: nil)
      allow(ds).to receive(:effective_file_id).and_return(nil)
      service = described_class.new(ds)
      allow(service).to receive(:http_request) do |uri, _req|
        if uri.query.to_s.include?("orderBy=")
          fake_response(200, JSON.generate(files: [ { id: "found-1", name: "SpendVibe.xlsx", mimeType: GoogleDriveService::XLSX_MIME } ]))
        else
          fake_response(200, "found-bytes")
        end
      end

      res = service.connect_and_pull! { "initial" }
      expect(res[:created]).to be false
      expect(res[:bytes]).to eq("found-bytes")
    end

    it "creates folder and workbook when none exists" do
      ds.update!(drive_file_id: nil)
      allow(ds).to receive(:effective_file_id).and_return(nil)
      service = described_class.new(ds)
      allow(service).to receive(:http_request) do |uri, req|
        if req.method == "GET"
          fake_response(200, JSON.generate(files: []))
        elsif uri.host == "www.googleapis.com" && uri.path == "/drive/v3/files"
          fake_response(200, JSON.generate(id: "folder-1", name: "SpendVibe"))
        else
          fake_response(200, JSON.generate(id: "created-1", name: "SpendVibe.xlsx", mimeType: GoogleDriveService::XLSX_MIME))
        end
      end

      res = service.connect_and_pull! { "initial-xlsx" }
      expect(res[:created]).to be true
      expect(res[:bytes]).to eq("initial-xlsx")
      expect(ds.reload.drive_file_id).to eq("created-1")
    end
  end

  describe "#push_workbook!" do
    it "raises ReadOnlySheetError for native Google Sheets" do
      ds.update!(drive_mime_type: GoogleDriveService::GSHEET_MIME)
      expect { described_class.new(ds).push_workbook!("bytes") }.to raise_error(GoogleDriveService::ReadOnlySheetError)
    end

    it "raises ConflictError when remote md5 changed unless force: true" do
      ds.update!(remote_md5: "old-md5")
      service = described_class.new(ds)
      allow(service).to receive(:http_request) do |_uri, req|
        if req.method == "GET"
          fake_response(200, JSON.generate(id: ds.drive_file_id, md5Checksum: "new-md5"))
        else
          fake_response(200, JSON.generate(id: ds.drive_file_id, name: "SpendVibe.xlsx", md5Checksum: "saved-md5"))
        end
      end

      expect { service.push_workbook!("bytes") }.to raise_error(GoogleDriveService::ConflictError)

      meta = service.push_workbook!("bytes", force: true)
      expect(meta["md5Checksum"]).to eq("saved-md5")
      expect(ds.reload.remote_md5).to eq("saved-md5")
    end
  end

  describe "#upload_backup!, #list_backups, #delete_file!, and #revoke_token!" do
    it "uploads backup, retains newest keep count, and deletes stale files" do
      service = described_class.new(ds)
      deleted_paths = []
      allow(service).to receive(:http_request) do |uri, req|
        if req.method == "GET" && uri.query.to_s.include?("mimeType")
          fake_response(200, JSON.generate(files: [ { id: "bkp-folder", name: "SpendVibe DB Backups" } ]))
        elsif req.method == "POST"
          fake_response(200, JSON.generate(id: "b3", name: "spendvibe_db_backup_20261230.sql.gz", createdTime: "2026-12-30T10:00:00Z"))
        elsif req.method == "GET" && uri.query.to_s.include?("orderBy")
          fake_response(200, JSON.generate(files: [
            { id: "b3", name: "spendvibe_db_backup_20261230.sql.gz", createdTime: "2026-12-30T10:00:00Z" },
            { id: "b2", name: "spendvibe_db_backup_20261229.sql.gz", createdTime: "2026-12-29T10:00:00Z" },
            { id: "b1", name: "spendvibe_db_backup_20261228.sql.gz", createdTime: "2026-12-28T10:00:00Z" },
            { id: "other", name: "other_file.sql.gz", createdTime: "2026-12-30T11:00:00Z" }
          ]))
        elsif req.method == "DELETE"
          deleted_paths << uri.path
          fake_response(200, "")
        end
      end

      res = service.upload_backup!(filename: "spendvibe_db_backup_20261230.sql.gz", binary_bytes: "gz".b, keep: 2)
      expect(res[:kept].map { |f| f["id"] }).to eq([ "b3", "b2" ])
      expect(res[:deleted].map { |f| f["id"] }).to eq([ "b1" ])
      expect(deleted_paths).to eq([ "/drive/v3/files/b1" ])
    end

    it "returns [] from list_backups when folder does not exist" do
      service = described_class.new(ds)
      allow(service).to receive(:http_request).and_return(fake_response(200, JSON.generate(files: [])))
      expect(service.list_backups).to eq([])
    end

    it "raises Error on non-2xx DELETE responses and ignores errors during revoke_token!" do
      service = described_class.new(ds)
      allow(service).to receive(:http_request).and_return(fake_response(500, JSON.generate(error: { message: "Boom" })))
      expect { service.delete_file!("b1") }.to raise_error(GoogleDriveService::Error, /Boom/)

      allow(service).to receive(:http_request).and_raise(StandardError, "timeout")
      expect { service.revoke_token! }.not_to raise_error
    end
  end
end
