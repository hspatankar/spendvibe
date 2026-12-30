# frozen_string_literal: true

class ApplicationController < ActionController::Base
  allow_browser versions: :modern
  before_action :authenticate_user!
  helper_method :current_drive_session, :pending_sync_count, :format_inr, :format_short_inr

  private

  def current_drive_session
    @current_drive_session ||= begin
      key = session[:drive_session_key].presence
      ds = DriveSession.for_key(key) || DriveSession.order(updated_at: :desc).first
      if ds
        session[:drive_session_key] = ds.session_key
      else
        key = SecureRandom.uuid
        session[:drive_session_key] = key
        ds = DriveSession.create!(
          session_key: key,
          drive_folder_name: ENV["GOOGLE_DRIVE_FOLDER"].presence || "SpendVibe",
          drive_file_name: ENV["GOOGLE_DRIVE_FILENAME"].presence || "SpendVibe.xlsx",
          use_full_scope: ActiveModel::Type::Boolean.new.cast(ENV["GOOGLE_USE_FULL_SCOPE"]) || false
        )
      end
      ds
    end
  end

  def pending_sync_count
    @pending_sync_count ||= Transaction.unsynced.count
  end

  def format_inr(value, sign: false, compact: false)
    SpendVibeConstants.format_inr(value, sign: sign, compact: compact)
  end

  def format_short_inr(value)
    SpendVibeConstants.format_short_inr(value)
  end

  def handle_drive_error(error, redirect_target = sync_path)
    case error
    when GoogleDriveService::AuthError
      redirect_to drive_settings_path, alert: error.message
    when GoogleDriveService::ConflictError
      redirect_to sync_path(conflict: 1), alert: error.message
    else
      redirect_to redirect_target, alert: "Google Drive error: #{error.message}"
    end
  end
end
