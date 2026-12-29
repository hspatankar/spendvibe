# frozen_string_literal: true

require "json"
require "fileutils"

class ImportsController < ApplicationController
  def new
    @bank_accounts = BankAccount.active.includes(:bank).to_a
    @income_types = IncomeType.active.to_a
    @expense_types = ExpenseType.active.to_a
    @preview = read_pending_import
    @default_account_id = params[:account_id].presence || @bank_accounts.first&.id
  end

  def preview
    file = params[:file]
    return redirect_to new_import_path, alert: "Choose an .xlsx or .csv bank statement file." if file.blank?

    result = StatementImporter.parse_upload(
      file,
      default_account_id: params[:default_account_id],
      existing_transactions: Transaction.all.to_a
    )
    write_pending_import(result.transform_keys(&:to_s))
    redirect_to new_import_path
  rescue StatementImporter::ParseError => e
    redirect_to new_import_path, alert: e.message
  rescue StandardError => e
    redirect_to new_import_path, alert: "Could not read statement file: #{e.message}"
  end

  def confirm
    pending = read_pending_import
    return redirect_to new_import_path, alert: "No pending import found. Upload a file first." unless pending

    rows_params = params[:rows] || {}
    created = 0
    added_months = Set.new

    ActiveRecord::Base.transaction do
      Array(pending["rows"]).each do |row|
        edit = rows_params[row["temp_id"]] || {}
        next unless edit["selected"] == "1"

        acct = BankAccount.find_by(id: edit["bank_account_id"].presence || row["bank_account_id"])
        next unless acct

        tx_type = row["tx_type"] == "income" ? "income" : "expense"
        cat_label = edit["category"].to_s.strip.presence || row["category"]
        income_type = tx_type == "income" ? IncomeType.find_or_create_by_name!(cat_label) : nil
        expense_type = tx_type == "expense" ? ExpenseType.find_or_create_by_name!(cat_label) : nil
        mode = row["mode"].present? ? PaymentMode.find_or_create_by_name!(row["mode"]) : nil

        uid = row["source_id"].presence
        uid = "tx_#{SecureRandom.hex(6)}" if uid.blank? || Transaction.exists?(external_uid: uid)

        Transaction.create!(
          external_uid: uid,
          bank_account: acct,
          tx_date: Date.parse(row["tx_date"]),
          tx_type: tx_type,
          amount: row["amount"],
          description: row["description"],
          reference_no: row["reference_no"].presence,
          notes: row["notes"].presence,
          income_type: income_type,
          expense_type: expense_type,
          payment_mode: mode,
          synced_at: nil
        )
        added_months.add(row["tx_date"].to_s[0, 7])
        created += 1
      end
    end

    if created.zero?
      return redirect_to new_import_path, alert: "Select at least one row to import."
    end

    clear_pending_import!
    SyncLog.create!(
      drive_session: current_drive_session,
      direction: "import",
      status: "success",
      records_count: created,
      summary: "Imported #{created} entr#{created == 1 ? 'y' : 'ies'} from #{pending['file_name']} into PostgreSQL."
    )

    target_month = added_months.size == 1 ? added_months.first : "all"
    redirect_to root_path(account_id: "all", month: target_month),
      notice: "Imported #{created} entr#{created == 1 ? 'y' : 'ies'} into PostgreSQL. Click 'Sync to Drive' to update your .xlsx."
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
