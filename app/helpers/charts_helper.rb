# frozen_string_literal: true

module ChartsHelper
  def monthly_trend_svg(monthly_stats)
    if monthly_stats.blank?
      return tag.div(class: "empty-state", style: "padding:36px 12px") do
        tag.p("Add income or expenses to see your monthly cashflow chart.", style: "margin:0")
      end
    end

    data = monthly_stats.last(6)
    max_val = [ 100.0, *data.map { |d| [ d[:income], d[:expense] ].max } ].max
    mag = 10**(Math.log10(max_val).floor)
    nice_max = (max_val / (mag / 2.0)).ceil * (mag / 2.0)

    w = 560.0
    h = 220.0
    pad_l = 56.0
    pad_r = 16.0
    pad_t = 18.0
    pad_b = 34.0
    plot_w = w - pad_l - pad_r
    plot_h = h - pad_t - pad_b

    parts = []
    [ 0.0, 0.25, 0.5, 0.75, 1.0 ].each do |t|
      y = pad_t + plot_h * (1.0 - t)
      dash = t > 0 ? 'stroke-dasharray="3 3"' : ""
      parts << %(<line x1="#{pad_l}" y1="#{y.round(1)}" x2="#{w - pad_r}" y2="#{y.round(1)}" stroke="var(--border)" stroke-width="1" #{dash}/>)
      parts << %(<text x="#{pad_l - 8}" y="#{(y + 4).round(1)}" text-anchor="end" fill="var(--text-muted)" font-size="10.5" font-weight="600">#{ERB::Util.html_escape(SpendVibeConstants.format_short_inr(nice_max * t))}</text>)
    end

    group_w = plot_w / data.size
    bar_w = [ 22.0, [ 10.0, group_w * 0.26 ].max ].min
    gap = [ 3.0, bar_w * 0.24 ].max

    data.each_with_index do |d, i|
      cx = pad_l + group_w * i + group_w / 2.0
      inc_h = d[:income] > 0 ? [ 3.0, (d[:income] / nice_max) * plot_h ].max : 0.0
      exp_h = d[:expense] > 0 ? [ 3.0, (d[:expense] / nice_max) * plot_h ].max : 0.0
      inc_y = pad_t + plot_h - inc_h
      exp_y = pad_t + plot_h - exp_h
      label = SpendVibeConstants.short_month_label(d[:month])
      tip = "#{SpendVibeConstants.month_label(d[:month])}\nIncome: #{SpendVibeConstants.format_inr(d[:income])}\nExpense: #{SpendVibeConstants.format_inr(d[:expense])}\nNet: #{SpendVibeConstants.format_inr(d[:net], sign: true)}"

      parts << <<~SVG
        <g>
          <title>#{ERB::Util.html_escape(tip)}</title>
          <rect x="#{(cx - bar_w - gap / 2.0).round(1)}" y="#{inc_y.round(1)}" width="#{bar_w.round(1)}" height="#{inc_h.round(1)}" rx="5" fill="#10b981"/>
          <rect x="#{(cx + gap / 2.0).round(1)}" y="#{exp_y.round(1)}" width="#{bar_w.round(1)}" height="#{exp_h.round(1)}" rx="5" fill="#f43f5e"/>
          <text x="#{cx.round(1)}" y="#{h - 12}" text-anchor="middle" fill="var(--text-muted)" font-size="11" font-weight="650">#{ERB::Util.html_escape(label)}</text>
        </g>
      SVG
    end

    %(<svg viewBox="0 0 #{w.to_i} #{h.to_i}" width="100%" style="display:block;max-height:240px" role="img" aria-label="Monthly Income vs Expense chart">#{parts.join}</svg>).html_safe
  end

  def category_donut_svg(stats, type)
    rows = stats[:rows]
    total = stats[:total]
    if rows.blank? || total <= 0
      return tag.div(class: "empty-state", style: "padding:36px 12px") do
        tag.p("No #{type.downcase} entries in this period.", style: "margin:0")
      end
    end

    r = 64.0
    circ = 2 * Math::PI * r
    offset = 0.0
    slices = rows.map do |item|
      len = [ 0.0, (item[:amount] / total) * circ ].max
      dash_gap = rows.size > 1 ? [ 2.5, len * 0.15 ].min : 0.0
      color = item[:color].presence || SpendVibeConstants.color_for_category(item[:category], type)
      tip = "#{item[:category]}: #{SpendVibeConstants.format_inr(item[:amount])} (#{(item[:share] * 100).round(1)}%)"
      svg = %(<circle cx="85" cy="85" r="#{r}" fill="none" stroke="#{color}" stroke-width="20" stroke-dasharray="#{[ 0.0, len - dash_gap ].max.round(2)} #{circ.round(2)}" stroke-dashoffset="#{(-offset).round(2)}" transform="rotate(-90 85 85)"><title>#{ERB::Util.html_escape(tip)}</title></circle>)
      offset += len
      svg
    end.join

    legend = rows.map do |item|
      color = item[:color].presence || SpendVibeConstants.color_for_category(item[:category], type)
      <<~HTML
        <div class="donut-row">
          <div class="donut-row-left">
            <span class="bank-dot" style="background:#{color}"></span>
            <span class="donut-row-label" title="#{ERB::Util.html_escape(item[:category])}">#{ERB::Util.html_escape(item[:category])}</span>
          </div>
          <div class="donut-row-val tabular">
            #{ERB::Util.html_escape(SpendVibeConstants.format_inr(item[:amount], compact: true))}<span class="donut-row-pct">#{(item[:share] * 100).round}%</span>
          </div>
        </div>
      HTML
    end.join

    <<~HTML.html_safe
      <div class="donut-wrap">
        <div class="donut-svg-box">
          <svg viewBox="0 0 170 170" width="170" height="170" role="img" aria-label="#{ERB::Util.html_escape(type)} breakdown donut chart">
            <circle cx="85" cy="85" r="#{r}" fill="none" stroke="var(--bg-muted)" stroke-width="20"/>
            #{slices}
          </svg>
          <div class="donut-center">
            <span>Total #{ERB::Util.html_escape(type)}</span>
            <strong class="tabular">#{ERB::Util.html_escape(SpendVibeConstants.format_short_inr(total))}</strong>
          </div>
        </div>
        <div class="donut-list">#{legend}</div>
      </div>
    HTML
  end
end
