# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Transactions", type: :request do
  let(:user) { User.create!(email: "tx@spendvibe.local", password: "password123", password_confirmation: "password123") }
  let!(:bank) { Bank.create!(name: "SBI", color_hex: "#2563eb") }
  let!(:acct) { BankAccount.create!(bank: bank, name: "SBI", sheet_name: "SBI") }
  let!(:salary) { IncomeType.create!(name: "Salary", color_hex: "#059669") }
  let!(:food) { ExpenseType.create!(name: "Food & Dining", color_hex: "#f97316") }
  let!(:upi) { PaymentMode.create!(name: "UPI") }

  before { sign_in user }

  describe "POST /transactions" do
    it "creates an income transaction and redirects to its month" do
      expect do
        post transactions_path, params: {
          tx_type: "income",
          bank_account_id: acct.id,
          tx_date: "2026-12-10",
          amount: "50000",
          description: "Salary Credit",
          income_type_id: salary.id,
          payment_mode_id: upi.id
        }
      end.to change(Transaction, :count).by(1)

      expect(response).to redirect_to(root_path(account_id: "all", month: "2026-12"))
      expect(flash[:notice]).to include("Saved income")
    end

    it "rejects invalid bank account or invalid transaction data" do
      expect do
        post transactions_path, params: { tx_type: "expense", bank_account_id: 999_999, amount: 100, description: "Bad" }
      end.not_to change(Transaction, :count)
      expect(flash[:alert]).to include("valid bank account")

      expect do
        post transactions_path, params: { tx_type: "expense", bank_account_id: acct.id, amount: -5, description: "" }
      end.not_to change(Transaction, :count)
      expect(flash[:alert]).to be_present
    end
  end

  describe "PATCH /transactions/:id" do
    let!(:tx) { Transaction.create!(bank_account: acct, tx_type: "expense", tx_date: Date.new(2026, 12, 5), amount: 300, description: "Cafe", expense_type: food) }

    it "updates valid transaction and alerts on invalid updates" do
      patch transaction_path(tx), params: { tx_type: "expense", amount: "450", description: "Updated Cafe", expense_type_id: food.id }
      expect(response).to redirect_to(root_path(account_id: "all"))
      expect(tx.reload.amount).to eq(450.to_d)
      expect(tx.description).to eq("Updated Cafe")

      patch transaction_path(tx), params: { tx_type: "expense", amount: "0", description: "" }
      expect(flash[:alert]).to be_present
      expect(tx.reload.amount).to eq(450.to_d)
    end
  end

  describe "DELETE /transactions/:id" do
    it "deletes the transaction and redirects" do
      tx = Transaction.create!(bank_account: acct, tx_type: "expense", tx_date: Date.new(2026, 12, 5), amount: 100, description: "Tea", expense_type: food)

      expect { delete transaction_path(tx) }.to change(Transaction, :count).by(-1)
      expect(response).to redirect_to(root_path(account_id: "all"))
      expect(flash[:notice]).to include("Deleted entry")
    end
  end
end
