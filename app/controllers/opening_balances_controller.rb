# frozen_string_literal: true

class OpeningBalancesController < ApplicationController
  before_action :require_active_workbook!

  def update
    data = workbook_store.load
    balances = data[:opening_balances].dup

    SpendVibeConstants::BANK_NAMES.each do |bank|
      raw = params.dig(:opening_balances, bank)
      next if raw.nil?
      balances[bank] = SpendVibeConstants.parse_flexible_number(raw)
    end

    workbook_store.save(transactions: data[:transactions], opening_balances: balances)
    msg = current_drive_session.mode == "drive" ? "Updated opening balances & synced to Google Drive." : "Updated opening balances."
    redirect_to root_path(bank: params[:return_bank].presence || "ALL", month: params[:return_month].presence), notice: msg
  rescue GoogleDriveService::Error => e
    handle_drive_error(e)
  end
end
