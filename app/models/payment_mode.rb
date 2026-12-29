# frozen_string_literal: true

class PaymentMode < ApplicationRecord
  has_many :transactions, dependent: :nullify

  scope :active, -> { where(active: true).order(:name) }

  validates :name, presence: true, uniqueness: { case_sensitive: false }

  def self.find_or_create_by_name!(label)
    clean = label.to_s.strip
    return nil if clean.blank?
    where("LOWER(name) = ?", clean.downcase).first || create!(name: clean)
  end
end
