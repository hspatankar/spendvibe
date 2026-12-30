# frozen_string_literal: true

require "caxlsx"

# Dynamically builds a styled multi-sheet .xlsx workbook directly from PostgreSQL:
# - Sheet 1: Summary (live cross-sheet formulas for EVERY active bank account!)
# - Sheets 2..N+1: One sheet per active BankAccount (SBI, HDFC, Janata Sahakari, + any custom account added)
# - Final Sheet: Categories (Income Types, Expense Types & monthly budgets)
class XlsxBuilder
  INR_FMT = '"₹"#,##0.00;-"₹"#,##0.00;"₹"0.00'
  PCT_FMT = "0.0%"
  DATE_FMT = "dd-mmm-yyyy"

  def self.build_from_database(bank_accounts: nil, transactions: nil)
    accts = bank_accounts || BankAccount.active.includes(:bank, :yearly_opening_balances).to_a
    txs = transactions || Transaction.includes(:bank_account, :income_type, :expense_type, :payment_mode).chronological.to_a
    new(bank_accounts: accts, transactions: txs).to_binary
  end

  def initialize(bank_accounts:, transactions:)
    @bank_accounts = bank_accounts
    @transactions = transactions
    @txs_by_account = transactions.group_by(&:bank_account_id)
    @updated_label = Time.current.in_time_zone("Asia/Kolkata").strftime("%d %b %Y, %I:%M %p IST")
  end

  def to_binary
    pkg = Axlsx::Package.new
    pkg.workbook.use_autowidth = false
    build_styles(pkg.workbook.styles)

    build_summary_sheet(pkg.workbook)
    build_opening_balances_sheet(pkg.workbook)
    @bank_accounts.each do |account|
      build_account_sheet(pkg.workbook, account, @txs_by_account[account.id] || [])
    end
    build_categories_sheet(pkg.workbook)

    pkg.to_stream.read
  end

  private

  def sheet_ref(name)
    "'#{name.to_s.gsub("'", "''")}'"
  end

  def clean_hex(hex, fallback = "2563EB")
    h = hex.to_s.delete("#").upcase
    h.match?(/\A[0-9A-F]{6}\z/) ? h : fallback
  end

  def build_styles(s)
    thin = { style: :thin, color: "E2E8F0" }
    top_dark = { style: :thin, color: "0F172A", edges: [ :top ] }

    @st = {}
    @st[:title] = s.add_style(bg_color: "0F172A", fg_color: "FFFFFF", b: true, sz: 15, alignment: { vertical: :center, indent: 1 })
    @st[:subtitle] = s.add_style(bg_color: "ECFDF5", fg_color: "065F46", i: true, sz: 10, alignment: { vertical: :center, indent: 1 })
    @st[:section] = s.add_style(fg_color: "0F172A", b: true, sz: 12, alignment: { vertical: :center })

    @st[:th_left] = s.add_style(bg_color: "0F172A", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :left, vertical: :center })
    @st[:th_center] = s.add_style(bg_color: "0F172A", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :center, vertical: :center })
    @st[:th_right] = s.add_style(bg_color: "0F172A", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :right, vertical: :center })
    @st[:th_exp_l] = s.add_style(bg_color: "E11D48", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :left, vertical: :center })
    @st[:th_exp_r] = s.add_style(bg_color: "E11D48", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :right, vertical: :center })
    @st[:th_exp_c] = s.add_style(bg_color: "E11D48", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :center, vertical: :center })
    @st[:th_inc_l] = s.add_style(bg_color: "059669", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :left, vertical: :center })
    @st[:th_inc_r] = s.add_style(bg_color: "059669", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :right, vertical: :center })
    @st[:th_inc_c] = s.add_style(bg_color: "059669", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :center, vertical: :center })

    @st[:kpi_lbl_blue] = s.add_style(bg_color: "EFF6FF", fg_color: "64748B", b: true, sz: 9, border: thin, alignment: { horizontal: :center, vertical: :center })
    @st[:kpi_val_blue] = s.add_style(bg_color: "EFF6FF", fg_color: "1D4ED8", b: true, sz: 12, format_code: INR_FMT, border: thin, alignment: { horizontal: :center, vertical: :center })
    @st[:kpi_lbl_green] = s.add_style(bg_color: "ECFDF5", fg_color: "64748B", b: true, sz: 9, border: thin, alignment: { horizontal: :center, vertical: :center })
    @st[:kpi_val_green] = s.add_style(bg_color: "ECFDF5", fg_color: "047857", b: true, sz: 12, format_code: INR_FMT, border: thin, alignment: { horizontal: :center, vertical: :center })
    @st[:kpi_lbl_red] = s.add_style(bg_color: "FFF1F2", fg_color: "64748B", b: true, sz: 9, border: thin, alignment: { horizontal: :center, vertical: :center })
    @st[:kpi_val_red] = s.add_style(bg_color: "FFF1F2", fg_color: "BE123C", b: true, sz: 12, format_code: INR_FMT, border: thin, alignment: { horizontal: :center, vertical: :center })
    @st[:kpi_lbl_slate] = s.add_style(bg_color: "F1F5F9", fg_color: "64748B", b: true, sz: 9, border: thin, alignment: { horizontal: :center, vertical: :center })
    @st[:kpi_val_slate] = s.add_style(bg_color: "F1F5F9", fg_color: "0F172A", b: true, sz: 12, format_code: INR_FMT, border: thin, alignment: { horizontal: :center, vertical: :center })

    %w[FFFFFF F8FAFC].each do |bg|
      sf = bg == "FFFFFF" ? :even : :odd
      @st[:"id_#{sf}"] = s.add_style(bg_color: bg, fg_color: "94A3B8", sz: 9, border: thin, alignment: { horizontal: :left, vertical: :center })
      @st[:"date_#{sf}"] = s.add_style(bg_color: bg, fg_color: "0F172A", sz: 10, format_code: DATE_FMT, border: thin, alignment: { horizontal: :left, vertical: :center })
      @st[:"text_#{sf}"] = s.add_style(bg_color: bg, fg_color: "0F172A", sz: 10, border: thin, alignment: { horizontal: :left, vertical: :center })
      @st[:"bold_left_#{sf}"] = s.add_style(bg_color: bg, fg_color: "0F172A", b: true, sz: 10, border: thin, alignment: { horizontal: :left, vertical: :center })
      @st[:"center_#{sf}"] = s.add_style(bg_color: bg, fg_color: "0F172A", sz: 10, border: thin, alignment: { horizontal: :center, vertical: :center })
      @st[:"inc_type_#{sf}"] = s.add_style(bg_color: bg, fg_color: "059669", b: true, sz: 10, border: thin, alignment: { horizontal: :center, vertical: :center })
      @st[:"exp_type_#{sf}"] = s.add_style(bg_color: bg, fg_color: "E11D48", b: true, sz: 10, border: thin, alignment: { horizontal: :center, vertical: :center })
      @st[:"money_#{sf}"] = s.add_style(bg_color: bg, fg_color: "0F172A", sz: 10, format_code: INR_FMT, border: thin, alignment: { horizontal: :right, vertical: :center })
      @st[:"money_bold_#{sf}"] = s.add_style(bg_color: bg, fg_color: "0F172A", b: true, sz: 10, format_code: INR_FMT, border: thin, alignment: { horizontal: :right, vertical: :center })
      @st[:"inc_money_#{sf}"] = s.add_style(bg_color: bg, fg_color: "059669", b: true, sz: 10, format_code: INR_FMT, border: thin, alignment: { horizontal: :right, vertical: :center })
      @st[:"exp_money_#{sf}"] = s.add_style(bg_color: bg, fg_color: "E11D48", b: true, sz: 10, format_code: INR_FMT, border: thin, alignment: { horizontal: :right, vertical: :center })
      @st[:"pct_#{sf}"] = s.add_style(bg_color: bg, fg_color: "334155", sz: 10, format_code: PCT_FMT, border: thin, alignment: { horizontal: :right, vertical: :center })
    end

    @st[:tot_text] = s.add_style(bg_color: "F1F5F9", fg_color: "0F172A", b: true, sz: 11, border: top_dark, alignment: { horizontal: :left, vertical: :center })
    @st[:tot_center] = s.add_style(bg_color: "F1F5F9", fg_color: "0F172A", b: true, sz: 11, border: top_dark, alignment: { horizontal: :center, vertical: :center })
    @st[:tot_money] = s.add_style(bg_color: "F1F5F9", fg_color: "0F172A", b: true, sz: 11, format_code: INR_FMT, border: top_dark, alignment: { horizontal: :right, vertical: :center })
    @st[:tot_inc] = s.add_style(bg_color: "F1F5F9", fg_color: "047857", b: true, sz: 11, format_code: INR_FMT, border: top_dark, alignment: { horizontal: :right, vertical: :center })
    @st[:tot_exp] = s.add_style(bg_color: "F1F5F9", fg_color: "BE123C", b: true, sz: 11, format_code: INR_FMT, border: top_dark, alignment: { horizontal: :right, vertical: :center })
    @st[:muted] = s.add_style(fg_color: "94A3B8", i: true, sz: 10, border: thin)
  end

  def build_summary_sheet(wb)
    wb.add_worksheet(name: "Summary") do |ws|
      ws.sheet_pr.tab_color = "059669"

      ws.add_row [ "SpendVibe — Personal Finance Summary", "", "", "", "", "", "", "" ], style: @st[:title], height: 34
      ws.merge_cells "A1:H1"

      ws.add_row [ "PostgreSQL Synced Workbook (INR ₹)  •  Accounts: #{@bank_accounts.size}  •  Synced: #{@updated_label}", "", "", "", "", "", "", "" ], style: @st[:subtitle], height: 21
      ws.merge_cells "A2:H2"

      ws.add_row [ "" ], height: 10
      ws.add_row [ "Bank Accounts Overview (Live Formulas)" ], style: @st[:section], height: 22
      ws.merge_cells "A4:H4"

      ws.add_row [ "Account Sheet", "Bank / Type", "Opening Balance", "Total Income", "Total Expense", "Net Flow", "Closing Balance", "Entries" ],
        style: [ @st[:th_left], @st[:th_left], @st[:th_right], @st[:th_right], @st[:th_right], @st[:th_right], @st[:th_right], @st[:th_center] ],
        height: 25

      @bank_accounts.each_with_index do |acct, idx|
        tx_count = (@txs_by_account[acct.id] || []).size
        ref = sheet_ref(acct.sheet_name)
        count_end = tx_count > 0 ? 6 + tx_count : 7
        sf = idx.odd? ? :odd : :even

        ws.add_row [
          acct.sheet_name,
          "#{acct.bank.name} • #{acct.account_type}",
          "=#{ref}!A4",
          "=#{ref}!C4",
          "=#{ref}!E4",
          "=#{ref}!G4",
          "=#{ref}!I4",
          "=COUNTA(#{ref}!B7:B#{count_end})"
        ],
          escape_formulas: [ true, true, false, false, false, false, false, false ],
          style: [
            @st[:"bold_left_#{sf}"], @st[:"text_#{sf}"], @st[:"money_#{sf}"],
            @st[:"inc_money_#{sf}"], @st[:"exp_money_#{sf}"], @st[:"money_bold_#{sf}"],
            @st[:"money_bold_#{sf}"], @st[:"center_#{sf}"]
          ],
          height: 23
      end

      if @bank_accounts.any?
        last_acct_row = 5 + @bank_accounts.size
        ws.add_row [
          "ALL ACCOUNTS TOTAL", "",
          "=SUM(C6:C#{last_acct_row})",
          "=SUM(D6:D#{last_acct_row})",
          "=SUM(E6:E#{last_acct_row})",
          "=SUM(F6:F#{last_acct_row})",
          "=SUM(G6:G#{last_acct_row})",
          "=SUM(H6:H#{last_acct_row})"
        ],
          escape_formulas: [ true, true, false, false, false, false, false, false ],
          style: [ @st[:tot_text], @st[:tot_text], @st[:tot_money], @st[:tot_inc], @st[:tot_exp], @st[:tot_money], @st[:tot_money], @st[:tot_center] ],
          height: 25
      end

      # Monthly Trend
      ws.add_row [ "" ], height: 12
      sec = ws.add_row [ "Monthly Income vs Expense" ], style: @st[:section], height: 22
      ws.merge_cells "A#{sec.row_index + 1}:E#{sec.row_index + 1}"
      ws.add_row [ "Month", "Income (₹)", "Expense (₹)", "Net Flow (₹)", "Savings Rate" ],
        style: [ @st[:th_left], @st[:th_right], @st[:th_right], @st[:th_right], @st[:th_right] ],
        height: 23

      monthly = build_monthly_stats
      if monthly.empty?
        er = ws.add_row [ "No transactions recorded yet.", "", "", "", "" ], style: @st[:muted], height: 21
        ws.merge_cells "A#{er.row_index + 1}:E#{er.row_index + 1}"
      else
        monthly.each_with_index do |m, idx|
          sf = idx.odd? ? :odd : :even
          r = ws.rows.size + 1
          ws.add_row [
            m[:label], m[:income], m[:expense],
            "=B#{r}-C#{r}",
            "=IF(B#{r}>0,D#{r}/B#{r},0)"
          ],
            escape_formulas: [ true, true, true, false, false ],
            style: [ @st[:"text_#{sf}"], @st[:"inc_money_#{sf}"], @st[:"exp_money_#{sf}"], @st[:"money_bold_#{sf}"], @st[:"pct_#{sf}"] ],
            height: 21
        end
      end

      write_category_section(ws, "Expense Breakdown by Type", build_category_stats("expense"), :exp)
      write_category_section(ws, "Income Breakdown by Type", build_category_stats("income"), :inc)

      ws.column_widths 24, 22, 16, 16, 16, 16, 16, 11
    end
  end

  def write_category_section(ws, title, stats, kind)
    ws.add_row [ "" ], height: 12
    sec = ws.add_row [ title ], style: @st[:section], height: 22
    ws.merge_cells "A#{sec.row_index + 1}:D#{sec.row_index + 1}"

    hdr_styles = kind == :exp ? [ @st[:th_exp_l], @st[:th_exp_r], @st[:th_exp_r], @st[:th_exp_c] ] : [ @st[:th_inc_l], @st[:th_inc_r], @st[:th_inc_r], @st[:th_inc_c] ]
    ws.add_row [ "Category", "Amount (₹)", "% Share", "Entries" ], style: hdr_styles, height: 22

    if stats.empty?
      er = ws.add_row [ "No entries yet.", "", "", "" ], style: @st[:muted], height: 20
      ws.merge_cells "A#{er.row_index + 1}:D#{er.row_index + 1}"
    else
      stats.each_with_index do |item, idx|
        sf = idx.odd? ? :odd : :even
        ws.add_row [ item[:category], item[:amount], item[:share], item[:count] ],
          style: [ @st[:"text_#{sf}"], @st[:"money_#{sf}"], @st[:"pct_#{sf}"], @st[:"center_#{sf}"] ],
          height: 21
      end
    end
  end

  def build_opening_balances_sheet(wb)
    wb.add_worksheet(name: "Opening Balances") do |ws|
      ws.sheet_pr.tab_color = "2563EB"
      ws.add_row [ "Yearly Opening Balances by Bank Account", "", "", "", "" ], style: @st[:title], height: 32
      ws.merge_cells "A1:E1"
      ws.add_row [ "Maintain starting balances per calendar year  •  Synced: #{@updated_label}", "", "", "", "" ], style: @st[:subtitle], height: 20
      ws.merge_cells "A2:E2"
      ws.add_row [ "" ], height: 8
      ws.add_row [ "Year", "Account Sheet", "Bank", "Opening Balance (₹)", "Notes" ],
        style: [ @st[:th_center], @st[:th_left], @st[:th_left], @st[:th_right], @st[:th_left] ],
        height: 24

      rows = []
      @bank_accounts.each do |acct|
        yobs = acct.yearly_opening_balances.sort_by(&:year)
        if yobs.any?
          yobs.each { |y| rows << [ y.year, acct.sheet_name, acct.bank.name, y.opening_balance.to_f.round(2), y.notes.to_s ] }
        else
          rows << [ Date.current.year, acct.sheet_name, acct.bank.name, acct.opening_balance.to_f.round(2), "Default opening balance" ]
        end
      end
      rows.sort_by! { |r| [ -r[0], r[1].downcase ] }

      rows.each_with_index do |row, idx|
        sf = idx.odd? ? :odd : :even
        ws.add_row row,
          style: [ @st[:"center_#{sf}"], @st[:"bold_left_#{sf}"], @st[:"text_#{sf}"], @st[:"money_#{sf}"], @st[:"text_#{sf}"] ],
          height: 21
      end

      ws.sheet_view.pane do |pane|
        pane.top_left_cell = "A5"
        pane.state = :frozen_split
        pane.y_split = 4
        pane.active_pane = :bottom_left
      end
      ws.auto_filter = "A4:E#{[ 4 + rows.size, 5 ].max}"
      ws.column_widths 10, 24, 18, 22, 34
    end
  end

  def build_account_sheet(wb, account, txs)
    hex = clean_hex(account.color_hex)
    wb.add_worksheet(name: account.sheet_name) do |ws|
      ws.sheet_pr.tab_color = hex
      s = wb.styles
      banner_style = s.add_style(bg_color: hex, fg_color: "FFFFFF", b: true, sz: 14, alignment: { vertical: :center, indent: 1 })
      sub_style = s.add_style(bg_color: "F8FAFC", fg_color: "475569", i: true, sz: 10, alignment: { vertical: :center, indent: 1 })

      last4 = account.account_number_last4.present? ? " (••#{account.account_number_last4})" : ""
      ws.add_row [ "#{account.name}#{last4} — #{account.bank.full_name.presence || account.bank.name} [#{account.account_type}]" ] + Array.new(9, ""), style: banner_style, height: 32
      ws.merge_cells "A1:J1"

      ws.add_row [ "SpendVibe Source Sheet  •  Currency: INR (₹)  •  Synced: #{@updated_label}" ] + Array.new(9, ""), style: sub_style, height: 20
      ws.merge_cells "A2:J2"

      tx_count = txs.size
      sum_end = tx_count > 0 ? 6 + tx_count : 7

      ws.add_row [ "Opening Balance", "", "Total Income", "", "Total Expense", "", "Net Change", "", "Closing Balance", "" ],
        style: [
          @st[:kpi_lbl_blue], @st[:kpi_lbl_blue], @st[:kpi_lbl_green], @st[:kpi_lbl_green],
          @st[:kpi_lbl_red], @st[:kpi_lbl_red], @st[:kpi_lbl_slate], @st[:kpi_lbl_slate],
          @st[:kpi_lbl_slate], @st[:kpi_lbl_slate]
        ],
        height: 18

      ws.add_row [
        account.opening_balance_for_year(txs.first&.tx_date&.year || Date.current.year).to_f.round(2), "",
        "=SUM(G7:G#{sum_end})", "",
        "=SUM(H7:H#{sum_end})", "",
        "=C4-E4", "",
        "=A4+C4-E4", ""
      ],
        escape_formulas: [ true, true, false, true, false, true, false, true, false, true ],
        style: [
          @st[:kpi_val_blue], @st[:kpi_val_blue], @st[:kpi_val_green], @st[:kpi_val_green],
          @st[:kpi_val_red], @st[:kpi_val_red], @st[:kpi_val_slate], @st[:kpi_val_slate],
          @st[:kpi_val_slate], @st[:kpi_val_slate]
        ],
        height: 26
      %w[A3:B3 C3:D3 E3:F3 G3:H3 I3:J3 A4:B4 C4:D4 E4:F4 G4:H4 I4:J4].each { |rng| ws.merge_cells rng }

      ws.add_row [ "" ], height: 9

      ws.add_row [ "ID", "Date", "Type", "Category", "Description", "Payment Mode", "Income (₹)", "Expense (₹)", "Balance (₹)", "Notes" ],
        style: [
          @st[:th_left], @st[:th_left], @st[:th_center], @st[:th_left], @st[:th_left],
          @st[:th_left], @st[:th_right], @st[:th_right], @st[:th_right], @st[:th_left]
        ],
        height: 25

      txs.each_with_index do |tx, idx|
        r = 7 + idx
        is_inc = tx.income?
        amt = tx.amount.to_f.round(2)
        sf = idx.odd? ? :odd : :even
        bal_formula = r == 7 ? "=A4+G#{r}-H#{r}" : "=I#{r - 1}+G#{r}-H#{r}"
        note_parts = [ tx.reference_no.presence, tx.notes.presence ].compact.join(" | ")

        ws.add_row [
          tx.external_uid,
          tx.tx_date,
          tx.type_label,
          tx.category_name,
          tx.description,
          tx.payment_mode&.name.to_s,
          is_inc ? amt : nil,
          is_inc ? nil : amt,
          bal_formula,
          note_parts
        ],
          escape_formulas: [ true, true, true, true, true, true, true, true, false, true ],
          types: [ :string, :date, :string, :string, :string, :string, :float, :float, nil, :string ],
          style: [
            @st[:"id_#{sf}"], @st[:"date_#{sf}"],
            is_inc ? @st[:"inc_type_#{sf}"] : @st[:"exp_type_#{sf}"],
            @st[:"text_#{sf}"], @st[:"text_#{sf}"], @st[:"text_#{sf}"],
            is_inc ? @st[:"inc_money_#{sf}"] : @st[:"money_#{sf}"],
            is_inc ? @st[:"money_#{sf}"] : @st[:"exp_money_#{sf}"],
            @st[:"money_bold_#{sf}"], @st[:"text_#{sf}"]
          ],
          height: 22
      end

      if tx_count.zero?
        ws.add_row Array.new(10, nil),
          style: [
            @st[:id_even], @st[:date_even], @st[:center_even], @st[:text_even], @st[:text_even],
            @st[:text_even], @st[:money_even], @st[:money_even], @st[:money_even], @st[:text_even]
          ],
          height: 20
      end

      tot_row = 7 + [ tx_count, 1 ].max
      ws.add_row [
        "", "", "", "", "TOTAL", "#{tx_count} entr#{tx_count == 1 ? 'y' : 'ies'}",
        "=SUM(G7:G#{sum_end})",
        "=SUM(H7:H#{sum_end})",
        "=A4+G#{tot_row}-H#{tot_row}",
        ""
      ],
        escape_formulas: [ true, true, true, true, true, true, false, false, false, true ],
        style: [
          @st[:tot_text], @st[:tot_text], @st[:tot_text], @st[:tot_text], @st[:tot_text],
          @st[:tot_text], @st[:tot_inc], @st[:tot_exp], @st[:tot_money], @st[:tot_text]
        ],
        height: 24

      ws.sheet_view.pane do |pane|
        pane.top_left_cell = "A7"
        pane.state = :frozen_split
        pane.y_split = 6
        pane.x_split = 0
        pane.active_pane = :bottom_left
      end

      ws.auto_filter = "A6:J#{[ 6 + tx_count, 7 ].max}"
      ws.column_widths 15, 14, 11, 20, 32, 16, 16, 16, 17, 28
    end
  end

  def build_categories_sheet(wb)
    wb.add_worksheet(name: "Categories") do |ws|
      ws.sheet_pr.tab_color = "6366F1"
      ws.add_row [ "Income Types, Expense Types & Budgets", "", "", "" ], style: @st[:title], height: 30
      ws.merge_cells "A1:D1"
      ws.add_row [ "" ], height: 8

      sec1 = ws.add_row [ "Expense Types" ], style: @st[:section], height: 22
      ws.merge_cells "A#{sec1.row_index + 1}:D#{sec1.row_index + 1}"
      ws.add_row [ "Name", "Monthly Budget (₹)", "Description", "Status" ],
        style: [ @st[:th_exp_l], @st[:th_exp_r], @st[:th_exp_l], @st[:th_exp_c] ], height: 22
      ExpenseType.order(:name).each_with_index do |et, idx|
        sf = idx.odd? ? :odd : :even
        ws.add_row [ et.name, et.monthly_budget&.to_f, et.description.to_s, et.active? ? "Active" : "Archived" ],
          style: [ @st[:"text_#{sf}"], @st[:"money_#{sf}"], @st[:"text_#{sf}"], @st[:"center_#{sf}"] ], height: 20
      end

      ws.add_row [ "" ], height: 10
      sec2 = ws.add_row [ "Income Types" ], style: @st[:section], height: 22
      ws.merge_cells "A#{sec2.row_index + 1}:D#{sec2.row_index + 1}"
      ws.add_row [ "Name", "Color", "Description", "Status" ],
        style: [ @st[:th_inc_l], @st[:th_inc_c], @st[:th_inc_l], @st[:th_inc_c] ], height: 22
      IncomeType.order(:name).each_with_index do |it, idx|
        sf = idx.odd? ? :odd : :even
        ws.add_row [ it.name, it.color_hex, it.description.to_s, it.active? ? "Active" : "Archived" ],
          style: [ @st[:"text_#{sf}"], @st[:"center_#{sf}"], @st[:"text_#{sf}"], @st[:"center_#{sf}"] ], height: 20
      end

      ws.column_widths 24, 20, 38, 12
    end
  end

  def build_monthly_stats
    grouped = Hash.new { |h, k| h[k] = { income: 0.0, expense: 0.0 } }
    @transactions.each do |tx|
      key = tx.tx_date.strftime("%Y-%m")
      if tx.income?
        grouped[key][:income] += tx.amount.to_f
      else
        grouped[key][:expense] += tx.amount.to_f
      end
    end
    grouped.keys.sort.map do |m|
      y, mo = m.split("-").map(&:to_i)
      {
        label: Date.new(y, mo, 1).strftime("%B %Y"),
        income: grouped[m][:income].round(2),
        expense: grouped[m][:expense].round(2)
      }
    end
  end

  def build_category_stats(tx_type)
    grouped = Hash.new { |h, k| h[k] = { amount: 0.0, count: 0 } }
    total = 0.0
    @transactions.each do |tx|
      next unless tx.tx_type == tx_type
      cat = tx.category_name
      amt = tx.amount.to_f
      grouped[cat][:amount] += amt
      grouped[cat][:count] += 1
      total += amt
    end
    grouped.map do |cat, info|
      amt = info[:amount].round(2)
      { category: cat, amount: amt, count: info[:count], share: total > 0 ? (amt / total) : 0.0 }
    end.sort_by { |r| -r[:amount] }
  end
end
