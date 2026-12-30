# frozen_string_literal: true

require "net/http"
require "uri"
require "json"
require "securerandom"

# Server-side Google OAuth 2.0 Authorization Code Flow + Google Drive v3 API client.
# Uses refresh tokens stored encrypted server-side in DriveSession so users sign in ONCE
# and never have to reconnect Drive on page refresh or mobile reopen.
class GoogleDriveService
  XLSX_MIME = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  GZIP_MIME = "application/gzip"
  GSHEET_MIME = "application/vnd.google-apps.spreadsheet"
  FOLDER_MIME = "application/vnd.google-apps.folder"
  SCOPE_FILE = "https://www.googleapis.com/auth/drive.file"
  SCOPE_FULL = "https://www.googleapis.com/auth/drive"

  AUTH_URL = "https://accounts.google.com/o/oauth2/v2/auth"
  TOKEN_URL = "https://oauth2.googleapis.com/token"
  REVOKE_URL = "https://oauth2.googleapis.com/revoke"
  DRIVE_API = "https://www.googleapis.com/drive/v3"
  UPLOAD_API = "https://www.googleapis.com/upload/drive/v3"

  class Error < StandardError; end
  class AuthError < Error; end
  class ConflictError < Error; end
  class ReadOnlySheetError < Error; end

  def initialize(drive_session)
    @ds = drive_session
  end

  def authorization_url(redirect_uri:, state:)
    params = {
      client_id: @ds.oauth_client_id,
      redirect_uri: redirect_uri,
      response_type: "code",
      scope: "#{@ds.desired_scope} email",
      access_type: "offline",
      prompt: "consent",
      include_granted_scopes: "true",
      state: state
    }
    "#{AUTH_URL}?#{URI.encode_www_form(params)}"
  end

  def exchange_code!(code:, redirect_uri:)
    data = post_form(TOKEN_URL, {
      code: code,
      client_id: @ds.oauth_client_id,
      client_secret: @ds.oauth_client_secret,
      redirect_uri: redirect_uri,
      grant_type: "authorization_code"
    })
    apply_token_response!(data)
    fetch_account_email!
    data
  end

  def ensure_valid_token!
    return @ds.access_token if @ds.token_valid?
    raise AuthError, "Google Drive is disconnected. Please reconnect." if @ds.refresh_token.blank?

    data = post_form(TOKEN_URL, {
      refresh_token: @ds.refresh_token,
      client_id: @ds.oauth_client_id,
      client_secret: @ds.oauth_client_secret,
      grant_type: "refresh_token"
    })
    apply_token_response!(data)
    @ds.access_token
  rescue Error => e
    raise AuthError, "Google session expired or was revoked (#{e.message}). Please reconnect Drive."
  end

  def revoke_token!
    tok = @ds.refresh_token.presence || @ds.access_token
    return if tok.blank?
    uri = URI.parse(REVOKE_URL)
    req = Net::HTTP::Post.new(uri)
    req.set_form_data(token: tok)
    http_request(uri, req)
  rescue StandardError
    # ignore revoke errors on disconnect
  end

  # Resolves linked file ID -> search Drive by filename -> create fresh styled 4-sheet .xlsx
  def connect_and_pull!(&create_initial_binary)
    ensure_valid_token!
    file_id = @ds.effective_file_id

    if file_id.present?
      meta = get_metadata(file_id)
      raise Error, "'#{meta['name']}' is in Google Drive Trash." if meta["trashed"]
      apply_meta!(meta)
      bytes = download_bytes(meta)
      return { bytes: bytes, created: false, meta: meta }
    end

    existing = find_workbook_by_name(@ds.drive_file_name)
    if existing
      apply_meta!(existing)
      bytes = download_bytes(existing)
      return { bytes: bytes, created: false, meta: existing }
    end

    initial_bytes = create_initial_binary.call
    meta = create_workbook_file(initial_bytes)
    { bytes: initial_bytes, created: true, meta: meta }
  end

  def pull_latest!
    ensure_valid_token!
    file_id = @ds.effective_file_id
    raise Error, "No Google Drive file is linked." if file_id.blank?

    meta = get_metadata(file_id)
    raise Error, "'#{meta['name']}' is in Google Drive Trash." if meta["trashed"]
    apply_meta!(meta)
    download_bytes(meta)
  end

  def push_workbook!(binary_bytes, force: false)
    ensure_valid_token!
    file_id = @ds.effective_file_id
    raise Error, "No Google Drive file is linked." if file_id.blank?

    if @ds.read_only_sheet?
      raise ReadOnlySheetError, "'#{@ds.drive_file_name}' is a native Google Sheet (read-only). Download .xlsx or create SpendVibe.xlsx on Drive for 2-way sync."
    end

    # Optimistic conflict check before overwriting remote .xlsx
    if !force && (@ds.remote_md5.present? || @ds.remote_modified_time.present?)
      remote = get_metadata(file_id)
      changed = (@ds.remote_md5.present? && remote["md5Checksum"].present? && remote["md5Checksum"] != @ds.remote_md5) ||
                (@ds.remote_modified_time.present? && remote["modifiedTime"].present? && remote["modifiedTime"] != @ds.remote_modified_time)
      if changed
        raise ConflictError, "The .xlsx file on Google Drive was updated elsewhere. Refresh from Drive first so you don't overwrite those changes."
      end
    end

    uri = URI.parse("#{UPLOAD_API}/files/#{URI.encode_uri_component(file_id)}?uploadType=media&fields=id,name,mimeType,modifiedTime,md5Checksum,webViewLink")
    req = Net::HTTP::Patch.new(uri)
    req["Authorization"] = "Bearer #{@ds.access_token}"
    req["Content-Type"] = XLSX_MIME
    req.body = binary_bytes.b

    res = http_request(uri, req)
    handle_error!(res, "Failed to save .xlsx to Google Drive")
    meta = JSON.parse(res.body)
    apply_meta!(meta)
    meta
  end

  # Uploads a database backup file into a dedicated Drive folder and keeps only the
  # newest `keep` copies (default 2: latest and latest - 1).
  def upload_backup!(filename:, binary_bytes:, folder_name: "SpendVibe DB Backups", prefix: "spendvibe_db_backup_", mime_type: GZIP_MIME, keep: 2)
    ensure_valid_token!
    folder_id = find_folder_by_name(folder_name) || create_folder(folder_name)
    uploaded = upload_multipart_file(
      name: filename,
      mime_type: mime_type,
      parent_id: folder_id,
      binary_bytes: binary_bytes,
      error_prefix: "Failed to upload database backup to Google Drive"
    )

    all_backups = fetch_backups_in_folder(folder_id, prefix: prefix)
    kept = all_backups.first(keep)
    stale = all_backups.drop(keep)
    deleted = []
    stale.each do |file|
      delete_file!(file["id"])
      deleted << file
    end

    { uploaded: uploaded, kept: kept, deleted: deleted }
  end

  def list_backups(folder_name: "SpendVibe DB Backups", prefix: "spendvibe_db_backup_")
    ensure_valid_token!
    folder_id = find_folder_by_name(folder_name)
    return [] if folder_id.blank?

    fetch_backups_in_folder(folder_id, prefix: prefix)
  end

  def delete_file!(file_id)
    ensure_valid_token!
    uri = URI.parse("#{DRIVE_API}/files/#{URI.encode_uri_component(file_id)}")
    req = Net::HTTP::Delete.new(uri)
    req["Authorization"] = "Bearer #{@ds.access_token}"
    res = http_request(uri, req)
    handle_error!(res, "Failed to delete old Drive backup")
    true
  end

  private

  def fetch_backups_in_folder(folder_id, prefix:)
    q = "'#{escape_q(folder_id)}' in parents and name contains '#{escape_q(prefix)}' and trashed = false"
    uri = URI.parse("#{DRIVE_API}/files?q=#{URI.encode_www_form_component(q)}&orderBy=createdTime%20desc&fields=files(id,name,createdTime,size,webViewLink)&pageSize=50")
    req = Net::HTTP::Get.new(uri)
    req["Authorization"] = "Bearer #{@ds.access_token}"
    res = http_request(uri, req)
    handle_error!(res, "Failed to list Drive backups")
    files = JSON.parse(res.body).fetch("files", [])
    files
      .select { |f| f["name"].to_s.start_with?(prefix) }
      .sort_by { |f| [ f["createdTime"].to_s, f["name"].to_s ] }
      .reverse
  end

  def upload_multipart_file(name:, mime_type:, parent_id:, binary_bytes:, error_prefix:)
    boundary = "spendvibe_#{SecureRandom.hex(6)}"
    metadata = { name: name, mimeType: mime_type, parents: [ parent_id ] }

    body = (+"").b
    body << "--#{boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".b
    body << JSON.generate(metadata).b
    body << "\r\n--#{boundary}\r\nContent-Type: #{mime_type}\r\n\r\n".b
    body << binary_bytes.b
    body << "\r\n--#{boundary}--".b

    uri = URI.parse("#{UPLOAD_API}/files?uploadType=multipart&fields=id,name,mimeType,createdTime,modifiedTime,size,md5Checksum,webViewLink")
    req = Net::HTTP::Post.new(uri)
    req["Authorization"] = "Bearer #{@ds.access_token}"
    req["Content-Type"] = "multipart/related; boundary=#{boundary}"
    req.body = body

    res = http_request(uri, req)
    handle_error!(res, error_prefix)
    JSON.parse(res.body)
  end

  def apply_token_response!(data)
    @ds.access_token = data["access_token"]
    @ds.refresh_token = data["refresh_token"] if data["refresh_token"].present?
    @ds.token_expires_at = Time.current + data.fetch("expires_in", 3500).to_i.seconds
    @ds.scope = data["scope"] if data["scope"].present?
    @ds.save!
  end

  def apply_meta!(meta)
    @ds.update!(
      drive_file_id: meta["id"],
      drive_file_name: meta["name"].presence || @ds.drive_file_name,
      drive_mime_type: meta["mimeType"].presence || XLSX_MIME,
      drive_web_view_link: meta["webViewLink"].presence || "https://drive.google.com/file/d/#{meta['id']}/view",
      remote_modified_time: meta["modifiedTime"],
      remote_md5: meta["md5Checksum"],
      last_synced_at: Time.current
    )
  end

  def fetch_account_email!
    uri = URI.parse("#{DRIVE_API}/about?fields=user(emailAddress)")
    req = Net::HTTP::Get.new(uri)
    req["Authorization"] = "Bearer #{@ds.access_token}"
    res = http_request(uri, req)
    return unless res.is_a?(Net::HTTPSuccess)
    email = JSON.parse(res.body).dig("user", "emailAddress")
    @ds.update!(account_email: email) if email.present?
  rescue StandardError
    nil
  end

  def escape_q(val)
    val.to_s.gsub("\\", "\\\\\\\\").gsub("'", "\\\\'")
  end

  def get_metadata(file_id)
    uri = URI.parse("#{DRIVE_API}/files/#{URI.encode_uri_component(file_id)}?fields=id,name,mimeType,modifiedTime,md5Checksum,webViewLink,trashed")
    req = Net::HTTP::Get.new(uri)
    req["Authorization"] = "Bearer #{@ds.access_token}"
    res = http_request(uri, req)
    handle_error!(res, "Could not access Drive file")
    JSON.parse(res.body)
  end

  def find_folder_by_name(name)
    q = "name = '#{escape_q(name)}' and mimeType = '#{FOLDER_MIME}' and trashed = false"
    uri = URI.parse("#{DRIVE_API}/files?q=#{URI.encode_www_form_component(q)}&fields=files(id,name)&pageSize=5")
    req = Net::HTTP::Get.new(uri)
    req["Authorization"] = "Bearer #{@ds.access_token}"
    res = http_request(uri, req)
    handle_error!(res, "Failed to search Drive folders")
    JSON.parse(res.body).dig("files", 0, "id")
  end

  def create_folder(name)
    uri = URI.parse("#{DRIVE_API}/files?fields=id,name")
    req = Net::HTTP::Post.new(uri)
    req["Authorization"] = "Bearer #{@ds.access_token}"
    req["Content-Type"] = "application/json"
    req.body = JSON.generate(name: name, mimeType: FOLDER_MIME)
    res = http_request(uri, req)
    handle_error!(res, "Failed to create Drive folder")
    JSON.parse(res.body)["id"]
  end

  def find_workbook_by_name(name)
    q = "name = '#{escape_q(name)}' and mimeType = '#{XLSX_MIME}' and trashed = false"
    uri = URI.parse("#{DRIVE_API}/files?q=#{URI.encode_www_form_component(q)}&orderBy=modifiedTime%20desc&fields=files(id,name,mimeType,modifiedTime,md5Checksum,webViewLink)&pageSize=5")
    req = Net::HTTP::Get.new(uri)
    req["Authorization"] = "Bearer #{@ds.access_token}"
    res = http_request(uri, req)
    handle_error!(res, "Failed to search Drive files")
    JSON.parse(res.body).dig("files", 0)
  end

  def create_workbook_file(binary_bytes)
    folder_id = find_folder_by_name(@ds.drive_folder_name) || create_folder(@ds.drive_folder_name)
    boundary = "spendvibe_#{SecureRandom.hex(6)}"
    metadata = { name: @ds.drive_file_name, mimeType: XLSX_MIME, parents: [ folder_id ] }

    body = (+"").b
    body << "--#{boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".b
    body << JSON.generate(metadata).b
    body << "\r\n--#{boundary}\r\nContent-Type: #{XLSX_MIME}\r\n\r\n".b
    body << binary_bytes.b
    body << "\r\n--#{boundary}--".b

    uri = URI.parse("#{UPLOAD_API}/files?uploadType=multipart&fields=id,name,mimeType,modifiedTime,md5Checksum,webViewLink")
    req = Net::HTTP::Post.new(uri)
    req["Authorization"] = "Bearer #{@ds.access_token}"
    req["Content-Type"] = "multipart/related; boundary=#{boundary}"
    req.body = body

    res = http_request(uri, req)
    handle_error!(res, "Failed to create .xlsx on Google Drive")
    meta = JSON.parse(res.body)
    apply_meta!(meta)
    meta
  end

  def download_bytes(meta)
    url = if meta["mimeType"] == GSHEET_MIME
      "#{DRIVE_API}/files/#{URI.encode_uri_component(meta['id'])}/export?mimeType=#{URI.encode_www_form_component(XLSX_MIME)}"
    else
      "#{DRIVE_API}/files/#{URI.encode_uri_component(meta['id'])}?alt=media"
    end

    uri = URI.parse(url)
    req = Net::HTTP::Get.new(uri)
    req["Authorization"] = "Bearer #{@ds.access_token}"
    res = http_request(uri, req)
    handle_error!(res, "Failed to download .xlsx from Google Drive")
    res.body.b
  end

  def post_form(url, params)
    uri = URI.parse(url)
    req = Net::HTTP::Post.new(uri)
    req.set_form_data(params)
    res = http_request(uri, req)
    handle_error!(res, "Google OAuth token request failed")
    JSON.parse(res.body)
  end

  def http_request(uri, req)
    Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 15, read_timeout: 30) do |http|
      http.request(req)
    end
  end

  def handle_error!(res, prefix)
    return if res.is_a?(Net::HTTPSuccess)
    detail = begin
      parsed = JSON.parse(res.body)
      parsed["error_description"] || parsed.dig("error", "message") || parsed["error"]
    rescue StandardError
      res.body.to_s[0, 200]
    end
    raise AuthError, "#{prefix}: #{detail}" if res.code == "401"
    raise Error, "#{prefix}: #{detail} (HTTP #{res.code})"
  end
end
