# frozen_string_literal: true

require "rails_helper"

RSpec.describe BankAccount, type: :model do
  let!(:bank) { Bank.create!(name: "HDFC", short_code: "HDFC", full_name: "HDFC Bank", color_hex: "#7c3aed") }

  describe "validations and normalization" do
    it "strips name, keeps last 4 digits of account number, inherits bank color, and generates sheet_name" do
      acct = described_class.create!(
        bank: bank,
        name: "  HDFC Salary  ",
        account_type: "Savings",
        account_number_last4: "1234-5678",
        opening_balance: 5000,
        color_hex: ""
      )

      expect(acct.name).to eq("HDFC Salary")
      expect(acct.account_number_last4).to eq("5678")
      expect(acct.color_hex).to eq("#7c3aed")
      expect(acct.sheet_name).to eq("HDFC Salary")
    end

    it "auto-deduplicates generated sheet_name when another account uses the same base name" do
      other_bank = Bank.create!(name: "ICICI", color_hex: "#ea580c")
      described_class.create!(bank: bank, name: "Salary", sheet_name: "Salary", account_type: "Savings")
      acct2 = described_class.create!(bank: other_bank, name: "Salary", account_type: "Savings")

      expect(acct2.sheet_name).to eq("Salary 2")
    end

    it "truncates and sanitizes sheet_name to max 31 characters without Excel-forbidden chars" do
      expect(described_class.sanitize_sheet_name('My/Bank:Account[1]?*\\Name  Extra Long Title')).to eq("My Bank Account 1 Name Extra Lo")
      expect(described_class.sanitize_sheet_name("///")).to eq("Account")
    end

    it "validates account_type inclusion, opening_balance numericality, color_hex format, and uniqueness" do
      described_class.create!(bank: bank, name: "Primary", sheet_name: "Primary", account_type: "Savings")
      invalid = described_class.new(
        bank: bank,
        name: "primary",
        sheet_name: "PRIMARY",
        account_type: "InvalidType",
        opening_balance: "abc",
        color_hex: "not-hex"
      )

      expect(invalid).not_to be_valid
      expect(invalid.errors[:name]).to be_present
      expect(invalid.errors[:sheet_name]).to be_present
      expect(invalid.errors[:account_type]).to be_present
      expect(invalid.errors[:opening_balance]).to be_present
      expect(invalid.errors[:color_hex]).to be_present
    end
  end

  describe "associations" do
    it "restricts deletion when transactions exist and destroys yearly opening balances" do
      acct = described_class.create!(bank: bank, name: "Main", sheet_name: "Main", account_type: "Savings")
      acct.yearly_opening_balances.create!(year: 2026, opening_balance: 1000)
      acct.transactions.create!(tx_type: "expense", tx_date: Date.new(2026, 12, 1), amount: 100, description: "Coffee")

      expect(acct.destroy).to be false
      expect(acct.errors[:base]).to be_present

      acct.transactions.destroy_all
      expect { acct.destroy! }.to change(YearlyOpeningBalance, :count).by(-1)
    end
  end

  describe "scopes" do
    it "returns active accounts ordered by position then id and all accounts ordered with active first" do
      a1 = described_class.create!(bank: bank, name: "Second", sheet_name: "Second", position: 2, active: true)
      a2 = described_class.create!(bank: bank, name: "First", sheet_name: "First", position: 1, active: true)
      a3 = described_class.create!(bank: bank, name: "Archived", sheet_name: "Archived", position: 0, active: false)

      expect(described_class.active.to_a).to eq([ a2, a1 ])
      expect(described_class.ordered.to_a).to eq([ a2, a1, a3 ])
    end
  end

  describe ".find_matching" do
    let!(:acct) { described_class.create!(bank: bank, name: "HDFC Savings", sheet_name: "HDFC Main", account_type: "Savings") }

    it "matches by sheet_name, name, substring, and bank fallback" do
      expect(described_class.find_matching("hdfc main")).to eq(acct)
      expect(described_class.find_matching("HDFC Savings")).to eq(acct)
      expect(described_class.find_matching("dec_hdfc main_export.xlsx")).to eq(acct)
      expect(described_class.find_matching("HDFC Bank statement")).to eq(acct)
      expect(described_class.find_matching("")).to be_nil
      expect(described_class.find_matching("Unknown Bank")).to be_nil
    end
  end

  describe "balance calculations and formatting" do
    let!(:acct) do
      described_class.create!(
        bank: bank,
        name: "HDFC Wealth",
        sheet_name: "HDFC Wealth",
        account_type: "Savings",
        account_number_last4: "4321",
        opening_balance: 10_000,
        color_hex: "#7c3aed"
      )
    end

    before do
      acct.yearly_opening_balances.create!(year: 2026, opening_balance: 25_000)
      acct.transactions.create!(tx_type: "income", tx_date: Date.new(2025, 12, 10), amount: 5_000, description: "Old inc")
      acct.transactions.create!(tx_type: "income", tx_date: Date.new(2026, 3, 1), amount: 50_000, description: "Salary")
      acct.transactions.create!(tx_type: "expense", tx_date: Date.new(2026, 6, 15), amount: 12_500.50, description: "Rent")
    end

    it "formats display_label and excel_hex" do
      expect(acct.display_label).to eq("HDFC Wealth (••4321)")
      expect(acct.excel_hex).to eq("7C3AED")

      acct.account_number_last4 = nil
      expect(acct.display_label).to eq("HDFC Wealth")
    end

    it "returns yearly opening override when present (loaded and unloaded) and falls back to default" do
      expect(acct.opening_balance_for_year(2026)).to eq(25_000.to_d)
      expect(acct.opening_balance_for_year(2025)).to eq(10_000.to_d)

      reloaded = described_class.includes(:yearly_opening_balances).find(acct.id)
      expect(reloaded.opening_balance_for_year(2026)).to eq(25_000.to_d)
      expect(reloaded.opening_balance_for_year(2024)).to eq(10_000.to_d)
    end

    it "computes closing_balance_for_year, total_income, total_expense, and current_balance" do
      expect(acct.closing_balance_for_year(2026)).to eq(62_499.50.to_d)
      expect(acct.closing_balance_for_year(2025)).to eq(15_000.to_d)
      expect(acct.total_income).to eq(55_000.to_d)
      expect(acct.total_expense).to eq(12_500.50.to_d)
      expect(acct.current_balance).to eq(52_499.50.to_d)
    end
  end
end
