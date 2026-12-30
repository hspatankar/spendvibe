# frozen_string_literal: true

require "rails_helper"
require "rake"

RSpec.describe "db backup rake tasks" do
  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?("db:backup_local")
  end

  before do
    Rake::Task["db:backup_local"].reenable
    Rake::Task["db:backup_to_drive"].reenable
  end

  it "invokes DatabaseBackupService#backup_local! for db:backup_local" do
    service = instance_double(DatabaseBackupService)
    allow(DatabaseBackupService).to receive(:new).with(no_args).and_return(service)
    expect(service).to receive(:backup_local!).and_return(summary: "Saved local SQL", path: "/tmp/backup.sql")

    expect { Rake::Task["db:backup_local"].invoke }.to output(/Saved local SQL/).to_stdout
  end

  it "aborts db:backup_to_drive when no connected DriveSession exists" do
    expect { Rake::Task["db:backup_to_drive"].invoke }.to raise_error(SystemExit, /No connected Google Drive session/)
  end

  it "invokes DatabaseBackupService#backup_to_drive! when Drive is connected" do
    ds = DriveSession.create!(
      session_key: "rake-#{SecureRandom.hex(4)}",
      mode: "drive",
      access_token: "tok",
      refresh_token: "ref",
      token_expires_at: 1.hour.from_now
    )
    service = instance_double(DatabaseBackupService)
    allow(DatabaseBackupService).to receive(:new).with(ds).and_return(service)
    expect(service).to receive(:backup_to_drive!).and_return(summary: "Backed up to Drive")

    expect { Rake::Task["db:backup_to_drive"].invoke }.to output(/Backed up to Drive/).to_stdout
  end
end
