# frozen_string_literal: true

require "securerandom"

class Transaction < ApplicationRecord
  belongs_to :bank_account
  belongs_to :income_type, optional: true
  belongs_to :expense_type, optional: true
  belongs_to :payment_mode, optional: true

  scope :income, -> { where(tx_type: "income") }
  scope :expense, -> { where(tx_type: "expense") }
  scope :unsynced, -> { where(synced_at: nil) }
  scope :self_transfers, -> { where.not(transfer_group_id: nil) }
  scope :chronological, -> { order(:tx_date, :created_at, :id) }
  scope :recent_first, -> { order(tx_date: :desc, created_at: :desc, id: :desc) }

  before_validation :assign_external_uid, on: :create
  before_validation :enforce_category_alignment
  before_save :mark_unsynced_if_changed

  validates :tx_type, inclusion: { in: %w[income expense] }
  validates :tx_date, presence: true
  validates :amount, numericality: { greater_than: 0 }
  validates :description, presence: true, length: { maximum: 180 }
  validates :external_uid, presence: true, uniqueness: true

  def income?
    tx_type == "income"
  end

  def expense?
    tx_type == "expense"
  end

  def type_label
    income? ? "Income" : "Expense"
  end

  def category_name
    if income?
      income_type&.name || "Other Income"
    else
      expense_type&.name || "Other Expense"
    end
  end

  def category_color
    if income?
      income_type&.color_hex || "#059669"
    else
      expense_type&.color_hex || "#e11d48"
    end
  end

  def mode_name
    payment_mode&.name || "—"
  end

  def synced?
    synced_at.present?
  end

  def self_transfer?
    transfer_group_id.present?
  end

  def transfer_counterpart
    return nil unless self_transfer?

    self.class.where(transfer_group_id: transfer_group_id).where.not(id: id).first
  end

  def self.create_self_transfer!(from_account:, to_account:, tx_date:, amount:, description: nil, payment_mode_id: nil, reference_no: nil, notes: nil)
    raise ArgumentError, "Choose valid source and receiving bank accounts." unless from_account && to_account
    raise ArgumentError, "Source and receiving accounts must be different." if from_account.id == to_account.id

    group_id = "tr_#{SecureRandom.hex(6)}"
    extra = description.to_s.strip
    debit_desc = (extra.present? ? "Transfer to #{to_account.name} — #{extra}" : "Transfer to #{to_account.name}")[0, 180]
    credit_desc = (extra.present? ? "Transfer from #{from_account.name} — #{extra}" : "Transfer from #{from_account.name}")[0, 180]
    transfer_out = ExpenseType.find_or_create_by_name!("Transfer Out")
    transfer_in = IncomeType.find_or_create_by_name!("Transfer In")
    clean_ref = reference_no.to_s.strip.presence
    clean_notes = notes.to_s.strip.presence
    mode_id = payment_mode_id.presence

    transaction do
      debit = create!(
        bank_account: from_account,
        tx_type: "expense",
        tx_date: tx_date,
        amount: amount,
        description: debit_desc,
        expense_type: transfer_out,
        payment_mode_id: mode_id,
        reference_no: clean_ref,
        notes: clean_notes,
        transfer_group_id: group_id
      )

      credit = create!(
        bank_account: to_account,
        tx_type: "income",
        tx_date: tx_date,
        amount: amount,
        description: credit_desc,
        income_type: transfer_in,
        payment_mode_id: mode_id,
        reference_no: clean_ref,
        notes: clean_notes,
        transfer_group_id: group_id
      )

      [ debit, credit ]
    end
  end

  def as_modal_json(counterpart: :lookup)
    paired = counterpart == :lookup ? transfer_counterpart : counterpart
    {
      id: id,
      bank_account_id: bank_account_id,
      tx_type: tx_type,
      tx_date: tx_date.strftime("%Y-%m-%d"),
      amount: amount.to_f.round(2),
      income_type_id: income_type_id,
      expense_type_id: expense_type_id,
      payment_mode_id: payment_mode_id,
      description: description,
      reference_no: reference_no.to_s,
      notes: notes.to_s,
      transfer_group_id: transfer_group_id,
      transfer_counterpart_account_id: paired&.bank_account_id,
      transfer_counterpart_account_name: paired&.bank_account&.name
    }
  end

  private

  def assign_external_uid
    self.external_uid = "tx_#{SecureRandom.hex(6)}" if external_uid.blank?
  end

  def enforce_category_alignment
    if income?
      self.expense_type_id = nil
      self.income_type ||= IncomeType.find_or_create_by_name!("Other Income")
    else
      self.income_type_id = nil
      self.expense_type ||= ExpenseType.find_or_create_by_name!("Other Expense")
    end
  end

  def mark_unsynced_if_changed
    return if will_save_change_to_synced_at? && changed_attribute_names_to_save == [ "synced_at" ]
    self.synced_at = nil if new_record? || changed?
  end
end
