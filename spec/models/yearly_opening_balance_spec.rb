# frozen_string_literal: true

require "rails_helper"

RSpec.describe YearlyOpeningBalance, type: :model do
  let!(:bank) { Bank.create!(name: "SBI", color_hex: "#2563eb") }
  let!(:acct) { BankAccount.create!(bank: bank, name: "SBI", sheet_name: "SBI", opening_balance: 10_000) }

  describe "validations" do
    it "requires an integer year between 2000 and 2100 unique per bank account" do
      acct.yearly_opening_balances.create!(year: 2026, opening_balance: 50_000)

      expect(acct.yearly_opening_balances.build(year: 1999, opening_balance: 0)).not_to be_valid
      expect(acct.yearly_opening_balances.build(year: 2101, opening_balance: 0)).not_to be_valid
      expect(acct.yearly_opening_balances.build(year: 2026.5, opening_balance: 0)).not_to be_valid
      expect(acct.yearly_opening_balances.build(year: 2026, opening_balance: 100)).not_to be_valid
      expect(acct.yearly_opening_balances.build(year: 2025, opening_balance: "abc")).not_to be_valid
    end
  end

  describe "scopes" do
    it "orders chronologically and recent_first" do
      y2024 = acct.yearly_opening_balances.create!(year: 2024, opening_balance: 5_000)
      y2026 = acct.yearly_opening_balances.create!(year: 2026, opening_balance: 20_000)
      y2025 = acct.yearly_opening_balances.create!(year: 2025, opening_balance: 12_000)

      expect(acct.yearly_opening_balances.chronological.to_a).to eq([ y2024, y2025, y2026 ])
      expect(acct.yearly_opening_balances.recent_first.to_a).to eq([ y2026, y2025, y2024 ])
    end
  end
end
