# frozen_string_literal: true

require "rails_helper"
require "stringio"
require "zlib"
require "tmpdir"

RSpec.describe DatabaseBackupService do
  let(:ds) do
    DriveSession.create!(
      session_key: "backup-spec-#{SecureRandom.hex(4)}",
      mode: "drive",
      access_token: "tok",
      refresh_token: "ref",
      token_expires_at: 1.hour.from_now
    )
  end

  describe "#build_filename" do
    it "formats UTC timestamp and extension" do
      time = Time.utc(2026, 12, 30, 6, 10, 35)
      expect(described_class.new.build_filename(time: time)).to eq("spendvibe_db_backup_20261230_061035.sql.gz")
      expect(described_class.new.build_filename(time: time, ext: "sql")).to eq("spendvibe_db_backup_20261230_061035.sql")
    end
  end

  describe "#dump_sql_bytes and #dump_gzip_bytes" do
    it "produces a valid gzipped PostgreSQL SQL dump containing app tables" do
      bytes = described_class.new(ds).dump_gzip_bytes
      expect(bytes.bytesize).to be > 100

      sql = Zlib::GzipReader.new(StringIO.new(bytes)).read
      expect(sql).to include("CREATE TABLE public.transactions")
      expect(sql).to include("CREATE TABLE public.bank_accounts")
    end

    it "raises Error when pg_dump cannot be found" do
      service = described_class.new(ds)
      allow(service).to receive(:find_pg_dump).and_return(nil)

      expect { service.dump_sql_bytes }.to raise_error(described_class::Error, /pg_dump executable not found/)
    end

    it "raises Error when pg_dump exits non-zero" do
      service = described_class.new(ds)
      allow(service).to receive(:find_pg_dump).and_return("/usr/bin/pg_dump")
      status = instance_double(Process::Status, success?: false, to_s: "exit 1")
      allow(Open3).to receive(:capture3).and_return([ "", "connection refused", status ])

      expect { service.dump_sql_bytes }.to raise_error(described_class::Error, /connection refused/)
    end
  end

  describe "#backup_to_drive!" do
    it "raises AuthError and logs failure when Drive is not connected" do
      disconnected = DriveSession.create!(session_key: "disc-#{SecureRandom.hex(4)}", mode: "welcome")

      expect do
        described_class.new(disconnected).backup_to_drive!
      end.to raise_error(GoogleDriveService::AuthError, /Connect Google Drive first/)

      log = SyncLog.order(:created_at).last
      expect(log.direction).to eq("backup")
      expect(log.status).to eq("failed")
    end

    it "uploads gzipped backup, keeps 2 latest, deletes stale backups, and logs success" do
      drive = instance_double(GoogleDriveService)
      expect(drive).to receive(:upload_backup!).with(
        hash_including(
          folder_name: described_class::BACKUP_FOLDER,
          prefix: described_class::BACKUP_PREFIX,
          mime_type: GoogleDriveService::GZIP_MIME,
          keep: 2
        )
      ).and_return(
        uploaded: { "id" => "new-3" },
        kept: [ { "id" => "new-3" }, { "id" => "old-2" } ],
        deleted: [ { "id" => "old-1" }, { "id" => "old-0" } ]
      )

      service = described_class.new(ds, drive_client: drive)
      allow(service).to receive(:dump_gzip_bytes).and_return("gzbytes".b)

      result = service.backup_to_drive!
      expect(result[:filename]).to match(/\Aspendvibe_db_backup_\d{8}_\d{6}\.sql\.gz\z/)
      expect(result[:size_bytes]).to eq(7)
      expect(result[:summary]).to include("kept 2 latest")
      expect(result[:summary]).to include("deleted 2 old backups")

      log = SyncLog.order(:created_at).last
      expect(log.direction).to eq("backup")
      expect(log.status).to eq("success")
    end

    it "logs failed SyncLog and re-raises on Drive upload failure" do
      drive = instance_double(GoogleDriveService)
      allow(drive).to receive(:upload_backup!).and_raise(GoogleDriveService::Error, "Quota exceeded")

      service = described_class.new(ds, drive_client: drive)
      allow(service).to receive(:dump_gzip_bytes).and_return("gzbytes".b)

      expect { service.backup_to_drive! }.to raise_error(GoogleDriveService::Error, "Quota exceeded")

      log = SyncLog.order(:created_at).last
      expect(log.direction).to eq("backup")
      expect(log.status).to eq("failed")
      expect(log.summary).to include("Quota exceeded")
    end
  end

  describe "#backup_local! and #local_backups" do
    it "writes local SQL backup, rotates older files beyond keep count, and logs success" do
      Dir.mktmpdir do |dir|
        backup_dir = Pathname.new(dir)
        stub_const("DatabaseBackupService::LOCAL_BACKUP_DIR", backup_dir)

        File.binwrite(backup_dir.join("spendvibe_db_backup_20261201_000001.sql"), "old1")
        File.binwrite(backup_dir.join("spendvibe_db_backup_20261202_000001.sql"), "old2")
        File.binwrite(backup_dir.join("unrelated.sql"), "keepme")

        service = described_class.new(ds)
        allow(service).to receive(:dump_sql_bytes).and_return("-- sql dump\n".b)
        allow(service).to receive(:build_filename).with(ext: "sql").and_return("spendvibe_db_backup_20261230_120000.sql")

        result = service.backup_local!(keep: 2)

        expect(File.exist?(result[:path])).to be true
        expect(result[:deleted].size).to eq(1)
        expect(result[:deleted].first).to include("20261201_000001.sql")
        expect(service.local_backups.map { |p| p.basename.to_s }).to eq([
          "spendvibe_db_backup_20261230_120000.sql",
          "spendvibe_db_backup_20261202_000001.sql"
        ])
        expect(File.exist?(backup_dir.join("unrelated.sql"))).to be true
        expect(result[:summary]).to include("deleted 1 old backup")

        log = SyncLog.order(:created_at).last
        expect(log.direction).to eq("backup")
        expect(log.status).to eq("success")
      end
    end

    it "returns an empty array when local backup directory does not exist" do
      stub_const("DatabaseBackupService::LOCAL_BACKUP_DIR", Rails.root.join("tmp", "nonexistent_backup_dir_#{SecureRandom.hex(4)}"))
      expect(described_class.new.local_backups).to eq([])
    end
  end
end
