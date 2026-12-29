# frozen_string_literal: true

class PaymentModesController < ApplicationController
  def create
    rec = PaymentMode.new(payment_mode_params)
    if rec.save
      redirect_to categories_path, notice: "Added payment mode '#{rec.name}'."
    else
      redirect_to categories_path, alert: rec.errors.full_messages.to_sentence
    end
  end

  def update
    rec = PaymentMode.find(params[:id])
    if rec.update(payment_mode_params)
      redirect_to categories_path, notice: "Updated payment mode '#{rec.name}'."
    else
      redirect_to categories_path, alert: rec.errors.full_messages.to_sentence
    end
  end

  def destroy
    rec = PaymentMode.find(params[:id])
    if rec.transactions.exists?
      rec.update!(active: !rec.active?)
      redirect_to categories_path, notice: "#{rec.active? ? 'Restored' : 'Archived'} '#{rec.name}'."
    else
      rec.destroy!
      redirect_to categories_path, notice: "Deleted payment mode '#{rec.name}'."
    end
  end

  private

  def payment_mode_params
    params.require(:payment_mode).permit(:name, :active)
  end
end
