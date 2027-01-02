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

  describe "self transfers" do
    let!(:hdfc) { BankAccount.create!(bank: Bank.create!(name: "HDFC", color_hex: "#7c3aed"), name: "HDFC", sheet_name: "HDFC") }
    let!(:jsb) { BankAccount.create!(bank: Bank.create!(name: "Janata Sahakari", color_hex: "#0d9488"), name: "Janata Sahakari", sheet_name: "Janata Sahakari") }

    it "creates debit and reverse credit when tx_type is transfer" do
      expect do
        post transactions_path, params: {
          tx_type: "transfer",
          bank_account_id: hdfc.id,
          to_bank_account_id: acct.id,
          tx_date: "2027-01-02",
          amount: "20000",
          description: "Emergency fund",
          payment_mode_id: upi.id
        }
      end.to change(Transaction, :count).by(2)

      expect(response).to redirect_to(root_path(account_id: "all", month: "2027-01"))
      expect(flash[:notice]).to include("HDFC → SBI")

      debit = hdfc.transactions.expense.last
      credit = acct.transactions.income.last
      expect(debit.category_name).to eq("Transfer Out")
      expect(credit.category_name).to eq("Transfer In")
      expect(credit.amount).to eq(20_000.to_d)
      expect(debit.transfer_group_id).to eq(credit.transfer_group_id)
    end

    it "creates reverse credit when adding an expense with a receiving account selected" do
      expect do
        post transactions_path, params: {
          tx_type: "expense",
          bank_account_id: hdfc.id,
          to_bank_account_id: jsb.id,
          tx_date: "2027-01-02",
          amount: "5000",
          description: "FD top-up"
        }
      end.to change(Transaction, :count).by(2)

      expect(jsb.transactions.income.last.description).to eq("Transfer from HDFC — FD top-up")
    end

    it "rejects identical source and receiving accounts or invalid amount" do
      expect do
        post transactions_path, params: {
          tx_type: "transfer",
          bank_account_id: hdfc.id,
          to_bank_account_id: hdfc.id,
          tx_date: "2027-01-02",
          amount: "1000"
        }
      end.not_to change(Transaction, :count)
      expect(flash[:alert]).to include("must be different")

      expect do
        post transactions_path, params: {
          tx_type: "transfer",
          bank_account_id: hdfc.id,
          to_bank_account_id: acct.id,
          tx_date: "2027-01-02",
          amount: "0"
        }
      end.not_to change(Transaction, :count)
      expect(flash[:alert]).to be_present
    end

    it "updates and deletes both linked self-transfer entries atomically" do
      debit, credit = Transaction.create_self_transfer!(
        from_account: hdfc,
        to_account: acct,
        tx_date: Date.new(2027, 1, 2),
        amount: 8_000,
        payment_mode_id: upi.id
      )

      # Reject moving debit onto receiving account
      patch transaction_path(debit), params: { tx_type: "expense", bank_account_id: acct.id, amount: "8000", description: debit.description }
      expect(flash[:alert]).to include("must be different")

      # Valid edit syncs amount, date, and notes to reverse credit entry
      patch transaction_path(debit), params: {
        tx_type: "expense",
        bank_account_id: hdfc.id,
        tx_date: "2027-01-05",
        amount: "9500",
        description: debit.description,
        notes: "Revised"
      }
      expect(flash[:notice]).to include("self transfer and its reverse entry")
      expect(credit.reload.amount).to eq(9_500.to_d)
      expect(credit.tx_date).to eq(Date.new(2027, 1, 5))
      expect(credit.notes).to eq("Revised")

      # Deleting one leg deletes both
      expect { delete transaction_path(debit) }.to change(Transaction, :count).by(-2)
      expect(flash[:notice]).to include("Deleted self transfer and its reverse entry")
    end
  end
end
