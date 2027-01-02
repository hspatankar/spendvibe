# frozen_string_literal: true

require "rails_helper"

RSpec.describe Transaction, type: :model do
  let!(:bank) { Bank.create!(name: "SBI", color_hex: "#2563eb") }
  let!(:acct) { BankAccount.create!(bank: bank, name: "SBI", sheet_name: "SBI") }
  let!(:salary) { IncomeType.create!(name: "Salary", color_hex: "#059669") }
  let!(:food) { ExpenseType.create!(name: "Food & Dining", color_hex: "#f97316") }
  let!(:upi) { PaymentMode.create!(name: "UPI") }

  describe "validations and callbacks" do
    it "assigns external_uid automatically and enforces uniqueness" do
      tx = described_class.create!(bank_account: acct, tx_type: "expense", tx_date: Date.new(2026, 12, 1), amount: 120, description: "Lunch")
      expect(tx.external_uid).to match(/\Atx_[0-9a-f]{12}\z/)

      dup = described_class.new(bank_account: acct, external_uid: tx.external_uid, tx_type: "expense", tx_date: Date.new(2026, 12, 1), amount: 50, description: "Dup")
      expect(dup).not_to be_valid
      expect(dup.errors[:external_uid]).to be_present
    end

    it "validates tx_type, tx_date, positive amount, and description presence/length" do
      tx = described_class.new(bank_account: acct, tx_type: "transfer", tx_date: nil, amount: 0, description: "x" * 181)
      expect(tx).not_to be_valid
      expect(tx.errors[:tx_type]).to be_present
      expect(tx.errors[:tx_date]).to be_present
      expect(tx.errors[:amount]).to be_present
      expect(tx.errors[:description]).to be_present
    end

    it "aligns category to tx_type and auto-assigns default category when missing" do
      inc = described_class.create!(bank_account: acct, tx_type: "income", tx_date: Date.current, amount: 1000, description: "Misc inc", expense_type: food)
      expect(inc.expense_type_id).to be_nil
      expect(inc.income_type.name).to eq("Other Income")

      exp = described_class.create!(bank_account: acct, tx_type: "expense", tx_date: Date.current, amount: 500, description: "Misc exp", income_type: salary)
      expect(exp.income_type_id).to be_nil
      expect(exp.expense_type.name).to eq("Other Expense")
    end

    it "resets synced_at on create and content edits, but preserves it when only synced_at changes" do
      tx = described_class.create!(bank_account: acct, tx_type: "income", tx_date: Date.current, amount: 5000, description: "Salary", income_type: salary, synced_at: Time.current)
      expect(tx.synced?).to be false

      stamp = Time.current.change(usec: 0)
      tx.update!(synced_at: stamp)
      expect(tx.reload.synced?).to be true

      tx.update!(description: "Updated Salary")
      expect(tx.reload.synced?).to be false
    end
  end

  describe "scopes and presentation helpers" do
    it "filters by type, sync state, and orders chronologically or recent_first" do
      old_tx = described_class.create!(bank_account: acct, tx_type: "income", tx_date: Date.new(2026, 11, 1), amount: 1000, description: "Old", income_type: salary, payment_mode: upi)
      new_tx = described_class.create!(bank_account: acct, tx_type: "expense", tx_date: Date.new(2026, 12, 1), amount: 200, description: "New", expense_type: food)
      old_tx.update_column(:synced_at, Time.current)

      expect(described_class.income.to_a).to eq([ old_tx ])
      expect(described_class.expense.to_a).to eq([ new_tx ])
      expect(described_class.unsynced.to_a).to eq([ new_tx ])
      expect(described_class.chronological.to_a).to eq([ old_tx, new_tx ])
      expect(described_class.recent_first.to_a).to eq([ new_tx, old_tx ])

      expect(old_tx.income?).to be true
      expect(old_tx.expense?).to be false
      expect(old_tx.type_label).to eq("Income")
      expect(old_tx.category_name).to eq("Salary")
      expect(old_tx.category_color).to eq("#059669")
      expect(old_tx.mode_name).to eq("UPI")

      expect(new_tx.type_label).to eq("Expense")
      expect(new_tx.category_name).to eq("Food & Dining")
      expect(new_tx.category_color).to eq("#f97316")
      expect(new_tx.mode_name).to eq("—")

      expect(old_tx.as_modal_json).to include(
        id: old_tx.id,
        bank_account_id: acct.id,
        tx_type: "income",
        tx_date: "2026-11-01",
        amount: 1000.0,
        income_type_id: salary.id,
        expense_type_id: nil,
        payment_mode_id: upi.id,
        description: "Old"
      )
    end
  end

  describe ".create_self_transfer!" do
    let!(:hdfc) { BankAccount.create!(bank: Bank.create!(name: "HDFC", color_hex: "#7c3aed"), name: "HDFC", sheet_name: "HDFC") }

    it "atomically creates debit Transfer Out and reverse credit Transfer In entries linked by transfer_group_id" do
      debit, credit = described_class.create_self_transfer!(
        from_account: hdfc,
        to_account: acct,
        tx_date: Date.new(2027, 1, 2),
        amount: 15_000,
        description: "Monthly savings",
        payment_mode_id: upi.id,
        reference_no: "UTR123",
        notes: "Auto"
      )

      expect(debit.expense?).to be true
      expect(debit.bank_account).to eq(hdfc)
      expect(debit.category_name).to eq("Transfer Out")
      expect(debit.description).to eq("Transfer to SBI — Monthly savings")
      expect(debit.amount).to eq(15_000.to_d)

      expect(credit.income?).to be true
      expect(credit.bank_account).to eq(acct)
      expect(credit.category_name).to eq("Transfer In")
      expect(credit.description).to eq("Transfer from HDFC — Monthly savings")
      expect(credit.amount).to eq(15_000.to_d)
      expect(credit.payment_mode).to eq(upi)
      expect(credit.reference_no).to eq("UTR123")
      expect(credit.notes).to eq("Auto")

      expect(debit.transfer_group_id).to be_present
      expect(debit.transfer_group_id).to eq(credit.transfer_group_id)
      expect(debit.self_transfer?).to be true
      expect(debit.transfer_counterpart).to eq(credit)
      expect(credit.transfer_counterpart).to eq(debit)
      expect(described_class.self_transfers).to contain_exactly(debit, credit)

      expect(debit.as_modal_json).to include(
        transfer_group_id: debit.transfer_group_id,
        transfer_counterpart_account_id: acct.id,
        transfer_counterpart_account_name: "SBI"
      )
      expect(debit.as_modal_json(counterpart: nil)[:transfer_counterpart_account_id]).to be_nil
    end

    it "uses default descriptions when description is blank" do
      debit, credit = described_class.create_self_transfer!(
        from_account: hdfc,
        to_account: acct,
        tx_date: Date.new(2027, 1, 2),
        amount: 2_500
      )

      expect(debit.description).to eq("Transfer to SBI")
      expect(credit.description).to eq("Transfer from HDFC")
    end

    it "validates distinct present accounts and rolls back on invalid amount" do
      expect do
        described_class.create_self_transfer!(from_account: hdfc, to_account: hdfc, tx_date: Date.current, amount: 100)
      end.to raise_error(ArgumentError, /must be different/)

      expect do
        described_class.create_self_transfer!(from_account: hdfc, to_account: nil, tx_date: Date.current, amount: 100)
      end.to raise_error(ArgumentError, /valid source and receiving/)

      expect do
        described_class.create_self_transfer!(from_account: hdfc, to_account: acct, tx_date: Date.current, amount: 0)
      end.to raise_error(ActiveRecord::RecordInvalid)
      expect(described_class.self_transfers.count).to eq(0)
    end
  end
end
