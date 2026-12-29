# frozen_string_literal: true

class TransactionsController < ApplicationController
  before_action :require_active_workbook!

  def create
    amount = SpendVibeConstants.round_money(params[:amount])
    if amount <= 0
      return redirect_to return_url, alert: "Enter an amount greater than 0."
    end

    tx_type = params[:type] == "Income" ? "Income" : "Expense"
    bank = SpendVibeConstants::BANK_NAMES.include?(params[:bank]) ? params[:bank] : "SBI"
    date = SpendVibeConstants.parse_flexible_date(params[:date])&.strftime("%Y-%m-%d") || Date.current.strftime("%Y-%m-%d")
    desc = params[:description].to_s.strip
    return redirect_to return_url, alert: "Enter a short description." if desc.blank?

    data = workbook_store.load
    txs = data[:transactions]
    record = {
      id: SpendVibeConstants.generate_id,
      bank: bank,
      date: date,
      type: tx_type,
      category: params[:category].presence || (tx_type == "Income" ? "Other Income" : "Other Expense"),
      mode: params[:mode].presence || "UPI",
      description: desc[0, 140],
      notes: params[:notes].to_s.strip[0, 300],
      amount: amount,
      created_at: Time.current.iso8601
    }

    txs << record
    workbook_store.save(
      transactions: txs,
      opening_balances: data[:opening_balances],
      force: params[:force] == "1"
    )

    target_month = params[:return_month] == "all" ? "all" : date[0, 7]
    msg = current_drive_session.mode == "drive" ? "Saved #{tx_type.downcase} & synced to Google Drive." : "Saved #{tx_type.downcase} to workbook."
    redirect_to root_path(bank: params[:return_bank].presence || "ALL", month: target_month), notice: msg
  rescue GoogleDriveService::Error => e
    handle_drive_error(e)
  end

  def update
    tx_id = params[:id].to_s
    amount = SpendVibeConstants.round_money(params[:amount])
    return redirect_to return_url, alert: "Enter an amount greater than 0." if amount <= 0

    data = workbook_store.load
    idx = data[:transactions].index { |t| t[:id] == tx_id }
    return redirect_to return_url, alert: "Transaction not found in workbook." unless idx

    tx_type = params[:type] == "Income" ? "Income" : "Expense"
    bank = SpendVibeConstants::BANK_NAMES.include?(params[:bank]) ? params[:bank] : data[:transactions][idx][:bank]
    date = SpendVibeConstants.parse_flexible_date(params[:date])&.strftime("%Y-%m-%d") || data[:transactions][idx][:date]
    desc = params[:description].to_s.strip
    return redirect_to return_url, alert: "Enter a short description." if desc.blank?

    data[:transactions][idx] = data[:transactions][idx].merge(
      bank: bank,
      date: date,
      type: tx_type,
      category: params[:category].presence || data[:transactions][idx][:category],
      mode: params[:mode].presence || data[:transactions][idx][:mode],
      description: desc[0, 140],
      notes: params[:notes].to_s.strip[0, 300],
      amount: amount
    )

    workbook_store.save(transactions: data[:transactions], opening_balances: data[:opening_balances])
    msg = current_drive_session.mode == "drive" ? "Updated entry & synced to Google Drive." : "Updated entry in workbook."
    redirect_to return_url, notice: msg
  rescue GoogleDriveService::Error => e
    handle_drive_error(e)
  end

  def destroy
    tx_id = params[:id].to_s
    data = workbook_store.load
    remaining = data[:transactions].reject { |t| t[:id] == tx_id }
    return redirect_to return_url, alert: "Transaction not found." if remaining.size == data[:transactions].size

    workbook_store.save(transactions: remaining, opening_balances: data[:opening_balances])
    msg = current_drive_session.mode == "drive" ? "Deleted entry & synced to Google Drive." : "Deleted entry from workbook."
    redirect_to return_url, notice: msg
  rescue GoogleDriveService::Error => e
    handle_drive_error(e)
  end

  private

  def return_url
    root_path(bank: params[:return_bank].presence || "ALL", month: params[:return_month].presence)
  end
end
