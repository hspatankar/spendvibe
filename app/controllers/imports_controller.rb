# frozen_string_literal: true

require "json"
require "fileutils"

class ImportsController < ApplicationController
  before_action :require_active_workbook!

  def new
    @preview = read_pending_import
    @default_bank = params[:bank].presence_in(SpendVibeConstants::BANK_NAMES) || "SBI"
  end

  def preview
    file = params[:file]
    return redirect_to new_import_path, alert: "Choose an .xlsx or .csv bank statement file." if file.blank?

    data = workbook_store.load
    default_bank = params[:default_bank].presence_in(SpendVibeConstants::BANK_NAMES) || "SBI"
    result = StatementImporter.parse_upload(
      file,
      default_bank: default_bank,
      existing_transactions: data[:transactions]
    )

    write_pending_import(result.transform_keys(&:to_s))
    redirect_to new_import_path
  rescue StatementImporter::ParseError => e
    redirect_to new_import_path, alert: e.message
  rescue GoogleDriveService::Error => e
    handle_drive_error(e)
  rescue StandardError => e
    redirect_to new_import_path, alert: "Could not read statement file: #{e.message}"
  end

  def confirm
    pending = read_pending_import
    return redirect_to new_import_path, alert: "No pending import found. Upload a statement file first." unless pending

    rows_params = params[:rows] || {}
    chosen = []
    added_months = Set.new

    Array(pending["rows"]).each do |row|
      edit = rows_params[row["temp_id"]] || {}
      next unless edit["selected"] == "1"

      bank = edit["bank"].presence_in(SpendVibeConstants::BANK_NAMES) || row["bank"]
      cat = edit["category"].to_s.strip.presence || row["category"]
      chosen << {
        id: row["source_id"].presence || SpendVibeConstants.generate_id,
        bank: bank,
        date: row["date"],
        type: row["type"],
        category: cat,
        mode: row["mode"].presence || "UPI",
        description: row["description"],
        notes: row["notes"].to_s,
        amount: SpendVibeConstants.round_money(row["amount"]),
        created_at: "#{row['date']}T12:00:#{format('%02d', chosen.size % 60)}.000Z"
      }
      added_months.add(row["date"].to_s[0, 7])
    end

    if chosen.empty?
      return redirect_to new_import_path, alert: "Select at least one row to import."
    end

    data = workbook_store.load
    existing_ids = data[:transactions].map { |t| t[:id] }.to_set
    chosen.each do |rec|
      rec[:id] = SpendVibeConstants.generate_id while existing_ids.include?(rec[:id])
      existing_ids.add(rec[:id])
    end

    merged = SpendVibeConstants.sort_transactions(data[:transactions] + chosen)
    workbook_store.save(transactions: merged, opening_balances: data[:opening_balances])
    clear_pending_import!

    target_month = added_months.size == 1 ? added_months.first : "all"
    msg = if current_drive_session.mode == "drive"
      "Imported #{chosen.size} entr#{chosen.size == 1 ? 'y' : 'ies'} & synced to Google Drive."
    else
      "Imported #{chosen.size} entr#{chosen.size == 1 ? 'y' : 'ies'} into workbook."
    end
    redirect_to root_path(bank: "ALL", month: target_month), notice: msg
  rescue GoogleDriveService::Error => e
    handle_drive_error(e)
  end

  def cancel
    clear_pending_import!
    redirect_to root_path
  end

  private

  def pending_import_path
    dir = Rails.root.join("tmp", "imports")
    FileUtils.mkdir_p(dir)
    safe_key = current_drive_session.session_key.to_s.gsub(/[^a-zA-Z0-9_-]/, "")
    dir.join("#{safe_key}.json")
  end

  def write_pending_import(hash)
    File.write(pending_import_path, JSON.generate(hash))
  end

  def read_pending_import
    path = pending_import_path
    return nil unless File.exist?(path)
    JSON.parse(File.read(path))
  rescue JSON::ParserError
    nil
  end

  def clear_pending_import!
    path = pending_import_path
    File.delete(path) if File.exist?(path)
  end
end
