# frozen_string_literal: true

class IncomeType < ApplicationRecord
  has_many :transactions, dependent: :restrict_with_error

  scope :active, -> { where(active: true).order(:name) }

  validates :name, presence: true, uniqueness: { case_sensitive: false }
  validates :color_hex, presence: true, format: { with: /\A#[0-9a-fA-F]{6}\z/ }

  def self.find_or_create_by_name!(label)
    clean = label.to_s.strip
    clean = "Other Income" if clean.blank?
    where("LOWER(name) = ?", clean.downcase).first || create!(name: clean, color_hex: "#059669")
  end
end
