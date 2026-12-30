# frozen_string_literal: true

require "rails_helper"

RSpec.describe Bank, type: :model do
  describe "validations" do
    it "is valid with a unique name and valid hex color" do
      bank = described_class.new(name: "Axis", short_code: "AXIS", full_name: "Axis Bank", color_hex: "#97144d")
      expect(bank).to be_valid
    end

    it "requires a name and rejects case-insensitive duplicates" do
      described_class.create!(name: "ICICI", color_hex: "#ea580c")
      dup = described_class.new(name: "icici", color_hex: "#ea580c")
      expect(dup).not_to be_valid
      expect(dup.errors[:name]).to be_present
    end

    it "validates color_hex format" do
      bank = described_class.new(name: "BadColor", color_hex: "blue")
      expect(bank).not_to be_valid
      expect(bank.errors[:color_hex]).to be_present
    end
  end

  describe "associations" do
    it "restricts deletion when bank accounts exist" do
      bank = described_class.create!(name: "SBI", color_hex: "#2563eb")
      bank.bank_accounts.create!(name: "SBI Main", sheet_name: "SBI Main", account_type: "Savings", opening_balance: 0)

      expect(bank.destroy).to be false
      expect(bank.errors[:base]).to be_present
    end
  end

  describe ".active" do
    it "returns only active banks ordered by name" do
      described_class.create!(name: "Kotak", color_hex: "#ef4444", active: true)
      described_class.create!(name: "Axis", color_hex: "#97144d", active: true)
      described_class.create!(name: "Old Bank", color_hex: "#64748b", active: false)

      expect(described_class.active.pluck(:name)).to eq([ "Axis", "Kotak" ])
    end
  end

  describe ".find_matching" do
    let!(:sbi) { described_class.create!(name: "SBI", short_code: "SBI", full_name: "State Bank of India", color_hex: "#2563eb") }
    let!(:jsb) { described_class.create!(name: "Janata Sahakari", short_code: "JSB", full_name: "Janata Sahakari Bank", color_hex: "#0d9488") }

    it "matches exact name, short code, and full name case-insensitively" do
      expect(described_class.find_matching("sbi")).to eq(sbi)
      expect(described_class.find_matching("JSB")).to eq(jsb)
      expect(described_class.find_matching("state bank of india")).to eq(sbi)
    end

    it "matches by substring containing name or short code" do
      expect(described_class.find_matching("my_sbi_statement.csv")).to eq(sbi)
      expect(described_class.find_matching("jsb_dec_2026")).to eq(jsb)
    end

    it "returns nil for blank or unmatched labels" do
      expect(described_class.find_matching("   ")).to be_nil
      expect(described_class.find_matching("Unknown Credit Union")).to be_nil
    end
  end
end
