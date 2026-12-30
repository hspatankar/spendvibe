# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Drive", type: :request do
  let(:user) { User.create!(email: "drive@spendvibe.local", password: "password123", password_confirmation: "password123") }

  before { sign_in user }

  around do |example|
    keys = %w[GOOGLE_CLIENT_ID GOOGLE_CLIENT_SECRET CLIENT_ID CLIENT_SECRET]
    backup = keys.index_with { |k| ENV[k] }
    keys.each { |k| ENV.delete(k) }
    example.run
  ensure
    backup.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end

  it "renders settings page with callback URL" do
    get drive_settings_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("/auth/google/callback")
  end

  it "validates link and OAuth credentials on connect, then redirects to Google OAuth URL" do
    post connect_drive_path, params: { drive_file_link: "not-a-valid-id" }
    expect(response).to redirect_to(drive_settings_path)
    expect(flash[:alert]).to include("valid Google Drive file ID")

    post connect_drive_path, params: { drive_file_link: "" }
    expect(response).to redirect_to(drive_settings_path)
    expect(flash[:alert]).to include("GOOGLE_CLIENT_ID")

    post connect_drive_path, params: {
      client_id: "cid-123",
      client_secret: "sec-456",
      drive_folder_name: "MyFinance",
      drive_file_name: "Ledger",
      drive_file_link: "https://drive.google.com/file/d/1AbCdEfGhIjKlMnOpQrStUvWx/view",
      use_full_scope: "1"
    }
    expect(response).to have_http_status(:redirect)
    expect(response.location).to start_with(GoogleDriveService::AUTH_URL)

    ds = DriveSession.order(:updated_at).last
    expect(ds.drive_file_name).to eq("Ledger.xlsx")
    expect(ds.drive_folder_name).to eq("MyFinance")
    expect(ds.drive_file_id).to eq("1AbCdEfGhIjKlMnOpQrStUvWx")
    expect(ds.use_full_scope?).to be true
  end

  it "handles OAuth callback cancellation, state mismatch, exchange error, and success" do
    get google_oauth_callback_path, params: { error: "access_denied" }
    expect(response).to redirect_to(drive_settings_path)
    expect(flash[:alert]).to include("access_denied")

    get google_oauth_callback_path, params: { code: "abc", state: "wrong" }
    expect(response).to redirect_to(drive_settings_path)
    expect(flash[:alert]).to include("Security state mismatch")

    # Establish session OAuth state
    post connect_drive_path, params: { client_id: "cid", client_secret: "sec" }
    state = URI.decode_www_form(URI.parse(response.location).query).to_h["state"]

    drive = instance_double(GoogleDriveService, authorization_url: "#{GoogleDriveService::AUTH_URL}?state=mock2")
    allow(GoogleDriveService).to receive(:new).and_return(drive)
    allow(drive).to receive(:exchange_code!).and_raise(GoogleDriveService::Error, "Bad code")
    get google_oauth_callback_path, params: { code: "bad", state: state }
    expect(response).to redirect_to(drive_settings_path)
    expect(flash[:alert]).to eq("Bad code")

    state2 = nil
    allow(drive).to receive(:authorization_url) do |redirect_uri:, state:|
      state2 = state
      "#{GoogleDriveService::AUTH_URL}?state=#{state}"
    end
    post connect_drive_path, params: { client_id: "cid", client_secret: "sec" }
    allow(drive).to receive(:exchange_code!).and_return({})
    get google_oauth_callback_path, params: { code: "good", state: state2 }
    expect(response).to redirect_to(sync_path)
    expect(DriveSession.order(:updated_at).last.mode).to eq("drive")
  end

  it "disconnects and forgets credentials cleanly" do
    ds = DriveSession.create!(
      session_key: "drv-#{SecureRandom.hex(4)}",
      mode: "drive",
      oauth_client_id: "cid",
      oauth_client_secret: "sec",
      access_token: "acc",
      refresh_token: "ref"
    )
    drive = instance_double(GoogleDriveService, revoke_token!: nil)
    allow(GoogleDriveService).to receive(:new).and_return(drive)

    post disconnect_drive_path
    expect(response).to redirect_to(sync_path)
    expect(ds.reload.refresh_token).to be_nil
    expect(ds.oauth_client_id).to eq("cid")

    post forget_drive_path
    expect(response).to redirect_to(drive_settings_path)
    expect(ds.reload.client_id_encrypted).to be_nil
  end
end
