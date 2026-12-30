# frozen_string_literal: true

require "rails_helper"

RSpec.describe ChartsHelper, type: :helper do
  describe "#monthly_trend_svg" do
    it "renders an empty state when no monthly stats are given" do
      html = helper.monthly_trend_svg([])
      expect(html).to include("empty-state")
      expect(html).to include("Add income or expenses")
    end

    it "renders an SVG chart capped at the last 6 months with tooltips and labels" do
      stats = (1..8).map do |m|
        { month: format("2026-%02d", m), income: m * 10_000.0, expense: m * 4_000.0, net: m * 6_000.0 }
      end

      html = helper.monthly_trend_svg(stats)
      expect(html).to include("<svg")
      expect(html).to include('aria-label="Monthly Income vs Expense chart"')
      expect(html).not_to include("Jan &#39;26")
      expect(html).not_to include("Feb &#39;26")
      expect(html).to include("Mar &#39;26")
      expect(html).to include("Aug &#39;26")
      expect(html).to include("August 2026")
    end
  end

  describe "#category_donut_svg" do
    it "renders an empty state when rows are blank or total is zero" do
      expect(helper.category_donut_svg({ total: 0, rows: [] }, "Expense")).to include("No expense entries in this period.")
      expect(helper.category_donut_svg({ total: 0, rows: [ { category: "Food", amount: 0, share: 0 } ] }, "Income")).to include("No income entries in this period.")
    end

    it "renders donut slices, center total, and escaped legend rows" do
      stats = {
        total: 1500.0,
        rows: [
          { category: "Food & <Dining>", amount: 1000.0, share: 2.0 / 3.0, color: "#f97316" },
          { category: "Travel", amount: 500.0, share: 1.0 / 3.0, color: nil }
        ]
      }

      html = helper.category_donut_svg(stats, "Expense")
      expect(html).to include("donut-wrap")
      expect(html).to include("Total Expense")
      expect(html).to include("Food &amp; &lt;Dining&gt;")
      expect(html).not_to include("<Dining>")
      expect(html).to include("67%")
      expect(html).to include("33%")
      expect(html).to include("#f97316")
    end
  end
end
