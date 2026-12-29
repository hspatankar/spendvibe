# frozen_string_literal: true

class BanksController < ApplicationController
  def create
    bank = Bank.new(bank_params)
    if bank.save
      redirect_to bank_accounts_path, notice: "Added bank '#{bank.name}'."
    else
      redirect_to bank_accounts_path, alert: bank.errors.full_messages.to_sentence
    end
  end

  def update
    bank = Bank.find(params[:id])
    if bank.update(bank_params)
      redirect_to bank_accounts_path, notice: "Updated bank '#{bank.name}'."
    else
      redirect_to bank_accounts_path, alert: bank.errors.full_messages.to_sentence
    end
  end

  def destroy
    bank = Bank.find(params[:id])
    if bank.destroy
      redirect_to bank_accounts_path, notice: "Removed bank '#{bank.name}'."
    else
      redirect_to bank_accounts_path, alert: bank.errors.full_messages.to_sentence
    end
  end

  private

  def bank_params
    params.require(:bank).permit(:name, :short_code, :full_name, :color_hex, :active)
  end
end
