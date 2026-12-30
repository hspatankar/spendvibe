# frozen_string_literal: true

class YearlyOpeningBalancesController < ApplicationController
  before_action :set_account

  def create
    yr = params.dig(:yearly_opening_balance, :year).to_i
    record = @account.yearly_opening_balances.find_or_initialize_by(year: yr)
    record.opening_balance = params.dig(:yearly_opening_balance, :opening_balance)
    record.notes = params.dig(:yearly_opening_balance, :notes).to_s.strip.presence

    if record.save
      redirect_to bank_accounts_path, notice: "Saved #{record.year} opening balance (#{format_inr(record.opening_balance)}) for #{@account.name}."
    else
      redirect_to bank_accounts_path, alert: record.errors.full_messages.to_sentence
    end
  end

  def destroy
    record = @account.yearly_opening_balances.find(params[:id])
    yr = record.year
    record.destroy!
    redirect_to bank_accounts_path, notice: "Removed #{yr} opening balance override for #{@account.name}."
  end

  def carry_forward
    target_year = params[:year].present? ? params[:year].to_i : Date.current.year
    prev_year = target_year - 1
    closing = @account.closing_balance_for_year(prev_year)

    record = @account.yearly_opening_balances.find_or_initialize_by(year: target_year)
    record.opening_balance = closing
    record.notes = "Carried forward from #{prev_year} closing"

    if record.save
      redirect_to bank_accounts_path, notice: "Carried forward #{prev_year} closing (#{format_inr(closing)}) into #{target_year} opening for #{@account.name}."
    else
      redirect_to bank_accounts_path, alert: record.errors.full_messages.to_sentence
    end
  end

  private

  def set_account
    @account = BankAccount.find(params[:bank_account_id])
  end
end
