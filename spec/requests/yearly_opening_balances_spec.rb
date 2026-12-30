# frozen_string_literal: true

require "rails_helper"

RSpec.describe "YearlyOpeningBalances", type: :request do
  let(:user) { User.create!(email: "yob@spendvibe.local", password: "password123", password_confirmation: "password123") }
  let!(:bank) { Bank.create!(name: "SBI", color_hex: "#2563eb") }
  let!(:acct) { BankAccount.create!(bank: bank, name: "SBI", sheet_name: "SBI", opening_balance: 10_000) }
  let!(:salary) { IncomeType.create!(name: "Salary", color_hex: "#059669") }
  let!(:food) { ExpenseType.create!(name: "Food", color_hex: "#f97316") }

  before { sign_in user }

  describe "POST /bank_accounts/:bank_account_id/yearly_opening_balances" do
    it "creates and updates a yearly opening balance override" do
      expect do
        post bank_account_yearly_opening_balances_path(acct), params: {
          yearly_opening_balance: { year: 2026, opening_balance: "55000.50", notes: "Jan 1 statement" }
        }
      end.to change(YearlyOpeningBalance, :count).by(1)

      expect(response).to redirect_to(bank_accounts_path)
      expect(flash[:notice]).to include("Saved 2026 opening balance")

      expect do
        post bank_account_yearly_opening_balances_path(acct), params: {
          yearly_opening_balance: { year: 2026, opening_balance: "60000", notes: "Corrected" }
        }
      end.not_to change(YearlyOpeningBalance, :count)

      rec = acct.yearly_opening_balances.find_by!(year: 2026)
      expect(rec.opening_balance).to eq(60_000.to_d)
      expect(rec.notes).to eq("Corrected")
    end

    it "alerts on invalid year" do
      expect do
        post bank_account_yearly_opening_balances_path(acct), params: {
          yearly_opening_balance: { year: 1990, opening_balance: "100" }
        }
      end.not_to change(YearlyOpeningBalance, :count)
      expect(flash[:alert]).to be_present
    end
  end

  describe "DELETE /bank_accounts/:bank_account_id/yearly_opening_balances/:id" do
    it "removes the override" do
      rec = acct.yearly_opening_balances.create!(year: 2026, opening_balance: 50_000)

      expect do
        delete bank_account_yearly_opening_balance_path(acct, rec)
      end.to change(YearlyOpeningBalance, :count).by(-1)
      expect(response).to redirect_to(bank_accounts_path)
      expect(flash[:notice]).to include("Removed 2026 opening balance")
    end
  end

  describe "POST /bank_accounts/:bank_account_id/yearly_opening_balances/carry_forward" do
    it "carries forward previous year closing balance into target year opening balance" do
      acct.yearly_opening_balances.create!(year: 2025, opening_balance: 20_000)
      acct.transactions.create!(tx_type: "income", tx_date: Date.new(2025, 4, 1), amount: 40_000, description: "Salary", income_type: salary)
      acct.transactions.create!(tx_type: "expense", tx_date: Date.new(2025, 5, 1), amount: 5_000, description: "Food", expense_type: food)

      post carry_forward_bank_account_yearly_opening_balances_path(acct), params: { year: 2026 }
      expect(response).to redirect_to(bank_accounts_path)
      expect(flash[:notice]).to include("Carried forward 2025 closing")

      rec = acct.yearly_opening_balances.find_by!(year: 2026)
      expect(rec.opening_balance).to eq(55_000.to_d)
      expect(rec.notes).to eq("Carried forward from 2025 closing")
    end
  end
end
