# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Categories, IncomeTypes, ExpenseTypes, and PaymentModes", type: :request do
  let(:user) { User.create!(email: "cats@spendvibe.local", password: "password123", password_confirmation: "password123") }
  let!(:bank) { Bank.create!(name: "SBI", color_hex: "#2563eb") }
  let!(:acct) { BankAccount.create!(bank: bank, name: "SBI", sheet_name: "SBI") }

  before { sign_in user }

  it "renders categories index with income types, expense types, and payment modes" do
    IncomeType.create!(name: "Salary", color_hex: "#059669")
    ExpenseType.create!(name: "Rent", color_hex: "#6366f1", monthly_budget: 25_000)
    PaymentMode.create!(name: "UPI")

    get categories_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Salary", "Rent", "UPI")
  end

  it "performs CRUD and archive/restore for IncomeTypes" do
    post income_types_path, params: { income_type: { name: "Consulting", color_hex: "#0ea5e9" } }
    expect(response).to redirect_to(categories_path)
    rec = IncomeType.find_by!(name: "Consulting")

    patch income_type_path(rec), params: { income_type: { description: "Side work" } }
    expect(rec.reload.description).to eq("Side work")

    post income_types_path, params: { income_type: { name: "", color_hex: "bad" } }
    expect(flash[:alert]).to be_present
    patch income_type_path(rec), params: { income_type: { color_hex: "bad" } }
    expect(flash[:alert]).to be_present

    delete income_type_path(rec)
    expect(IncomeType.exists?(rec.id)).to be false

    used = IncomeType.create!(name: "Dividend", color_hex: "#0284c7")
    Transaction.create!(bank_account: acct, tx_type: "income", tx_date: Date.current, amount: 100, description: "Div", income_type: used)
    delete income_type_path(used)
    expect(used.reload.active?).to be false
    delete income_type_path(used)
    expect(used.reload.active?).to be true
  end

  it "performs CRUD and archive/restore for ExpenseTypes" do
    post expense_types_path, params: { expense_type: { name: "Cloud", color_hex: "#9333ea", monthly_budget: "5000" } }
    expect(response).to redirect_to(categories_path)
    rec = ExpenseType.find_by!(name: "Cloud")

    patch expense_type_path(rec), params: { expense_type: { monthly_budget: "7500" } }
    expect(rec.reload.monthly_budget).to eq(7500.to_d)

    post expense_types_path, params: { expense_type: { name: "", color_hex: "bad", monthly_budget: -1 } }
    expect(flash[:alert]).to be_present
    patch expense_type_path(rec), params: { expense_type: { monthly_budget: -5 } }
    expect(flash[:alert]).to be_present

    delete expense_type_path(rec)
    expect(ExpenseType.exists?(rec.id)).to be false

    used = ExpenseType.create!(name: "Food", color_hex: "#f97316")
    Transaction.create!(bank_account: acct, tx_type: "expense", tx_date: Date.current, amount: 200, description: "Lunch", expense_type: used)
    delete expense_type_path(used)
    expect(used.reload.active?).to be false
    delete expense_type_path(used)
    expect(used.reload.active?).to be true
  end

  it "performs CRUD and archive/restore for PaymentModes" do
    post payment_modes_path, params: { payment_mode: { name: "Corporate Card" } }
    expect(response).to redirect_to(categories_path)
    rec = PaymentMode.find_by!(name: "Corporate Card")

    patch payment_mode_path(rec), params: { payment_mode: { name: "Corp Card" } }
    expect(rec.reload.name).to eq("Corp Card")

    post payment_modes_path, params: { payment_mode: { name: "" } }
    expect(flash[:alert]).to be_present
    patch payment_mode_path(rec), params: { payment_mode: { name: "" } }
    expect(flash[:alert]).to be_present

    delete payment_mode_path(rec)
    expect(PaymentMode.exists?(rec.id)).to be false

    used = PaymentMode.create!(name: "Cash")
    Transaction.create!(bank_account: acct, tx_type: "expense", tx_date: Date.current, amount: 50, description: "Tea", payment_mode: used)
    delete payment_mode_path(used)
    expect(used.reload.active?).to be false
    delete payment_mode_path(used)
    expect(used.reload.active?).to be true
  end
end
