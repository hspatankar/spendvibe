# frozen_string_literal: true

class DashboardController < ApplicationController
  def index
    @ds = current_drive_session
    @bank_accounts = BankAccount.active.includes(:bank, :yearly_opening_balances).to_a
    @income_types = IncomeType.active.to_a
    @expense_types = ExpenseType.active.to_a
    @payment_modes = PaymentMode.active.to_a

    @active_account_id = params[:account_id].presence
    @active_account = @active_account_id && @active_account_id != "all" ? @bank_accounts.find { |a| a.id.to_s == @active_account_id.to_s } : nil
    @active_account_id = @active_account ? @active_account.id.to_s : "all"

    @selected_month = resolve_month(params[:month])
    @selected_year = @selected_month == "all" ? Date.current.year : @selected_month[0, 4].to_i
    @donut_type = params[:donut] == "income" ? "income" : "expense"
    @search = params[:q].to_s.strip
    @type_filter = %w[income expense].include?(params[:type]) ? params[:type] : "all"
    @category_filter = params[:category].to_s.strip.presence || "all"

    # Compute account summaries & chronological running balances from PostgreSQL
    # Resets balance at the start of any year that has an explicit YearlyOpeningBalance override.
    all_txs = Transaction.includes(:bank_account, :income_type, :expense_type, :payment_mode).chronological.to_a
    @counterpart_map = {}
    all_txs.select(&:self_transfer?).group_by(&:transfer_group_id).each_value do |pair|
      next unless pair.size == 2
      @counterpart_map[pair[0].id] = pair[1]
      @counterpart_map[pair[1].id] = pair[0]
    end
    @transfer_out_type_id = @expense_types.find { |et| et.name.casecmp?("Transfer Out") }&.id
    @account_totals = {}
    @running_balances = {}

    txs_by_acct = all_txs.group_by(&:bank_account_id)
    @bank_accounts.each do |acct|
      acct_txs = txs_by_acct[acct.id] || []
      yob_map = acct.yearly_opening_balances.each_with_object({}) { |y, h| h[y.year] = y.opening_balance.to_d }
      year_open = yob_map.fetch(@selected_year, acct.opening_balance.to_d)

      # Running balance pass across transactions (resetting on explicit yearly overrides)
      bal = acct.opening_balance.to_d
      current_yr = nil
      acct_txs.each do |tx|
        yr = tx.tx_date.year
        if yr != current_yr
          bal = yob_map[yr] if yob_map.key?(yr)
          current_yr = yr
        end
        amt = tx.amount.to_d
        bal += tx.income? ? amt : -amt
        @running_balances[tx.id] = bal
      end

      yr_txs = @selected_month == "all" ? acct_txs : acct_txs.select { |t| t.tx_date.year == @selected_year }
      inc = yr_txs.sum { |t| t.income? ? t.amount.to_d : 0.to_d }
      exp = yr_txs.sum { |t| t.expense? ? t.amount.to_d : 0.to_d }
      closing = year_open + inc - exp

      @account_totals[acct.id] = {
        opening: year_open,
        income: inc,
        expense: exp,
        net: inc - exp,
        closing: closing,
        count: yr_txs.size
      }
    end

    scoped_txs = @active_account ? (txs_by_acct[@active_account.id] || []) : all_txs
    @period_txs = if @selected_month == "all"
      scoped_txs
    else
      scoped_txs.select { |t| t.tx_date.strftime("%Y-%m") == @selected_month }
    end

    @period_income = @period_txs.sum { |t| t.income? ? t.amount.to_d : 0.to_d }
    @period_expense = @period_txs.sum { |t| t.expense? ? t.amount.to_d : 0.to_d }
    @period_net = @period_income - @period_expense
    @savings_rate = @period_income > 0 ? ((@period_net / @period_income) * 100).round : nil

    if @active_account
      @kpi_opening = @account_totals[@active_account.id][:opening]
      @kpi_closing = @account_totals[@active_account.id][:closing]
    else
      @kpi_opening = @bank_accounts.sum { |a| @account_totals[a.id][:opening] }
      @kpi_closing = @bank_accounts.sum { |a| @account_totals[a.id][:closing] }
    end

    @monthly_stats = build_monthly_stats(scoped_txs)
    @donut_stats = build_category_stats(@period_txs, @donut_type)
    @available_categories = scoped_txs.map(&:category_name).uniq.sort

    # Budget progress for expense types with monthly_budget configured
    @budget_rows = build_budget_rows(@period_txs)

    @filtered_txs = @period_txs.select do |tx|
      next false if @type_filter != "all" && tx.tx_type != @type_filter
      next false if @category_filter != "all" && tx.category_name != @category_filter
      if @search.present?
        hay = "#{tx.description} #{tx.category_name} #{tx.bank_account.name} #{tx.payment_mode&.name} #{tx.reference_no} #{tx.notes}".downcase
        next false unless hay.include?(@search.downcase)
      end
      true
    end.reverse

    @prev_month = SpendVibeConstants.shift_month(@selected_month, -1)
    @next_month = SpendVibeConstants.shift_month(@selected_month, 1)
  end

  private

  def resolve_month(param)
    return "all" if param == "all"
    return param if param.present? && param.match?(/\A\d{4}-\d{2}\z/)

    cur = SpendVibeConstants.current_month_key
    return cur if Transaction.where("TO_CHAR(tx_date, 'YYYY-MM') = ?", cur).exists?

    latest = Transaction.maximum(:tx_date)
    latest ? latest.strftime("%Y-%m") : cur
  end

  def build_monthly_stats(txs)
    grouped = Hash.new { |h, k| h[k] = { income: 0.0, expense: 0.0 } }
    txs.each do |tx|
      key = tx.tx_date.strftime("%Y-%m")
      tx.income? ? grouped[key][:income] += tx.amount.to_f : grouped[key][:expense] += tx.amount.to_f
    end
    grouped.keys.sort.map do |month|
      inc = grouped[month][:income].round(2)
      exp = grouped[month][:expense].round(2)
      { month: month, income: inc, expense: exp, net: (inc - exp).round(2) }
    end
  end

  def build_category_stats(txs, tx_type)
    totals = Hash.new { |h, k| h[k] = { amount: 0.0, count: 0, color: nil } }
    grand = 0.0
    txs.each do |tx|
      next unless tx.tx_type == tx_type
      cat = tx.category_name
      totals[cat][:amount] += tx.amount.to_f
      totals[cat][:count] += 1
      totals[cat][:color] ||= tx.category_color
      grand += tx.amount.to_f
    end
    rows = totals.map do |cat, info|
      amt = info[:amount].round(2)
      { category: cat, amount: amt, count: info[:count], color: info[:color], share: grand > 0 ? (amt / grand) : 0.0 }
    end.sort_by { |r| -r[:amount] }
    { total: grand.round(2), rows: rows }
  end

  def build_budget_rows(period_txs)
    return [] if @selected_month == "all"
    budgeted = @expense_types.select { |et| et.monthly_budget.present? && et.monthly_budget > 0 }
    return [] if budgeted.empty?

    spend_by_type = Hash.new(0.to_d)
    period_txs.each { |t| spend_by_type[t.expense_type_id] += t.amount.to_d if t.expense? }

    budgeted.map do |et|
      spent = spend_by_type[et.id]
      budget = et.monthly_budget.to_d
      pct = budget > 0 ? ((spent / budget) * 100).round : 0
      { type: et, spent: spent, budget: budget, pct: pct }
    end.sort_by { |r| -r[:pct] }
  end
end
