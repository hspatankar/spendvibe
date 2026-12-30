# frozen_string_literal: true

require "open3"
require "stringio"
require "zlib"

# Synchronous PostgreSQL backup service.
# Runs directly on request (or via `bin/rails db:backup_to_drive`) — NOT in a background job.
# Retains strictly `KEEP_COUNT` (2) backups on Google Drive: latest and latest - 1.
class DatabaseBackupService
  BACKUP_FOLDER = ENV["GOOGLE_DRIVE_BACKUP_FOLDER"].presence || "SpendVibe DB Backups"
  LOCAL_BACKUP_DIR = Rails.root.join("db", "backups")
  BACKUP_PREFIX = "spendvibe_db_backup_"
  KEEP_COUNT = 2

  class Error < StandardError; end

  def initialize(drive_session = nil, drive_client: nil)
    @ds = drive_session
    @drive_client = drive_client
  end

  def backup_to_drive!
    raise GoogleDriveService::AuthError, "Connect Google Drive first to store database backups." unless @ds&.connected_to_drive?

    filename = build_filename
    gz_bytes = dump_gzip_bytes
    drive = @drive_client || GoogleDriveService.new(@ds)

    result = drive.upload_backup!(
      filename: filename,
      binary_bytes: gz_bytes,
      folder_name: BACKUP_FOLDER,
      prefix: BACKUP_PREFIX,
      mime_type: GoogleDriveService::GZIP_MIME,
      keep: KEEP_COUNT
    )

    deleted_count = result[:deleted].size
    kept_count = result[:kept].size
    size_kb = (gz_bytes.bytesize / 1024.0).round(1)
    summary = "Backed up DB to Drive as #{filename} (#{size_kb} KB) • kept #{kept_count} latest"
    summary += " • deleted #{deleted_count} old backup#{'s' if deleted_count != 1}" if deleted_count > 0

    SyncLog.create!(
      drive_session: @ds,
      direction: "backup",
      status: "success",
      records_count: Transaction.count,
      summary: summary
    )

    result.merge(filename: filename, size_bytes: gz_bytes.bytesize, summary: summary)
  rescue StandardError => e
    SyncLog.create(
      drive_session: @ds,
      direction: "backup",
      status: "failed",
      records_count: 0,
      summary: "DB backup failed: #{e.message}"
    )
    raise
  end

  def backup_local!(keep: KEEP_COUNT)
    FileUtils.mkdir_p(LOCAL_BACKUP_DIR)
    filename = build_filename(ext: "sql")
    path = LOCAL_BACKUP_DIR.join(filename)
    sql_bytes = dump_sql_bytes
    File.binwrite(path, sql_bytes)

    deleted = rotate_local_backups!(keep: keep)
    size_kb = (sql_bytes.bytesize / 1024.0).round(1)
    summary = "Saved local SQL backup #{filename} (#{size_kb} KB) in db/backups/ • kept #{[ local_backups.size, keep ].min} latest"
    summary += " • deleted #{deleted.size} old backup#{'s' if deleted.size != 1}" if deleted.any?

    SyncLog.create!(
      drive_session: @ds,
      direction: "backup",
      status: "success",
      records_count: Transaction.count,
      summary: summary
    )

    { path: path.to_s, filename: filename, size_bytes: sql_bytes.bytesize, deleted: deleted, summary: summary }
  end

  def local_backups
    return [] unless Dir.exist?(LOCAL_BACKUP_DIR)

    Dir.children(LOCAL_BACKUP_DIR)
       .select { |n| n.start_with?(BACKUP_PREFIX) && (n.end_with?(".sql") || n.end_with?(".sql.gz")) }
       .sort
       .reverse
       .map { |n| LOCAL_BACKUP_DIR.join(n) }
  end

  def build_filename(time: Time.current, ext: "sql.gz")
    "#{BACKUP_PREFIX}#{time.utc.strftime('%Y%m%d_%H%M%S')}.#{ext}"
  end

  def dump_sql_bytes
    pg_dump = find_pg_dump
    raise Error, "pg_dump executable not found. Ensure PostgreSQL client tools are installed." if pg_dump.blank?

    db_cfg = ActiveRecord::Base.connection_db_config.configuration_hash
    env = {}
    env["PGPASSWORD"] = db_cfg[:password].to_s if db_cfg[:password].present?

    cmd = [ pg_dump, "--clean", "--if-exists", "--no-owner", "--no-privileges" ]
    cmd += [ "-h", db_cfg[:host].to_s ] if db_cfg[:host].present?
    cmd += [ "-p", db_cfg[:port].to_s ] if db_cfg[:port].present?
    cmd += [ "-U", db_cfg[:username].to_s ] if db_cfg[:username].present?
    cmd << db_cfg[:database].to_s

    stdout, stderr, status = Open3.capture3(env, *cmd, binmode: true)
    unless status.success?
      raise Error, "pg_dump failed: #{stderr.to_s.strip.presence || status.to_s}"
    end

    stdout
  end

  def dump_gzip_bytes
    sql = dump_sql_bytes
    buffer = StringIO.new
    buffer.set_encoding(Encoding::BINARY)
    Zlib::GzipWriter.wrap(buffer) { |gz| gz.write(sql) }
    buffer.string
  end

  private

  def rotate_local_backups!(keep:)
    stale = local_backups.drop(keep)
    stale.each { |p| File.delete(p) if File.exist?(p) }
    stale.map(&:to_s)
  end

  def find_pg_dump
    candidates = [
      ENV["PG_DUMP_PATH"],
      "/opt/homebrew/bin/pg_dump",
      "/usr/local/bin/pg_dump",
      "/usr/bin/pg_dump"
    ].compact
    found = candidates.find { |p| File.executable?(p) }
    return found if found

    path_match, _, status = Open3.capture3("which", "pg_dump")
    status.success? ? path_match.strip.presence : nil
  rescue StandardError
    nil
  end
end
