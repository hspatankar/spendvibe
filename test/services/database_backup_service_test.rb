# frozen_string_literal: true

require "test_helper"
require "zlib"
require "stringio"

class DatabaseBackupServiceTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_seed
    @ds = DriveSession.create!(
      session_key: "backup-test-#{SecureRandom.hex(4)}",
      mode: "drive",
      access_token: "tok",
      refresh_token: "ref",
      token_expires_at: 1.hour.from_now
    )
  end

  test "dump_gzip_bytes creates a valid gzipped PostgreSQL SQL dump" do
    bytes = DatabaseBackupService.new(@ds).dump_gzip_bytes
    assert bytes.bytesize > 100
    sql = Zlib::GzipReader.new(StringIO.new(bytes)).read
    assert_includes sql, "CREATE TABLE public.transactions"
    assert_includes sql, "CREATE TABLE public.bank_accounts"
  end

  test "GoogleDriveService#upload_backup! keeps only latest and latest - 1 backups" do
    drive = GoogleDriveService.new(@ds)
    deleted_ids = []
    uploaded_payload = nil

    drive.define_singleton_method(:ensure_valid_token!) { "tok" }
    drive.define_singleton_method(:find_folder_by_name) { |_name| "folder-1" }
    drive.define_singleton_method(:upload_multipart_file) do |name:, mime_type:, parent_id:, binary_bytes:, error_prefix:|
      uploaded_payload = { name: name, mime_type: mime_type, parent_id: parent_id, size: binary_bytes.bytesize }
      { "id" => "new-3", "name" => name, "createdTime" => "2026-12-30T11:30:00Z" }
    end
    drive.define_singleton_method(:fetch_backups_in_folder) do |_folder_id, prefix:|
      [
        { "id" => "new-3", "name" => "#{prefix}20261230_113000.sql.gz", "createdTime" => "2026-12-30T11:30:00Z" },
        { "id" => "old-2", "name" => "#{prefix}20261229_100000.sql.gz", "createdTime" => "2026-12-29T10:00:00Z" },
        { "id" => "old-1", "name" => "#{prefix}20261228_100000.sql.gz", "createdTime" => "2026-12-28T10:00:00Z" },
        { "id" => "old-0", "name" => "#{prefix}20261227_100000.sql.gz", "createdTime" => "2026-12-27T10:00:00Z" }
      ]
    end
    drive.define_singleton_method(:delete_file!) { |id| deleted_ids << id; true }

    result = DatabaseBackupService.new(@ds, drive_client: drive).backup_to_drive!

    assert_equal GoogleDriveService::GZIP_MIME, uploaded_payload[:mime_type]
    assert_equal "folder-1", uploaded_payload[:parent_id]
    assert_equal [ "new-3", "old-2" ], result[:kept].map { |f| f["id"] }
    assert_equal [ "old-1", "old-0" ], deleted_ids

    log = SyncLog.order(:created_at).last
    assert_equal "backup", log.direction
    assert_equal "success", log.status
    assert_includes log.summary, "kept 2 latest"
    assert_includes log.summary, "deleted 2 old backups"
  end
end
