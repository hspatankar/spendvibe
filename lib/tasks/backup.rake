# frozen_string_literal: true

namespace :db do
  desc "Take a local plain SQL backup in db/backups/ (keeps latest and latest - 1 only)"
  task backup_local: :environment do
    result = DatabaseBackupService.new.backup_local!
    puts result[:summary]
    puts "File: #{result[:path]}"
  end

  desc "Take a synchronous PostgreSQL backup to Google Drive (keeps latest and latest - 1 only)"
  task backup_to_drive: :environment do
    ds = DriveSession.order(updated_at: :desc).first
    abort "No connected Google Drive session found. Connect Drive at /drive/settings first." unless ds&.connected_to_drive?

    result = DatabaseBackupService.new(ds).backup_to_drive!
    puts result[:summary]
  end
end
