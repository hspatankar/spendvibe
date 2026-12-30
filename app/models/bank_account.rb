# frozen_string_literal: true

class BankAccount < ApplicationRecord
  ACCOUNT_TYPES = [ "Savings", "Current", "Fixed Deposit", "Credit Card", "Cash", "Wallet", "Investment" ].freeze

  belongs_to :bank
  has_many :transactions, dependent: :restrict_with_error
  has_many :yearly_opening_balances, dependent: :destroy

  scope :active, -> { where(active: true).order(:position, :id) }
  scope :ordered, -> { order(active: :desc, position: :asc, id: :asc) }

  before_validation :normalize_sheet_name_and_color

  validates :name, presence: true, uniqueness: { scope: :bank_id, case_sensitive: false }
  validates :sheet_name, presence: true, uniqueness: { case_sensitive: false }, length: { maximum: 31 }
  validates :account_type, inclusion: { in: ACCOUNT_TYPES }
  validates :opening_balance, numericality: true
  validates :color_hex, presence: true, format: { with: /\A#[0-9a-fA-F]{6}\z/ }

  def self.sanitize_sheet_name(raw)
    cleaned = raw.to_s.gsub(/[\\\/?*\[\]:]/, " ").gsub(/\s+/, " ").strip
    cleaned = "Account" if cleaned.blank?
    cleaned[0, 31].strip
  end

  def self.find_matching(label)
    clean = label.to_s.strip.downcase
    return nil if clean.blank?

    includes(:bank).find { |a| a.sheet_name.downcase == clean || a.name.downcase == clean } ||
      includes(:bank).find { |a| clean.include?(a.sheet_name.downcase) || clean.include?(a.name.downcase) } ||
      begin
        bank = Bank.find_matching(label)
        bank&.bank_accounts&.active&.first
      end
  end

  def display_label
    account_number_last4.present? ? "#{name} (••#{account_number_last4})" : name
  end

  def opening_balance_for_year(year)
    yr = year.to_i
    record = if yearly_opening_balances.loaded?
      yearly_opening_balances.find { |y| y.year == yr }
    else
      yearly_opening_balances.find_by(year: yr)
    end
    record ? record.opening_balance.to_d : opening_balance.to_d
  end

  def closing_balance_for_year(year)
    yr = year.to_i
    start_date = Date.new(yr, 1, 1)
    end_date = Date.new(yr, 12, 31)
    yr_txs = transactions.where(tx_date: start_date..end_date)
    inc = yr_txs.income.sum(:amount).to_d
    exp = yr_txs.expense.sum(:amount).to_d
    opening_balance_for_year(yr) + inc - exp
  end

  def total_income
    transactions.income.sum(:amount).to_d
  end

  def total_expense
    transactions.expense.sum(:amount).to_d
  end

  def current_balance
    opening_balance.to_d + total_income - total_expense
  end

  def excel_hex
    color_hex.delete("#").upcase
  end

  private

  def normalize_sheet_name_and_color
    self.name = name.to_s.strip
    self.account_number_last4 = account_number_last4.to_s.gsub(/\D/, "").last(4).presence
    self.color_hex = bank&.color_hex || "#2563eb" if color_hex.blank?

    if sheet_name.blank? && name.present?
      base = self.class.sanitize_sheet_name(name)
      candidate = base
      idx = 2
      while self.class.where.not(id: id).where("LOWER(sheet_name) = ?", candidate.downcase).exists?
        suffix = " #{idx}"
        candidate = "#{base[0, 31 - suffix.length].strip}#{suffix}"
        idx += 1
      end
      self.sheet_name = candidate
    else
      self.sheet_name = self.class.sanitize_sheet_name(sheet_name)
    end
  end
end
