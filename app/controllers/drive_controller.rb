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
    use_full_scope = params[:use_full_scope] == "1"

    @ds.oauth_client_id = client_id if client_id.present?
    @ds.oauth_client_secret = client_secret if client_secret.present?
    @ds.drive_folder_name = folder_name if folder_name.present?
    if file_name.present?
      @ds.drive_file_name = file_name.end_with?(".xlsx") ? file_name : "#{file_name}.xlsx"
    end
    @ds.use_full_scope = use_full_scope

    if file_input.present?
      extracted = SpendVibeConstants.extract_drive_file_id(file_input)
      if extracted.blank?
        return redirect_to drive_settings_path, alert: "Could not extract a valid Google Drive file ID from that link."
      end
      @ds.drive_file_id = extracted
      @ds.drive_web_view_link = "https://drive.google.com/file/d/#{extracted}/view"
    elsif params.key?(:drive_file_link)
      @ds.drive_file_id = nil
      @ds.drive_web_view_link = nil
    end

    @ds.save!

    unless @ds.oauth_configured?
      return redirect_to drive_settings_path, alert: "Enter both your Google OAuth Client ID and Client Secret (or set GOOGLE_CLIENT_ID / GOOGLE_CLIENT_SECRET in .env)."
    end

    state = SecureRandom.hex(24)
    session[:google_oauth_state] = state
    redirect_uri = "#{request.base_url}/auth/google/callback"
    auth_url = GoogleDriveService.new(@ds).authorization_url(redirect_uri: redirect_uri, state: state)
    redirect_to auth_url, allow_other_host: true
  end

  def callback
    @ds = current_drive_session
    if params[:error].present?
      return redirect_to drive_settings_path, alert: "Google sign-in cancelled: #{params[:error]}"
    end

    expected_state = session.delete(:google_oauth_state)
    if expected_state.blank? || params[:state] != expected_state
      return redirect_to drive_settings_path, alert: "Security state mismatch during Google sign-in. Please try again."
    end

    redirect_uri = "#{request.base_url}/auth/google/callback"
    drive = GoogleDriveService.new(@ds)
    drive.exchange_code!(code: params[:code], redirect_uri: redirect_uri)

    result = drive.connect_and_pull! do
      XlsxBuilder.build(transactions: [], opening_balances: SpendVibeConstants::BANK_NAMES.index_with { 0.0 })
    end
    @ds.update!(mode: "drive")

    msg = if result[:created]
      "Connected Google Drive & created #{@ds.drive_file_name} (4 sheets)!"
    else
      parsed = XlsxParser.parse_binary(result[:bytes])
      "Connected Google Drive & loaded #{parsed[:transactions].size} entries from #{@ds.drive_file_name}!"
    end

    redirect_to root_path, notice: msg
  rescue GoogleDriveService::Error => e
    redirect_to drive_settings_path, alert: e.message
  end

  def disconnect
    @ds = current_drive_session
    GoogleDriveService.new(@ds).revoke_token!
    @ds.disconnect_drive!
    redirect_to root_path, notice: "Disconnected from Google Drive."
  end

  def forget
    @ds = current_drive_session
    GoogleDriveService.new(@ds).revoke_token!
    @ds.forget_all!
    redirect_to root_path, notice: "Cleared saved Google Drive credentials and session."
  end
end
