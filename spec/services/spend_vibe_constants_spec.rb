# frozen_string_literal: true

require "rails_helper"

RSpec.describe SpendVibeConstants do
  describe "money formatting" do
    it "rounds money and formats INR with Indian grouping, sign, and compact modes" do
      expect(described_class.round_money(12.3456)).to eq(12.35)
      expect(described_class.indian_group_digits("999")).to eq("999")
      expect(described_class.indian_group_digits("12345678")).to eq("1,23,45,678")
      expect(described_class.format_inr(123456.7)).to eq("₹1,23,456.70")
      expect(described_class.format_inr(123456.7, sign: true)).to eq("+₹1,23,456.70")
      expect(described_class.format_inr(-5000, compact: true)).to eq("-₹5,000")
    end

    it "formats short INR across Cr, L, k, and small values" do
      expect(described_class.format_short_inr(25_000_000)).to eq("₹2.5Cr")
      expect(described_class.format_short_inr(250_000)).to eq("₹2.5L")
      expect(described_class.format_short_inr(-1500)).to eq("-₹1.5k")
      expect(described_class.format_short_inr(420)).to eq("₹420")
    end
  end

  describe "dates, months, and IDs" do
    it "generates IDs and resolves category colors with defaults" do
      expect(described_class.generate_id).to match(/\Atx_[0-9a-f]{8}\z/)
      expect(described_class.color_for_category("Salary", "Income")).to eq("#059669")
      expect(described_class.color_for_category("Unknown", "Income")).to eq("#10b981")
      expect(described_class.color_for_category("Unknown", "Expense")).to eq("#f43f5e")
    end

    it "formats and shifts month keys" do
      expect(described_class.month_label("all")).to eq("All Time")
      expect(described_class.month_label("2026-12")).to eq("December 2026")
      expect(described_class.month_label("bad")).to eq("bad")
      expect(described_class.short_month_label("2026-12")).to eq("Dec '26")
      expect(described_class.shift_month("2026-12", 1)).to eq("2027-01")
      expect(described_class.shift_month("2026-01", -1)).to eq("2025-12")
    end
  end

  describe "matching and extraction" do
    it "matches built-in bank names" do
      expect(described_class.match_bank_name("SBI")).to eq("SBI")
      expect(described_class.match_bank_name("State Bank Statement")).to eq("SBI")
      expect(described_class.match_bank_name("hdfc_dec")).to eq("HDFC")
      expect(described_class.match_bank_name("JSB Savings")).to eq("Janata Sahakari")
      expect(described_class.match_bank_name("Axis")).to be_nil
    end

    it "extracts Google Drive file IDs from URLs and raw IDs" do
      id = "1AbCdEfGhIjKlMnOpQrStUvWx"
      expect(described_class.extract_drive_file_id("https://drive.google.com/file/d/#{id}/view")).to eq(id)
      expect(described_class.extract_drive_file_id("https://drive.google.com/open?id=#{id}&usp=sharing")).to eq(id)
      expect(described_class.extract_drive_file_id(id)).to eq(id)
      expect(described_class.extract_drive_file_id("short")).to eq("")
      expect(described_class.extract_drive_file_id("")).to eq("")
    end
  end

  describe ".parse_flexible_date" do
    it "parses Date, Time, Excel serials, ISO, Indian DMY, 2-digit year, and natural dates" do
      expect(described_class.parse_flexible_date(Date.new(2026, 12, 30))).to eq(Date.new(2026, 12, 30))
      expect(described_class.parse_flexible_date(Time.utc(2026, 12, 30, 5, 0))).to eq(Date.new(2026, 12, 30))
      expect(described_class.parse_flexible_date(46_023)).to eq(Date.new(1899, 12, 30) + 46_023)
      expect(described_class.parse_flexible_date("2026-12-30")).to eq(Date.new(2026, 12, 30))
      expect(described_class.parse_flexible_date("30/12/2026")).to eq(Date.new(2026, 12, 30))
      expect(described_class.parse_flexible_date("05-01-26")).to eq(Date.new(2026, 1, 5))
      expect(described_class.parse_flexible_date("30 Dec 2026")).to eq(Date.new(2026, 12, 30))
      expect(described_class.parse_flexible_date("")).to be_nil
      expect(described_class.parse_flexible_date("not-a-date")).to be_nil
    end
  end

  describe ".parse_flexible_number" do
    it "parses numeric, currency strings, parenthesized negatives, and returns 0.0 on invalid input" do
      expect(described_class.parse_flexible_number(42.567)).to eq(42.57)
      expect(described_class.parse_flexible_number("₹1,25,000.50")).to eq(125_000.5)
      expect(described_class.parse_flexible_number("INR 4,500")).to eq(4_500.0)
      expect(described_class.parse_flexible_number("(250.25)")).to eq(-250.25)
      expect(described_class.parse_flexible_number("N/A")).to eq(0.0)
      expect(described_class.parse_flexible_number(nil)).to eq(0.0)
    end

    it "strips CR/DR suffixes separated by whitespace" do
      pending "Existing bug: SpendVibeConstants.parse_flexible_number strips \\s before matching \\b(CR|DR)\\b"
      expect(described_class.parse_flexible_number("₹1,25,000.50 CR")).to eq(125_000.5)
      expect(described_class.parse_flexible_number("INR 4,500 DR")).to eq(4_500.0)
    end
  end

  describe "stats helpers" do
    let(:txs) do
      [
        { id: "2", bank: "SBI", date: "2026-12-10", created_at: "2026-12-10", type: "Expense", category: "Food & Dining", amount: 500 },
        { id: "1", bank: "SBI", date: "2026-12-01", created_at: "2026-12-01", type: "Income", category: "Salary", amount: 100_000 },
        { id: "3", bank: "HDFC", date: "2026-11-15", created_at: "2026-11-15", type: "Expense", category: "", amount: 1500 }
      ]
    end

    it "sorts transactions, computes bank totals, monthly stats, and category stats" do
      expect(described_class.sort_transactions(txs).map { |t| t[:id] }).to eq([ "3", "1", "2" ])

      totals = described_class.compute_bank_totals(txs, "SBI" => 10_000)
      expect(totals["SBI"][:closing]).to eq(109_500.0)
      expect(totals["HDFC"][:expense]).to eq(1500.0)

      monthly = described_class.build_monthly_stats(txs)
      expect(monthly.map { |m| m[:month] }).to eq([ "2026-11", "2026-12" ])
      expect(monthly.last[:savings_rate]).to eq(0.995)

      cat_stats = described_class.build_category_stats(txs, "Expense")
      expect(cat_stats[:total]).to eq(2000.0)
      expect(cat_stats[:rows].map { |r| r[:category] }).to eq([ "Other Expense", "Food & Dining" ])
    end
  end
end
