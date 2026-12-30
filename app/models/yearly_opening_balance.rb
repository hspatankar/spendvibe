# frozen_string_literal: true

class YearlyOpeningBalance < ApplicationRecord
  belongs_to :bank_account

  scope :chronological, -> { order(year: :asc) }
  scope :recent_first, -> { order(year: :desc) }

  validates :year, presence: true,
    numericality: { only_integer: true, greater_than_or_equal_to: 2000, less_than_or_equal_to: 2100 },
    uniqueness: { scope: :bank_account_id }
  validates :opening_balance, numericality: true
end
