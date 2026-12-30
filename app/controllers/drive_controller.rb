# frozen_string_literal: true

class DriveController < ApplicationController
  def settings
    @ds = current_drive_session
    @callback_url = "#{request.base_url}/auth/google/callback"
  end

  def connect
    @ds = current_drive_session
    client_id = params[:client_id].to_s.strip
    client_secret = params[:client_secret].to_s.strip
    file_input = params[:drive_file_link].to_s.strip
    folder_name = params[:drive_folder_name].to_s.strip
    file_name = params[:drive_file_name].to_s.strip

    unless @ds.env_oauth_configured?
      @ds.oauth_client_id = client_id if client_id.present?
      @ds.oauth_client_secret = client_secret if client_secret.present?
    end
    @ds.drive_folder_name = folder_name if folder_name.present?
    if file_name.present?
      @ds.drive_file_name = file_name.end_with?(".xlsx") ? file_name : "#{file_name}.xlsx"
    end
    @ds.use_full_scope = params[:use_full_scope] == "1"

    if file_input.present?
      extracted = SpendVibeConstants.extract_drive_file_id(file_input)
      return redirect_to drive_settings_path, alert: "Could not find a valid Google Drive file ID in that link." if extracted.blank?
      @ds.drive_file_id = extracted
      @ds.drive_web_view_link = "https://drive.google.com/file/d/#{extracted}/view"
    elsif params.key?(:drive_file_link)
      @ds.drive_file_id = nil
      @ds.drive_web_view_link = nil
    end

    @ds.save!
    unless @ds.oauth_configured?
      return redirect_to drive_settings_path, alert: "Set GOOGLE_CLIENT_ID / GOOGLE_CLIENT_SECRET (or CLIENT_ID / CLIENT_SECRET) in .env, or enter them below."
    end

    state = SecureRandom.hex(24)
    session[:google_oauth_state] = state
    redirect_to GoogleDriveService.new(@ds).authorization_url(redirect_uri: "#{request.base_url}/auth/google/callback", state: state), allow_other_host: true
  end

  def callback
    @ds = current_drive_session
    return redirect_to drive_settings_path, alert: "Google sign-in cancelled: #{params[:error]}" if params[:error].present?

    expected_state = session.delete(:google_oauth_state)
    if expected_state.blank? || params[:state] != expected_state
      return redirect_to drive_settings_path, alert: "Security state mismatch during Google sign-in. Please try again."
    end

    drive = GoogleDriveService.new(@ds)
    drive.exchange_code!(code: params[:code], redirect_uri: "#{request.base_url}/auth/google/callback")
    @ds.update!(mode: "drive")

    redirect_to sync_path, notice: "Connected Google Drive! Click 'Sync to Drive' to push your PostgreSQL data, or 'Pull from Drive' to import an existing .xlsx."
  rescue GoogleDriveService::Error => e
    redirect_to drive_settings_path, alert: e.message
  end

  def disconnect
    @ds = current_drive_session
    GoogleDriveService.new(@ds).revoke_token!
    @ds.disconnect_drive!
    redirect_to sync_path, notice: "Disconnected from Google Drive. Your local PostgreSQL data is untouched."
  end

  def forget
    @ds = current_drive_session
    GoogleDriveService.new(@ds).revoke_token!
    @ds.forget_all!
    redirect_to drive_settings_path, notice: "Cleared saved Google OAuth credentials. Local PostgreSQL data is untouched."
  end
end
