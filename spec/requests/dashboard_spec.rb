# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Dashboard", type: :request do
  let(:user) { User.create!(email: "dash@spendvibe.local", password: "password123", password_confirmation: "password123") }
  let!(:bank) { Bank.create!(name: "SBI", color_hex: "#2563eb") }
  let!(:sbi) { BankAccount.create!(bank: bank, name: "SBI", sheet_name: "SBI", opening_balance: 10_000, color_hex: "#2563eb") }
  let!(:hdfc) { BankAccount.create!(bank: Bank.create!(name: "HDFC", color_hex: "#7c3aed"), name: "HDFC", sheet_name: "HDFC", opening_balance: 5_000, color_hex: "#7c3aed") }
  let!(:salary) { IncomeType.create!(name: "Salary", color_hex: "#059669") }
  let!(:food) { ExpenseType.create!(name: "Food & Dining", color_hex: "#f97316", monthly_budget: 2_000) }
  let!(:travel) { ExpenseType.create!(name: "Travel", color_hex: "#06b6d4") }

  before do
    sign_in user
    sbi.yearly_opening_balances.create!(year: 2026, opening_balance: 25_000)
    Transaction.create!(bank_account: sbi, tx_type: "income", tx_date: Date.new(2026, 12, 1), amount: 80_000, description: "Dec Salary", income_type: salary)
    Transaction.create!(bank_account: sbi, tx_type: "expense", tx_date: Date.new(2026, 12, 5), amount: 1_500, description: "Swiggy Dinner", expense_type: food)
    Transaction.create!(bank_account: hdfc, tx_type: "expense", tx_date: Date.new(2026, 12, 8), amount: 3_000, description: "Indigo Flight", expense_type: travel)
  end

  it "renders dashboard with seeded/created accounts, budgets, and zero financial data in cookie" do
    get root_path(month: "2026-12")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("SBI", "HDFC", "Dec Salary", "Swiggy Dinner", "Indigo Flight", "Food &amp; Dining")
    expect(response.headers["Set-Cookie"].to_s).not_to include("Swiggy Dinner")
  end

  it "filters by account, type, category, search query, donut type, and all months" do
    get root_path(account_id: sbi.id, month: "2026-12", type: "expense", category: "Food & Dining", q: "swiggy", donut: "income")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Swiggy Dinner")
    expect(response.body).not_to include("Indigo Flight")
    expect(response.body).not_to include("Dec Salary")

    get root_path(month: "all")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("All Time")
  end

  it "falls back to the latest transaction month when no month param is provided" do
    get root_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("December 2026")
  end

  it "renders self-transfer button and linked counterpart badge on transfer rows" do
    Transaction.create_self_transfer!(
      from_account: hdfc,
      to_account: sbi,
      tx_date: Date.new(2026, 12, 12),
      amount: 10_000
    )

    get root_path(month: "2026-12")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("⇄ Transfer")
    expect(response.body).to include("Transfer to SBI")
    expect(response.body).to include("Transfer from HDFC")
    expect(response.body).to include("Linked reverse entry in SBI")
    expect(response.body).to include("Linked reverse entry in HDFC")
  end
end
