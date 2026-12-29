# frozen_string_literal: true

class ExpenseTypesController < ApplicationController
  def create
    rec = ExpenseType.new(expense_type_params)
    if rec.save
      redirect_to categories_path, notice: "Added expense type '#{rec.name}'."
    else
      redirect_to categories_path, alert: rec.errors.full_messages.to_sentence
    end
  end

  def update
    rec = ExpenseType.find(params[:id])
    if rec.update(expense_type_params)
      redirect_to categories_path, notice: "Updated expense type '#{rec.name}'."
    else
      redirect_to categories_path, alert: rec.errors.full_messages.to_sentence
    end
  end

  def destroy
    rec = ExpenseType.find(params[:id])
    if rec.transactions.exists?
      rec.update!(active: !rec.active?)
      redirect_to categories_path, notice: "#{rec.active? ? 'Restored' : 'Archived'} '#{rec.name}'."
    else
      rec.destroy!
      redirect_to categories_path, notice: "Deleted expense type '#{rec.name}'."
    end
  end

  private

  def expense_type_params
    params.require(:expense_type).permit(:name, :color_hex, :monthly_budget, :description, :active)
  end
end
