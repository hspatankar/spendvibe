# frozen_string_literal: true

class ApplicationController < ActionController::Base
  allow_browser versions: :modern
  helper_method :current_drive_session, :workbook_active?, :format_inr, :format_short_inr

  private

  def current_drive_session
    @current_drive_session ||= begin
      key = session[:drive_session_key].presence
      ds = DriveSession.for_key(key)
      unless ds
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

  def workbook_store
    @workbook_store ||= WorkbookStore.new(current_drive_session)
  end

  def workbook_active?
    current_drive_session.mode != "welcome"
  end

  def format_inr(value, sign: false, compact: false)
    SpendVibeConstants.format_inr(value, sign: sign, compact: compact)
  end

  def format_short_inr(value)
    SpendVibeConstants.format_short_inr(value)
  end

  def require_active_workbook!
    return if workbook_active?
    redirect_to root_path, alert: "Connect Google Drive or start a local .xlsx workbook first."
  end

  def handle_drive_error(error)
    case error
    when GoogleDriveService::AuthError
      flash[:alert] = "#{error.message}"
      redirect_to drive_settings_path
    when GoogleDriveService::ConflictError
      flash[:alert] = "#{error.message}"
      redirect_to root_path(bank: params[:return_bank], month: params[:return_month], conflict: 1)
    when GoogleDriveService::ReadOnlySheetError
      flash[:alert] = "#{error.message}"
      redirect_to root_path
    else
      flash[:alert] = "Google Drive error: #{error.message}"
      redirect_to root_path
    end
  end
end
