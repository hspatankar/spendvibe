# frozen_string_literal: true

require "rails_helper"

RSpec.describe ExpenseType, type: :model do
  describe "validations" do
    it "validates name uniqueness case-insensitively, color_hex format, and non-negative monthly_budget" do
      described_class.create!(name: "Rent", color_hex: "#6366f1", monthly_budget: 25_000)

      dup = described_class.new(name: "rent", color_hex: "bad", monthly_budget: -10)
      expect(dup).not_to be_valid
      expect(dup.errors[:name]).to be_present
      expect(dup.errors[:color_hex]).to be_present
      expect(dup.errors[:monthly_budget]).to be_present
    end

    it "allows nil monthly_budget" do
      expect(described_class.new(name: "Misc", color_hex: "#e11d48", monthly_budget: nil)).to be_valid
    end
  end

  describe "associations" do
    it "restricts deletion when transactions exist" do
      bank = Bank.create!(name: "SBI", color_hex: "#2563eb")
      acct = BankAccount.create!(bank: bank, name: "SBI", sheet_name: "SBI")
      et = described_class.create!(name: "Food", color_hex: "#f97316")
      Transaction.create!(bank_account: acct, tx_type: "expense", tx_date: Date.current, amount: 250, description: "Lunch", expense_type: et)

      expect(et.destroy).to be false
      expect(et.errors[:base]).to be_present
    end
  end

  describe ".active" do
    it "returns only active expense types ordered by name" do
      described_class.create!(name: "Travel", color_hex: "#06b6d4", active: true)
      described_class.create!(name: "Bills", color_hex: "#0ea5e9", active: true)
      described_class.create!(name: "Old", color_hex: "#64748b", active: false)

      expect(described_class.active.pluck(:name)).to eq([ "Bills", "Travel" ])
    end
  end

  describe ".find_or_create_by_name!" do
    it "defaults blank labels to Other Expense, reuses existing case-insensitively, and creates new records" do
      other = described_class.find_or_create_by_name!("   ")
      expect(other.name).to eq("Other Expense")
      expect(other.color_hex).to eq("#e11d48")

      reused = described_class.find_or_create_by_name!("other expense")
      expect(reused).to eq(other)

      custom = described_class.find_or_create_by_name!("  Cloud Hosting ")
      expect(custom.name).to eq("Cloud Hosting")
      expect(custom).to be_persisted
    end
  end
end
