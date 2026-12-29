# frozen_string_literal: true

class CategoriesController < ApplicationController
  def index
    @income_types = IncomeType.order(active: :desc, name: :asc)
    @expense_types = ExpenseType.order(active: :desc, name: :asc)
    @payment_modes = PaymentMode.order(active: :desc, name: :asc)

    cur_month = Date.current.strftime("%Y-%m")
    @month_spend = Transaction.expense
      .where("TO_CHAR(tx_date, 'YYYY-MM') = ?", cur_month)
      .group(:expense_type_id)
      .sum(:amount)
    @income_counts = Transaction.income.group(:income_type_id).count
    @expense_counts = Transaction.expense.group(:expense_type_id).count
    @mode_counts = Transaction.group(:payment_mode_id).count
  end
end
