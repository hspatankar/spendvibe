# frozen_string_literal: true

class TransactionsController < ApplicationController
  def create
    tx_type = params[:tx_type] == "income" ? "income" : "expense"
    acct = BankAccount.find_by(id: params[:bank_account_id])
    return redirect_to return_url, alert: "Choose a valid bank account." unless acct

    tx = Transaction.new(
      bank_account: acct,
      tx_type: tx_type,
      tx_date: SpendVibeConstants.parse_flexible_date(params[:tx_date]) || Date.current,
      amount: params[:amount],
      description: params[:description].to_s.strip,
      reference_no: params[:reference_no].to_s.strip.presence,
      notes: params[:notes].to_s.strip.presence,
      payment_mode_id: params[:payment_mode_id].presence,
      income_type_id: tx_type == "income" ? params[:income_type_id].presence : nil,
      expense_type_id: tx_type == "expense" ? params[:expense_type_id].presence : nil
    )

    if tx.save
      target_month = params[:return_month] == "all" ? "all" : tx.tx_date.strftime("%Y-%m")
      redirect_to root_path(account_id: params[:return_account_id].presence || "all", month: target_month),
        notice: "Saved #{tx.type_label.downcase} in PostgreSQL. Click 'Sync to Drive' when ready to update your .xlsx."
    else
      redirect_to return_url, alert: tx.errors.full_messages.to_sentence
    end
  end

  def update
    tx = Transaction.find(params[:id])
    tx_type = params[:tx_type] == "income" ? "income" : "expense"

    if tx.update(
      bank_account_id: params[:bank_account_id].presence || tx.bank_account_id,
      tx_type: tx_type,
      tx_date: SpendVibeConstants.parse_flexible_date(params[:tx_date]) || tx.tx_date,
      amount: params[:amount],
      description: params[:description].to_s.strip,
      reference_no: params[:reference_no].to_s.strip.presence,
      notes: params[:notes].to_s.strip.presence,
      payment_mode_id: params[:payment_mode_id].presence,
      income_type_id: tx_type == "income" ? params[:income_type_id].presence : nil,
      expense_type_id: tx_type == "expense" ? params[:expense_type_id].presence : nil
    )
      redirect_to return_url, notice: "Updated entry. Remember to sync to Drive when ready."
    else
      redirect_to return_url, alert: tx.errors.full_messages.to_sentence
    end
  end

  def destroy
    tx = Transaction.find(params[:id])
    tx.destroy!
    redirect_to return_url, notice: "Deleted entry from PostgreSQL."
  end

  private

  def return_url
    root_path(account_id: params[:return_account_id].presence || "all", month: params[:return_month].presence)
  end
end
