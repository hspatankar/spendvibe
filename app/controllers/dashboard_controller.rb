# frozen_string_literal: true

class DashboardController < ApplicationController
  def index
    @ds = current_drive_session
    return render(:welcome) if @ds.mode == "welcome"

    data = workbook_store.load
    @opening_balances = data[:opening_balances]
    @all_transactions = data[:transactions]
    @warnings = data[:warnings] || []
    @conflict = params[:conflict] == "1"

    @active_bank = if params[:bank].present? && SpendVibeConstants::BANK_NAMES.include?(params[:bank])
      params[:bank]
    else
      "ALL"
    end

    @selected_month = resolve_month(params[:month], @all_transactions)
    @donut_type = params[:donut] == "Income" ? "Income" : "Expense"
    @search = params[:q].to_s.strip
    @type_filter = %w[Income Expense].include?(params[:type]) ? params[:type] : "all"
    @category_filter = params[:category].presence || "all"

    @bank_totals = SpendVibeConstants.compute_bank_totals(@all_transactions, @opening_balances)
    @running_balances = WorkbookStore.compute_running_balances(@all_transactions, @opening_balances)

    @scoped_transactions = @all_transactions.select do |tx|
      @active_bank == "ALL" || tx[:bank] == @active_bank
    end

    @period_transactions = @scoped_transactions.select do |tx|
      @selected_month == "all" || tx[:date].to_s.start_with?(@selected_month)
    end

    @period_income = SpendVibeConstants.round_money(@period_transactions.sum { |t| t[:type] == "Income" ? t[:amount].to_f : 0.0 })
    @period_expense = SpendVibeConstants.round_money(@period_transactions.sum { |t| t[:type] == "Expense" ? t[:amount].to_f : 0.0 })
    @period_net = SpendVibeConstants.round_money(@period_income - @period_expense)
    @savings_rate = @period_income > 0 ? ((@period_net / @period_income) * 100).round : nil

    if @active_bank == "ALL"
      @kpi_opening = SpendVibeConstants.round_money(SpendVibeConstants::BANK_NAMES.sum { |b| @bank_totals[b][:opening] })
      @kpi_closing = SpendVibeConstants.round_money(SpendVibeConstants::BANK_NAMES.sum { |b| @bank_totals[b][:closing] })
    else
      @kpi_opening = @bank_totals[@active_bank][:opening]
      @kpi_closing = @bank_totals[@active_bank][:closing]
    end

    @monthly_stats = SpendVibeConstants.build_monthly_stats(@scoped_transactions)
    @donut_stats = SpendVibeConstants.build_category_stats(@period_transactions, @donut_type)
    @available_categories = @scoped_transactions.map { |t| t[:category] }.compact.uniq.sort

    @filtered_transactions = @period_transactions.select do |tx|
      next false if @type_filter != "all" && tx[:type] != @type_filter
      next false if @category_filter != "all" && tx[:category] != @category_filter
      if @search.present?
        hay = "#{tx[:description]} #{tx[:category]} #{tx[:bank]} #{tx[:mode]} #{tx[:notes]}".downcase
        next false unless hay.include?(@search.downcase)
      end
      true
    end.sort_by { |t| [ t[:date].to_s, t[:created_at].to_s, t[:id].to_s ] }.reverse

    @prev_month = SpendVibeConstants.shift_month(@selected_month, -1)
    @next_month = SpendVibeConstants.shift_month(@selected_month, 1)
  rescue GoogleDriveService::Error => e
    handle_drive_error(e)
  end

  def refresh
    require_active_workbook!
    return if performed?

    if current_drive_session.mode == "drive"
      data = workbook_store.load
      redirect_to root_path(bank: params[:bank], month: params[:month]),
        notice: "Pulled #{data[:transactions].size} entries fresh from Google Drive."
    else
      redirect_to root_path(bank: params[:bank], month: params[:month])
    end
  rescue GoogleDriveService::Error => e
    handle_drive_error(e)
  end

  def download
    require_active_workbook!
    return if performed?

    bytes = workbook_store.export_binary
    fname = current_drive_session.mode == "drive" ? current_drive_session.drive_file_name : current_drive_session.local_file_name
    send_data bytes,
      filename: fname.presence || "SpendVibe.xlsx",
      type: GoogleDriveService::XLSX_MIME,
      disposition: "attachment"
  rescue GoogleDriveService::Error => e
    handle_drive_error(e)
  end

  private

  def resolve_month(param, transactions)
    return "all" if param == "all"
    return param if param.present? && param.match?(/\A\d{4}-\d{2}\z/)

    cur = SpendVibeConstants.current_month_key
    return cur if transactions.any? { |t| t[:date].to_s.start_with?(cur) }

    months = transactions.map { |t| t[:date].to_s[0, 7] }.select { |m| m.match?(/\A\d{4}-\d{2}\z/) }.uniq.sort
    months.last || cur
  end
end
