# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Banks", type: :request do
  let(:user) { User.create!(email: "banks@spendvibe.local", password: "password123", password_confirmation: "password123") }

  before { sign_in user }

  it "creates, updates, and deletes a bank" do
    expect do
      post banks_path, params: { bank: { name: "Axis", short_code: "AXIS", full_name: "Axis Bank", color_hex: "#97144d" } }
    end.to change(Bank, :count).by(1)
    expect(response).to redirect_to(bank_accounts_path)

    bank = Bank.find_by!(name: "Axis")
    patch bank_path(bank), params: { bank: { full_name: "Axis Bank Ltd" } }
    expect(response).to redirect_to(bank_accounts_path)
    expect(bank.reload.full_name).to eq("Axis Bank Ltd")

    expect { delete bank_path(bank) }.to change(Bank, :count).by(-1)
    expect(response).to redirect_to(bank_accounts_path)
  end

  it "surfaces validation errors and prevents deleting a bank with accounts" do
    post banks_path, params: { bank: { name: "", color_hex: "bad" } }
    expect(flash[:alert]).to be_present

    bank = Bank.create!(name: "ICICI", color_hex: "#ea580c")
    bank.bank_accounts.create!(name: "ICICI Main", sheet_name: "ICICI Main")

    patch bank_path(bank), params: { bank: { color_hex: "invalid" } }
    expect(flash[:alert]).to be_present

    expect { delete bank_path(bank) }.not_to change(Bank, :count)
    expect(flash[:alert]).to be_present
  end
end
