# frozen_string_literal: true

require "rails_helper"

RSpec.describe PaymentMode, type: :model do
  describe "validations" do
    it "requires a unique name case-insensitively" do
      described_class.create!(name: "UPI")
      dup = described_class.new(name: "upi")
      expect(dup).not_to be_valid
      expect(dup.errors[:name]).to be_present
    end
  end

  describe "associations" do
    it "nullifies payment_mode_id on associated transactions when destroyed" do
      bank = Bank.create!(name: "SBI", color_hex: "#2563eb")
      acct = BankAccount.create!(bank: bank, name: "SBI", sheet_name: "SBI")
      mode = described_class.create!(name: "Cash")
      tx = Transaction.create!(bank_account: acct, tx_type: "expense", tx_date: Date.current, amount: 100, description: "Snacks", payment_mode: mode)

      mode.destroy!
      expect(tx.reload.payment_mode_id).to be_nil
    end
  end

  describe ".active" do
    it "returns only active modes ordered by name" do
      described_class.create!(name: "UPI", active: true)
      described_class.create!(name: "Cash", active: true)
      described_class.create!(name: "Old", active: false)

      expect(described_class.active.pluck(:name)).to eq([ "Cash", "UPI" ])
    end
  end

  describe ".find_or_create_by_name!" do
    it "returns nil for blank labels, reuses existing case-insensitively, and creates new modes" do
      expect(described_class.find_or_create_by_name!("  ")).to be_nil

      mode = described_class.find_or_create_by_name!("Credit Card")
      expect(described_class.find_or_create_by_name!("credit card")).to eq(mode)
    end
  end
end
