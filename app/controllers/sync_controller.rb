# frozen_string_literal: true

class SyncController < ApplicationController
  def index
    @ds = current_drive_session
    @pending_count = Transaction.unsynced.count
    @total_count = Transaction.count
    @account_count = BankAccount.active.count
    @sync_logs = SyncLog.recent
    @conflict = params[:conflict] == "1"
  end

  def push
    ds = current_drive_session
    return redirect_to drive_settings_path, alert: "Connect Google Drive first to sync your .xlsx workbook." unless ds.connected_to_drive?

    res = DriveSyncService.new(ds).push!(force: params[:force] == "1")
    redirect_back fallback_location: sync_path, notice: res[:summary]
  rescue GoogleDriveService::Error => e
    handle_drive_error(e, sync_path)
  end

  def pull
    ds = current_drive_session
    return redirect_to drive_settings_path, alert: "Connect Google Drive first to pull your .xlsx workbook." unless ds.connected_to_drive?

    res = DriveSyncService.new(ds).pull!
    redirect_to sync_path, notice: res[:summary]
  rescue GoogleDriveService::Error => e
    handle_drive_error(e, sync_path)
  end

  def download
    bytes = XlsxBuilder.build_from_database
    fname = current_drive_session.drive_file_name.presence || "SpendVibe.xlsx"
    SyncLog.create!(
      drive_session: current_drive_session,
      direction: "export",
      status: "success",
      records_count: Transaction.count,
      summary: "Downloaded #{fname} (#{BankAccount.active.count} account sheets, #{Transaction.count} entries)."
    )
    send_data bytes,
      filename: fname,
      type: GoogleDriveService::XLSX_MIME,
      disposition: "attachment"
  end
end
