# frozen_string_literal: true

class Bank < ApplicationRecord
  has_many :bank_accounts, dependent: :restrict_with_error

  scope :active, -> { where(active: true).order(:name) }

  validates :name, presence: true, uniqueness: { case_sensitive: false }
  validates :color_hex, presence: true, format: { with: /\A#[0-9a-fA-F]{6}\z/ }

  def self.find_matching(label)
    clean = label.to_s.strip.downcase
    return nil if clean.blank?

    all.find { |b| b.name.downcase == clean || b.short_code.to_s.downcase == clean || b.full_name.to_s.downcase == clean } ||
      all.find { |b| clean.include?(b.name.downcase) || (b.short_code.present? && clean.include?(b.short_code.downcase)) }
  end
end
