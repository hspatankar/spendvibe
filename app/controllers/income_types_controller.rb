# frozen_string_literal: true

class IncomeTypesController < ApplicationController
  def create
    rec = IncomeType.new(income_type_params)
    if rec.save
      redirect_to categories_path, notice: "Added income type '#{rec.name}'."
    else
      redirect_to categories_path, alert: rec.errors.full_messages.to_sentence
    end
  end

  def update
    rec = IncomeType.find(params[:id])
    if rec.update(income_type_params)
      redirect_to categories_path, notice: "Updated income type '#{rec.name}'."
    else
      redirect_to categories_path, alert: rec.errors.full_messages.to_sentence
    end
  end

  def destroy
    rec = IncomeType.find(params[:id])
    if rec.transactions.exists?
      rec.update!(active: !rec.active?)
      redirect_to categories_path, notice: "#{rec.active? ? 'Restored' : 'Archived'} '#{rec.name}'."
    else
      rec.destroy!
      redirect_to categories_path, notice: "Deleted income type '#{rec.name}'."
    end
  end

  private

  def income_type_params
    params.require(:income_type).permit(:name, :color_hex, :description, :active)
  end
end
