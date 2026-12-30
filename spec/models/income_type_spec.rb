# frozen_string_literal: true

require "rails_helper"

RSpec.describe IncomeType, type: :model do
  describe "validations" do
    it "validates name uniqueness case-insensitively and color_hex format" do
      described_class.create!(name: "Salary", color_hex: "#059669")

      dup = described_class.new(name: "salary", color_hex: "#12")
      expect(dup).not_to be_valid
      expect(dup.errors[:name]).to be_present
      expect(dup.errors[:color_hex]).to be_present
    end
  end

  describe "associations" do
    it "restricts deletion when transactions exist" do
      bank = Bank.create!(name: "SBI", color_hex: "#2563eb")
      acct = BankAccount.create!(bank: bank, name: "SBI", sheet_name: "SBI")
      it_rec = described_class.create!(name: "Bonus", color_hex: "#10b981")
      Transaction.create!(bank_account: acct, tx_type: "income", tx_date: Date.current, amount: 5000, description: "Bonus", income_type: it_rec)

      expect(it_rec.destroy).to be false
      expect(it_rec.errors[:base]).to be_present
    end
  end

  describe ".active" do
    it "returns only active income types ordered by name" do
      described_class.create!(name: "Salary", color_hex: "#059669", active: true)
      described_class.create!(name: "Dividend", color_hex: "#0284c7", active: true)
      described_class.create!(name: "Inactive", color_hex: "#64748b", active: false)

      expect(described_class.active.pluck(:name)).to eq([ "Dividend", "Salary" ])
    end
  end

  describe ".find_or_create_by_name!" do
    it "defaults blank labels to Other Income, reuses existing case-insensitively, and creates new records" do
      other = described_class.find_or_create_by_name!("")
      expect(other.name).to eq("Other Income")
      expect(other.color_hex).to eq("#059669")

      reused = described_class.find_or_create_by_name!("OTHER INCOME")
      expect(reused).to eq(other)

      custom = described_class.find_or_create_by_name!("  Freelance  ")
      expect(custom.name).to eq("Freelance")
      expect(custom).to be_persisted
    end
  end
end
