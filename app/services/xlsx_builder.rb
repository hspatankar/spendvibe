# frozen_string_literal: true

require "caxlsx"

# Generates a richly styled 4-sheet .xlsx workbook (Summary, SBI, HDFC, Janata Sahakari)
# with live Excel formulas, running balances, freeze panes, auto-filters, and INR formatting.
class XlsxBuilder
  INR_FMT = '"₹"#,##0.00;-"₹"#,##0.00;"₹"0.00'
  PCT_FMT = "0.0%"
  DATE_FMT = "dd-mmm-yyyy"

  def self.build(transactions:, opening_balances:)
    new(transactions: transactions, opening_balances: opening_balances).to_binary
  end

  def initialize(transactions:, opening_balances:)
    @transactions = SpendVibeConstants.sort_transactions(transactions)
    @opening_balances = opening_balances || {}
    @bank_totals = SpendVibeConstants.compute_bank_totals(@transactions, @opening_balances)
    @updated_label = Time.current.in_time_zone("Asia/Kolkata").strftime("%d %b %Y, %I:%M %p IST")
  end

  def to_binary
    pkg = Axlsx::Package.new
    pkg.workbook.use_autowidth = false
    build_styles(pkg.workbook.styles)

    build_summary_sheet(pkg.workbook)
    SpendVibeConstants::BANKS.each do |bank|
      build_bank_sheet(pkg.workbook, bank, @bank_totals[bank[:id]])
    end

    pkg.to_stream.read
  end

  private

  def sheet_ref(name)
    "'#{name.gsub("'", "''")}'"
  end

  def build_styles(s)
    thin = { style: :thin, color: "E2E8F0" }
    dark_top = { style: :thin, color: "0F172A" }
    dark_double = { style: :double, color: "0F172A" }

    @st = {}
    @st[:title] = s.add_style(bg_color: "0F172A", fg_color: "FFFFFF", b: true, sz: 15, alignment: { vertical: :center, indent: 1 })
    @st[:subtitle] = s.add_style(bg_color: "ECFDF5", fg_color: "065F46", i: true, sz: 10, alignment: { vertical: :center, indent: 1 })
    @st[:section] = s.add_style(fg_color: "0F172A", b: true, sz: 12, alignment: { vertical: :center })

    @st[:th_left] = s.add_style(bg_color: "0F172A", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :left, vertical: :center })
    @st[:th_center] = s.add_style(bg_color: "0F172A", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :center, vertical: :center })
    @st[:th_right] = s.add_style(bg_color: "0F172A", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :right, vertical: :center })
    @st[:th_exp] = s.add_style(bg_color: "E11D48", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :right, vertical: :center })
    @st[:th_exp_l] = s.add_style(bg_color: "E11D48", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :left, vertical: :center })
    @st[:th_exp_c] = s.add_style(bg_color: "E11D48", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :center, vertical: :center })
    @st[:th_inc] = s.add_style(bg_color: "059669", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :right, vertical: :center })
    @st[:th_inc_l] = s.add_style(bg_color: "059669", fg_color: "FFFFFF", b: true, sz: 10, border: thin, alignment: { horizontal: :left, vertical: :center })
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
      suffix = bg == "FFFFFF" ? :even : :odd
      @st[:"id_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "94A3B8", sz: 9, border: thin, alignment: { horizontal: :left, vertical: :center })
      @st[:"date_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "0F172A", sz: 10, format_code: DATE_FMT, border: thin, alignment: { horizontal: :left, vertical: :center })
      @st[:"text_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "0F172A", sz: 10, border: thin, alignment: { horizontal: :left, vertical: :center })
      @st[:"center_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "0F172A", sz: 10, border: thin, alignment: { horizontal: :center, vertical: :center })
      @st[:"bold_left_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "0F172A", b: true, sz: 10, border: thin, alignment: { horizontal: :left, vertical: :center })
      @st[:"inc_type_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "059669", b: true, sz: 10, border: thin, alignment: { horizontal: :center, vertical: :center })
      @st[:"exp_type_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "E11D48", b: true, sz: 10, border: thin, alignment: { horizontal: :center, vertical: :center })
      @st[:"money_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "0F172A", sz: 10, format_code: INR_FMT, border: thin, alignment: { horizontal: :right, vertical: :center })
      @st[:"money_bold_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "0F172A", b: true, sz: 10, format_code: INR_FMT, border: thin, alignment: { horizontal: :right, vertical: :center })
      @st[:"inc_money_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "059669", b: true, sz: 10, format_code: INR_FMT, border: thin, alignment: { horizontal: :right, vertical: :center })
      @st[:"exp_money_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "E11D48", b: true, sz: 10, format_code: INR_FMT, border: thin, alignment: { horizontal: :right, vertical: :center })
      @st[:"pct_#{suffix}"] = s.add_style(bg_color: bg, fg_color: "334155", sz: 10, format_code: PCT_FMT, border: thin, alignment: { horizontal: :right, vertical: :center })
    end

    total_border = { edges: %i[top bottom left right], style: :thin, color: "E2E8F0" }
    @st[:tot_text] = s.add_style(bg_color: "F1F5F9", fg_color: "0F172A", b: true, sz: 11, border: { style: :thin, color: "0F172A", edges: [ :top ] }, alignment: { horizontal: :left, vertical: :center })
    @st[:tot_center] = s.add_style(bg_color: "F1F5F9", fg_color: "0F172A", b: true, sz: 11, border: { style: :thin, color: "0F172A", edges: [ :top ] }, alignment: { horizontal: :center, vertical: :center })
    @st[:tot_money] = s.add_style(bg_color: "F1F5F9", fg_color: "0F172A", b: true, sz: 11, format_code: INR_FMT, border: { style: :thin, color: "0F172A", edges: [ :top ] }, alignment: { horizontal: :right, vertical: :center })
    @st[:tot_inc] = s.add_style(bg_color: "F1F5F9", fg_color: "047857", b: true, sz: 11, format_code: INR_FMT, border: { style: :thin, color: "0F172A", edges: [ :top ] }, alignment: { horizontal: :right, vertical: :center })
    @st[:tot_exp] = s.add_style(bg_color: "F1F5F9", fg_color: "BE123C", b: true, sz: 11, format_code: INR_FMT, border: { style: :thin, color: "0F172A", edges: [ :top ] }, alignment: { horizontal: :right, vertical: :center })
    @st[:muted] = s.add_style(fg_color: "94A3B8", i: true, sz: 10, border: total_border)
  end

  def build_summary_sheet(wb)
    wb.add_worksheet(name: SpendVibeConstants::SUMMARY_SHEET) do |ws|
      ws.sheet_pr.tab_color = "059669"

      ws.add_row [ "SpendVibe — Personal Finance Summary", "", "", "", "", "", "" ], style: @st[:title], height: 34
      ws.merge_cells "A1:G1"

      ws.add_row [ "All Bank Accounts Overview (INR ₹)  •  Last Synced: #{@updated_label}", "", "", "", "", "", "" ], style: @st[:subtitle], height: 21
      ws.merge_cells "A2:G2"

      ws.add_row [ "" ], height: 10
      ws.add_row [ "Bank Account Balances (Live Formulas)" ], style: @st[:section], height: 22
      ws.merge_cells "A4:G4"

      ws.add_row [ "Bank Account", "Opening Balance", "Total Income", "Total Expense", "Net Flow", "Closing Balance", "Entries" ],
        style: [ @st[:th_left], @st[:th_right], @st[:th_right], @st[:th_right], @st[:th_right], @st[:th_right], @st[:th_center] ],
        height: 25

      SpendVibeConstants::BANKS.each_with_index do |bank, idx|
        info = @bank_totals[bank[:id]]
        ref = sheet_ref(bank[:id])
        count_end = info[:count] > 0 ? 6 + info[:count] : 7
        sf = idx.odd? ? :odd : :even

        ws.add_row [
          bank[:id],
          "=#{ref}!A4",
          "=#{ref}!C4",
          "=#{ref}!E4",
          "=#{ref}!G4",
          "=#{ref}!I4",
          "=COUNTA(#{ref}!B7:B#{count_end})"
        ],
          escape_formulas: [ true, false, false, false, false, false, false ],
          style: [
            @st[:"bold_left_#{sf}"],
            @st[:"money_#{sf}"],
            @st[:"inc_money_#{sf}"],
            @st[:"exp_money_#{sf}"],
            @st[:"money_bold_#{sf}"],
            @st[:"money_bold_#{sf}"],
            @st[:"center_#{sf}"]
          ],
          height: 23
      end

      ws.add_row [
        "ALL BANKS TOTAL",
        "=SUM(B6:B8)",
        "=SUM(C6:C8)",
        "=SUM(D6:D8)",
        "=SUM(E6:E8)",
        "=SUM(F6:F8)",
        "=SUM(G6:G8)"
      ],
        escape_formulas: [ true, false, false, false, false, false, false ],
        style: [ @st[:tot_text], @st[:tot_money], @st[:tot_inc], @st[:tot_exp], @st[:tot_money], @st[:tot_money], @st[:tot_center] ],
        height: 25

      # Monthly Trend
      ws.add_row [ "" ], height: 12
      ws.add_row [ "Monthly Income vs Expense" ], style: @st[:section], height: 22
      ws.merge_cells "A11:E11"
      ws.add_row [ "Month", "Income (₹)", "Expense (₹)", "Net Flow (₹)", "Savings Rate" ],
        style: [ @st[:th_left], @st[:th_right], @st[:th_right], @st[:th_right], @st[:th_right] ],
        height: 23

      monthly = SpendVibeConstants.build_monthly_stats(@transactions)
      cur_row = 13
      if monthly.empty?
        ws.add_row [ "No transactions recorded yet.", "", "", "", "" ], style: @st[:muted], height: 21
        ws.merge_cells "A#{cur_row}:E#{cur_row}"
      else
        monthly.each_with_index do |m, idx|
          sf = idx.odd? ? :odd : :even
          ws.add_row [
            SpendVibeConstants.month_label(m[:month]),
            m[:income],
            m[:expense],
            "=B#{cur_row}-C#{cur_row}",
            "=IF(B#{cur_row}>0,D#{cur_row}/B#{cur_row},0)"
          ],
            escape_formulas: [ true, true, true, false, false ],
            style: [ @st[:"text_#{sf}"], @st[:"inc_money_#{sf}"], @st[:"exp_money_#{sf}"], @st[:"money_bold_#{sf}"], @st[:"pct_#{sf}"] ],
            height: 21
          cur_row += 1
        end
      end

      # Expense Breakdown
      write_category_section(ws, "Expense Breakdown by Category", SpendVibeConstants.build_category_stats(@transactions, "Expense"), :exp)
      # Income Breakdown
      write_category_section(ws, "Income Breakdown by Category", SpendVibeConstants.build_category_stats(@transactions, "Income"), :inc)

      ws.column_widths 24, 17, 17, 17, 17, 17, 12
    end
  end

  def write_category_section(ws, title, stats, kind)
    ws.add_row [ "" ], height: 12
    sec_row = ws.add_row [ title ], style: @st[:section], height: 22
    ws.merge_cells "A#{sec_row.row_index + 1}:D#{sec_row.row_index + 1}"

    hdr_styles = kind == :exp ? [ @st[:th_exp_l], @st[:th_exp], @st[:th_exp], @st[:th_exp_c] ] : [ @st[:th_inc_l], @st[:th_inc], @st[:th_inc], @st[:th_inc_c] ]
    ws.add_row [ "Category", "Amount (₹)", "% Share", "Entries" ], style: hdr_styles, height: 22

    if stats[:rows].empty?
      er = ws.add_row [ "No entries yet.", "", "", "" ], style: @st[:muted], height: 20
      ws.merge_cells "A#{er.row_index + 1}:D#{er.row_index + 1}"
    else
      stats[:rows].each_with_index do |item, idx|
        sf = idx.odd? ? :odd : :even
        ws.add_row [ item[:category], item[:amount], item[:share], item[:count] ],
          style: [ @st[:"text_#{sf}"], @st[:"money_#{sf}"], @st[:"pct_#{sf}"], @st[:"center_#{sf}"] ],
          height: 21
      end
    end
  end

  def build_bank_sheet(wb, bank, info)
    wb.add_worksheet(name: bank[:id]) do |ws|
      ws.sheet_pr.tab_color = bank[:excel_hex]
      s = wb.styles
      banner_style = s.add_style(bg_color: bank[:excel_hex], fg_color: "FFFFFF", b: true, sz: 14, alignment: { vertical: :center, indent: 1 })
      sub_style = s.add_style(bg_color: bank[:excel_light_hex], fg_color: "475569", i: true, sz: 10, alignment: { vertical: :center, indent: 1 })

      # Row 1: Title
      ws.add_row [ "#{bank[:id]} — #{bank[:full_name]}" ] + Array.new(9, ""), style: banner_style, height: 32
      ws.merge_cells "A1:J1"

      # Row 2: Subtitle
      ws.add_row [ "SpendVibe Source of Truth  •  Currency: INR (₹)  •  Updated: #{@updated_label}" ] + Array.new(9, ""), style: sub_style, height: 20
      ws.merge_cells "A2:J2"

      tx_count = info[:txs].size
      sum_end = tx_count > 0 ? 6 + tx_count : 7

      # Row 3: KPI labels
      ws.add_row [
        "Opening Balance", "",
        "Total Income", "",
        "Total Expense", "",
        "Net Change", "",
        "Closing Balance", ""
      ],
        style: [
          @st[:kpi_lbl_blue], @st[:kpi_lbl_blue],
          @st[:kpi_lbl_green], @st[:kpi_lbl_green],
          @st[:kpi_lbl_red], @st[:kpi_lbl_red],
          @st[:kpi_lbl_slate], @st[:kpi_lbl_slate],
          @st[:kpi_lbl_slate], @st[:kpi_lbl_slate]
        ],
        height: 18

      # Row 4: KPI values (A4 is editable Opening Balance!)
      ws.add_row [
        info[:opening], "",
        "=SUM(G7:G#{sum_end})", "",
        "=SUM(H7:H#{sum_end})", "",
        "=C4-E4", "",
        "=A4+C4-E4", ""
      ],
        escape_formulas: [ true, true, false, true, false, true, false, true, false, true ],
        style: [
          @st[:kpi_val_blue], @st[:kpi_val_blue],
          @st[:kpi_val_green], @st[:kpi_val_green],
          @st[:kpi_val_red], @st[:kpi_val_red],
          @st[:kpi_val_slate], @st[:kpi_val_slate],
          @st[:kpi_val_slate], @st[:kpi_val_slate]
        ],
        height: 26

      %w[A3:B3 C3:D3 E3:F3 G3:H3 I3:J3 A4:B4 C4:D4 E4:F4 G4:H4 I4:J4].each { |rng| ws.merge_cells rng }

      # Row 5: Spacer
      ws.add_row [ "" ], height: 9

      # Row 6: Table Header (frozen)
      ws.add_row [ "ID", "Date", "Type", "Category", "Description", "Payment Mode", "Income (₹)", "Expense (₹)", "Balance (₹)", "Notes" ],
        style: [
          @st[:th_left], @st[:th_left], @st[:th_center], @st[:th_left], @st[:th_left],
          @st[:th_left], @st[:th_right], @st[:th_right], @st[:th_right], @st[:th_left]
        ],
        height: 25

      # Rows 7+: Transactions with running balance formulas
      info[:txs].each_with_index do |tx, idx|
        r = 7 + idx
        is_inc = tx[:type] == "Income"
        amt = SpendVibeConstants.round_money(tx[:amount])
        sf = idx.odd? ? :odd : :even
        bal_formula = r == 7 ? "=A4+G#{r}-H#{r}" : "=I#{r - 1}+G#{r}-H#{r}"
        date_val = tx[:date].is_a?(Date) ? tx[:date] : SpendVibeConstants.parse_flexible_date(tx[:date])

        ws.add_row [
          tx[:id],
          date_val || tx[:date].to_s,
          tx[:type],
          tx[:category],
          tx[:description],
          tx[:mode].to_s,
          is_inc ? amt : nil,
          is_inc ? nil : amt,
          bal_formula,
          tx[:notes].to_s
        ],
          escape_formulas: [ true, true, true, true, true, true, true, true, false, true ],
          types: [ :string, (date_val ? :date : :string), :string, :string, :string, :string, :float, :float, nil, :string ],
          style: [
            @st[:"id_#{sf}"],
            @st[:"date_#{sf}"],
            is_inc ? @st[:"inc_type_#{sf}"] : @st[:"exp_type_#{sf}"],
            @st[:"text_#{sf}"],
            @st[:"text_#{sf}"],
            @st[:"text_#{sf}"],
            is_inc ? @st[:"inc_money_#{sf}"] : @st[:"money_#{sf}"],
            is_inc ? @st[:"money_#{sf}"] : @st[:"exp_money_#{sf}"],
            @st[:"money_bold_#{sf}"],
            @st[:"text_#{sf}"]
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

      # Totals Row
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
      ws.column_widths 14, 14, 11, 20, 32, 16, 16, 16, 17, 28
    end
  end
end
