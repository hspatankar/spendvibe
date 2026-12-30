# frozen_string_literal: true

require "rails_helper"

RSpec.describe "BankAccounts", type: :request do
  let(:user) { User.create!(email: "accts@spendvibe.local", password: "password123", password_confirmation: "password123") }
  let!(:bank) { Bank.create!(name: "SBI", color_hex: "#2563eb") }

  before { sign_in user }

  it "renders index with account totals and yearly opening balance section" do
    acct = BankAccount.create!(bank: bank, name: "SBI Main", sheet_name: "SBI Main", opening_balance: 10_000)
    acct.yearly_opening_balances.create!(year: Date.current.year, opening_balance: 25_000, notes: "Jan start")

    get bank_accounts_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("SBI Main", "Yearly Opening Balances", "₹25,000.00")
  end

  it "creates, updates, and handles validation errors" do
    expect do
      post bank_accounts_path, params: {
        bank_account: { bank_id: bank.id, name: "SBI Salary", account_type: "Savings", opening_balance: "5000", color_hex: "#2563eb" }
      }
    end.to change(BankAccount, :count).by(1)
    expect(response).to redirect_to(bank_accounts_path)

    acct = BankAccount.find_by!(name: "SBI Salary")
    patch bank_account_path(acct), params: { bank_account: { opening_balance: "12000" } }
    expect(acct.reload.opening_balance).to eq(12_000.to_d)

    post bank_accounts_path, params: { bank_account: { bank_id: bank.id, name: "", account_type: "Bad" } }
    expect(flash[:alert]).to be_present

    patch bank_account_path(acct), params: { bank_account: { color_hex: "nope" } }
    expect(flash[:alert]).to be_present
  end

  it "deletes an empty account and toggles archive/restore for an account with transactions" do
    empty = BankAccount.create!(bank: bank, name: "Empty", sheet_name: "Empty")
    expect { delete bank_account_path(empty) }.to change(BankAccount, :count).by(-1)
    expect(flash[:notice]).to include("Deleted account")

    with_tx = BankAccount.create!(bank: bank, name: "ActiveAcct", sheet_name: "ActiveAcct")
    Transaction.create!(bank_account: with_tx, tx_type: "expense", tx_date: Date.current, amount: 50, description: "Tea")

    expect { delete bank_account_path(with_tx) }.not_to change(BankAccount, :count)
    expect(with_tx.reload.active?).to be false
    expect(flash[:notice]).to include("Archived")

    delete bank_account_path(with_tx)
    expect(with_tx.reload.active?).to be true
    expect(flash[:notice]).to include("Restored")
  end
end
