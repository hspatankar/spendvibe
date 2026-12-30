# frozen_string_literal: true

class BankAccountsController < ApplicationController
  def index
    @banks = Bank.order(:name).includes(:bank_accounts)
    @bank_accounts = BankAccount.ordered.includes(:bank, :yearly_opening_balances).to_a
    @current_year = Date.current.year
    @totals = {}
    @bank_accounts.each do |acct|
      inc = acct.total_income
      exp = acct.total_expense
      yr_open = acct.opening_balance_for_year(@current_year)
      @totals[acct.id] = {
        income: inc,
        expense: exp,
        year_opening: yr_open,
        balance: acct.opening_balance.to_d + inc - exp,
        year_closing: acct.closing_balance_for_year(@current_year),
        count: acct.transactions.count
      }
    end
  end

  def create
    acct = BankAccount.new(account_params)
    acct.position = BankAccount.maximum(:position).to_i + 1
    if acct.save
      redirect_to bank_accounts_path, notice: "Added account '#{acct.name}' (Excel sheet: #{acct.sheet_name})."
    else
      redirect_to bank_accounts_path, alert: acct.errors.full_messages.to_sentence
    end
  end

  def update
    acct = BankAccount.find(params[:id])
    if acct.update(account_params)
      redirect_to bank_accounts_path, notice: "Updated account '#{acct.name}'."
    else
      redirect_to bank_accounts_path, alert: acct.errors.full_messages.to_sentence
    end
  end

  def destroy
    acct = BankAccount.find(params[:id])
    if acct.transactions.exists?
      acct.update!(active: !acct.active?)
      redirect_to bank_accounts_path, notice: "#{acct.active? ? 'Restored' : 'Archived'} account '#{acct.name}' (has existing transactions)."
    else
      acct.destroy!
      redirect_to bank_accounts_path, notice: "Deleted account '#{acct.name}'."
    end
  end

  private

  def account_params
    params.require(:bank_account).permit(:bank_id, :name, :sheet_name, :account_type, :account_number_last4, :opening_balance, :color_hex, :notes, :active)
  end
end
