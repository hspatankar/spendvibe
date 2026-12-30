# frozen_string_literal: true

# Explicit sync service between local PostgreSQL database and Google Drive .xlsx workbook.
class DriveSyncService
  def initialize(drive_session)
    @ds = drive_session
  end

  def push!(force: false)
    drive = GoogleDriveService.new(@ds)
    bytes = XlsxBuilder.build_from_database
    total_tx = Transaction.count

    if @ds.effective_file_id.present?
      meta = drive.push_workbook!(bytes, force: force)
    else
      res = drive.connect_and_pull! { bytes }
      meta = res[:created] ? res[:meta] : drive.push_workbook!(bytes, force: force)
    end

    now = Time.current
    Transaction.unsynced.update_all(synced_at: now)
    @ds.update!(mode: "drive", last_synced_at: now)

    summary = "Pushed #{BankAccount.active.count} account sheet(s) & #{total_tx} transaction(s) to #{meta['name']}."
    SyncLog.create!(
      drive_session: @ds,
      direction: "push",
      status: "success",
      records_count: total_tx,
      summary: summary,
      drive_file_id: meta["id"]
    )
    { ok: true, summary: summary, count: total_tx }
  rescue GoogleDriveService::ConflictError => e
    SyncLog.create!(drive_session: @ds, direction: "push", status: "conflict", summary: e.message, drive_file_id: @ds.drive_file_id)
    raise
  rescue StandardError => e
    SyncLog.create!(drive_session: @ds, direction: "push", status: "failed", summary: e.message, drive_file_id: @ds.drive_file_id)
    raise
  end

  def pull!
    drive = GoogleDriveService.new(@ds)
    bytes = drive.pull_latest!
    parsed = XlsxParser.parse_binary(bytes)

    created_accounts = 0
    created_tx = 0
    updated_tx = 0
    now = Time.current

    ActiveRecord::Base.transaction do
      parsed[:sheets].each do |sheet|
        acct = BankAccount.find_matching(sheet[:sheet_name])
        unless acct
          bank = Bank.find_matching(sheet[:sheet_name]) || Bank.find_or_create_by!(name: sheet[:sheet_name]) do |b|
            b.short_code = sheet[:sheet_name][0, 4].upcase
            b.full_name = sheet[:sheet_name]
            b.color_hex = "#475569"
          end
          acct = BankAccount.create!(
            bank: bank,
            name: sheet[:sheet_name],
            sheet_name: BankAccount.sanitize_sheet_name(sheet[:sheet_name]),
            account_type: "Savings",
            opening_balance: sheet[:opening_balance],
            color_hex: bank.color_hex,
            position: BankAccount.maximum(:position).to_i + 1
          )
          created_accounts += 1
        else
          acct.update!(opening_balance: sheet[:opening_balance]) if sheet[:opening_balance] != 0 || acct.opening_balance.zero?
        end

        existing_pool = acct.transactions.to_a.map { |t| { record: t, used: false } }

        sheet[:rows].each do |row|
          income_type = row[:tx_type] == "income" ? IncomeType.find_or_create_by_name!(row[:category]) : nil
          expense_type = row[:tx_type] == "expense" ? ExpenseType.find_or_create_by_name!(row[:category]) : nil
          payment_mode = row[:mode].present? ? PaymentMode.find_or_create_by_name!(row[:mode]) : nil

          existing = row[:external_uid].present? ? Transaction.find_by(external_uid: row[:external_uid]) : nil
          if existing
            existing.update!(
              bank_account: acct,
              tx_date: row[:tx_date],
              tx_type: row[:tx_type],
              amount: row[:amount],
              description: row[:description],
              income_type: income_type,
              expense_type: expense_type,
              payment_mode: payment_mode,
              notes: row[:notes],
              synced_at: now
            )
            updated_tx += 1
            next
          end

          # Fallback 1-to-1 match for rows typed directly in Excel/Sheets without an ID
          match = existing_pool.find do |item|
            t = item[:record]
            !item[:used] &&
              t.tx_date == row[:tx_date] &&
              t.tx_type == row[:tx_type] &&
              (t.amount.to_f - row[:amount].to_f).abs < 0.01
          end
          if match
            match[:used] = true
            next
          end

          tx = Transaction.create!(
            external_uid: row[:external_uid].presence,
            bank_account: acct,
            tx_date: row[:tx_date],
            tx_type: row[:tx_type],
            amount: row[:amount],
            description: row[:description],
            income_type: income_type,
            expense_type: expense_type,
            payment_mode: payment_mode,
            notes: row[:notes],
            synced_at: now
          )
          tx.update_column(:synced_at, now)
          created_tx += 1
        end
      end
      Array(parsed[:yearly_opening_balances]).each do |yob_row|
        acct = BankAccount.find_matching(yob_row[:account_label])
        next unless acct

        rec = acct.yearly_opening_balances.find_or_initialize_by(year: yob_row[:year])
        rec.opening_balance = yob_row[:opening_balance]
        rec.notes = yob_row[:notes] if yob_row[:notes].present?
        rec.save!
      end
    end

    @ds.update!(mode: "drive", last_synced_at: now)
    summary = "Pulled from #{@ds.drive_file_name}: #{created_tx} new, #{updated_tx} updated, #{created_accounts} new account(s)."
    SyncLog.create!(
      drive_session: @ds,
      direction: "pull",
      status: "success",
      records_count: created_tx + updated_tx,
      summary: summary,
      drive_file_id: @ds.drive_file_id
    )
    { ok: true, summary: summary, created: created_tx, updated: updated_tx, created_accounts: created_accounts }
  rescue StandardError => e
    SyncLog.create!(drive_session: @ds, direction: "pull", status: "failed", summary: e.message, drive_file_id: @ds.drive_file_id)
    raise
  end
end
