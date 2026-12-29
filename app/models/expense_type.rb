# frozen_string_literal: true

class ExpenseType < ApplicationRecord
  has_many :transactions, dependent: :restrict_with_error

  scope :active, -> { where(active: true).order(:name) }

  validates :name, presence: true, uniqueness: { case_sensitive: false }
  validates :color_hex, presence: true, format: { with: /\A#[0-9a-fA-F]{6}\z/ }
  validates :monthly_budget, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  def self.find_or_create_by_name!(label)
    clean = label.to_s.strip
    clean = "Other Expense" if clean.blank?
    where("LOWER(name) = ?", clean.downcase).first || create!(name: clean, color_hex: "#e11d48")
  end
end
