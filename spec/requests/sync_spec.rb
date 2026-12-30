# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Sync", type: :request do
  let(:user) { User.create!(email: "sync@spendvibe.local", password: "password123", password_confirmation: "password123") }
  let!(:bank) { Bank.create!(name: "SBI", color_hex: "#2563eb") }
  let!(:acct) { BankAccount.create!(bank: bank, name: "SBI", sheet_name: "SBI") }

  before { sign_in user }

  def connect_drive_session!
    ds = DriveSession.create!(
      session_key: "connected-#{SecureRandom.hex(4)}",
      mode: "drive",
      access_token: "tok",
      refresh_token: "ref",
      token_expires_at: 1.hour.from_now,
      drive_file_id: "file_123456789012345",
      drive_file_name: "SpendVibe.xlsx"
    )
    ds
  end

  it "renders sync center page with backups section when connected" do
    ds = connect_drive_session!
    fake_drive = instance_double(GoogleDriveService, list_backups: [
      { "id" => "b1", "name" => "spendvibe_db_backup_20261230_100000.sql.gz", "createdTime" => "2026-12-30T10:00:00Z", "size" => "2048" }
    ])
    allow(GoogleDriveService).to receive(:new).with(ds).and_return(fake_drive)

    get sync_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("spendvibe_db_backup_20261230_100000.sql.gz")
  end

  it "redirects push, pull, and backup to drive settings when Drive is disconnected" do
    post sync_push_path
    expect(response).to redirect_to(drive_settings_path)

    post sync_pull_path
    expect(response).to redirect_to(drive_settings_path)

    post sync_backup_path
    expect(response).to redirect_to(drive_settings_path)
  end

  it "pushes, pulls, and handles Drive conflict/auth errors" do
    ds = connect_drive_session!
    sync_service = instance_double(DriveSyncService)
    allow(DriveSyncService).to receive(:new).with(ds).and_return(sync_service)

    allow(sync_service).to receive(:push!).with(force: false).and_return(summary: "Pushed ok")
    post sync_push_path
    expect(response).to redirect_to(sync_path)
    expect(flash[:notice]).to eq("Pushed ok")

    allow(sync_service).to receive(:push!).and_raise(GoogleDriveService::ConflictError, "Conflict detected")
    post sync_push_path
    expect(response).to redirect_to(sync_path(conflict: 1))

    allow(sync_service).to receive(:pull!).and_return(summary: "Pulled ok")
    post sync_pull_path
    expect(response).to redirect_to(sync_path)
    expect(flash[:notice]).to eq("Pulled ok")

    allow(sync_service).to receive(:pull!).and_raise(GoogleDriveService::AuthError, "Expired")
    post sync_pull_path
    expect(response).to redirect_to(drive_settings_path)
  end

  it "runs synchronous Drive DB backup and handles errors" do
    ds = connect_drive_session!
    bkp_service = instance_double(DatabaseBackupService)
    allow(DatabaseBackupService).to receive(:new).with(ds).and_return(bkp_service)

    allow(bkp_service).to receive(:backup_to_drive!).and_return(summary: "Backed up ok")
    post sync_backup_path
    expect(response).to redirect_to(sync_path)
    expect(flash[:notice]).to eq("Backed up ok")

    allow(bkp_service).to receive(:backup_to_drive!).and_raise(DatabaseBackupService::Error, "pg_dump missing")
    post sync_backup_path
    expect(response).to redirect_to(sync_path)
    expect(flash[:alert]).to eq("pg_dump missing")
  end

  it "downloads gzipped DB backup and handles DatabaseBackupService::Error" do
    bkp_service = instance_double(DatabaseBackupService, build_filename: "spendvibe_db_backup_test.sql.gz", dump_gzip_bytes: "gzdata".b)
    allow(DatabaseBackupService).to receive(:new).and_return(bkp_service)

    get download_db_backup_path
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq(GoogleDriveService::GZIP_MIME)
    expect(response.body).to eq("gzdata".b)
    expect(SyncLog.where(direction: "backup", status: "success").count).to eq(1)

    allow(bkp_service).to receive(:dump_gzip_bytes).and_raise(DatabaseBackupService::Error, "Dump failed")
    get download_db_backup_path
    expect(response).to redirect_to(sync_path)
    expect(flash[:alert]).to eq("Dump failed")
  end

  it "downloads the generated .xlsx workbook and logs export" do
    get download_workbook_path
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq(GoogleDriveService::XLSX_MIME)
    expect(SyncLog.where(direction: "export", status: "success").count).to eq(1)
  end
end
