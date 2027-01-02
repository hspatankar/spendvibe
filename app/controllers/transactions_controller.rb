# frozen_string_literal: true

class TransactionsController < ApplicationController
  def create
    if transfer_request?
      return create_self_transfer
    end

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
    paired = tx.transfer_counterpart

    attrs = {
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
    }

    if paired && attrs[:bank_account_id].to_i == paired.bank_account_id
      return redirect_to return_url, alert: "Source and receiving accounts must be different."
    end

    Transaction.transaction do
      tx.update!(attrs)
      if paired
        paired.update!(
          tx_date: tx.tx_date,
          amount: tx.amount,
          payment_mode_id: tx.payment_mode_id,
          reference_no: tx.reference_no,
          notes: tx.notes
        )
      end
    end

    msg = paired ? "Updated self transfer and its reverse entry. Remember to sync to Drive when ready." : "Updated entry. Remember to sync to Drive when ready."
    redirect_to return_url, notice: msg
  rescue ActiveRecord::RecordInvalid => e
    redirect_to return_url, alert: e.record.errors.full_messages.to_sentence
  end

  def destroy
    tx = Transaction.find(params[:id])
    paired = tx.transfer_counterpart

    Transaction.transaction do
      paired&.destroy!
      tx.destroy!
    end

    msg = paired ? "Deleted self transfer and its reverse entry from PostgreSQL." : "Deleted entry from PostgreSQL."
    redirect_to return_url, notice: msg
  end

  private

  def transfer_request?
    return true if params[:tx_type] == "transfer"
    return false unless params[:tx_type] == "expense" && params[:to_bank_account_id].present?

    true
  end

  def create_self_transfer
    from_acct = BankAccount.find_by(id: params[:bank_account_id])
    to_acct = BankAccount.find_by(id: params[:to_bank_account_id])
    tx_date = SpendVibeConstants.parse_flexible_date(params[:tx_date]) || Date.current

    debit, _credit = Transaction.create_self_transfer!(
      from_account: from_acct,
      to_account: to_acct,
      tx_date: tx_date,
      amount: params[:amount],
      description: params[:description],
      payment_mode_id: params[:payment_mode_id],
      reference_no: params[:reference_no],
      notes: params[:notes]
    )

    target_month = params[:return_month] == "all" ? "all" : debit.tx_date.strftime("%Y-%m")
    redirect_to root_path(account_id: params[:return_account_id].presence || "all", month: target_month),
      notice: "Saved self transfer (#{format_inr(debit.amount)}): #{from_acct.name} → #{to_acct.name} (debit & reverse credit created). Click 'Sync to Drive' when ready."
  rescue ArgumentError => e
    redirect_to return_url, alert: e.message
  rescue ActiveRecord::RecordInvalid => e
    redirect_to return_url, alert: e.record.errors.full_messages.to_sentence
  end

  def return_url
    root_path(account_id: params[:return_account_id].presence || "all", month: params[:return_month].presence)
  end
end
