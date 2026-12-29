/**
 * Crisp zero-dependency SVG charts for Income vs Expense trend and Category breakdown.
 */
(function (global) {
  "use strict";

  const C = global.SpendVibeConstants;

  function renderTrendChart(container, monthlyStats) {
    if (!container) return;
    if (!monthlyStats || monthlyStats.length === 0) {
      container.innerHTML = `<div class="empty-state" style="padding:36px 12px"><p style="margin:0">Add income or expenses to see your monthly cashflow chart.</p></div>`;
      return;
    }

    const data = monthlyStats.slice(-6);
    const maxVal = Math.max(
      100,
      ...data.map((d) => Math.max(d.income, d.expense))
    );
    // Nice rounded ceiling
    const magnitude = Math.pow(10, Math.floor(Math.log10(maxVal)));
    const niceMax = Math.ceil(maxVal / (magnitude / 2)) * (magnitude / 2);

    const W = 560;
    const H = 220;
    const padL = 56;
    const padR = 16;
    const padT = 18;
    const padB = 34;
    const plotW = W - padL - padR;
    const plotH = H - padT - padB;

    const ticks = [0, 0.25, 0.5, 0.75, 1];
    const gridSvg = ticks
      .map((t) => {
        const y = padT + plotH * (1 - t);
        const val = niceMax * t;
        return `
          <line x1="${padL}" y1="${y.toFixed(1)}" x2="${W - padR}" y2="${y.toFixed(1)}" stroke="var(--border)" stroke-width="1" ${t > 0 ? 'stroke-dasharray="3 3"' : ""}/>
          <text x="${padL - 8}" y="${(y + 4).toFixed(1)}" text-anchor="end" fill="var(--text-muted)" font-size="10.5" font-weight="600">${C.escapeHtml(C.formatShortINR(val))}</text>
        `;
      })
      .join("");

    const groupW = plotW / data.length;
    const barW = Math.min(22, Math.max(10, groupW * 0.26));
    const gap = Math.max(3, barW * 0.24);

    const barsSvg = data
      .map((d, i) => {
        const cx = padL + groupW * i + groupW / 2;
        const incH = d.income > 0 ? Math.max(3, (d.income / niceMax) * plotH) : 0;
        const expH = d.expense > 0 ? Math.max(3, (d.expense / niceMax) * plotH) : 0;
        const incY = padT + plotH - incH;
        const expY = padT + plotH - expH;
        const label = C.shortMonthLabel(d.month);
        const title = `${C.monthLabel(d.month)}\nIncome: ${C.formatINR(d.income)}\nExpense: ${C.formatINR(d.expense)}\nNet: ${C.formatINR(d.net, { sign: true })}`;

        return `
          <g>
            <title>${C.escapeHtml(title)}</title>
            <rect x="${(cx - barW - gap / 2).toFixed(1)}" y="${incY.toFixed(1)}" width="${barW.toFixed(1)}" height="${incH.toFixed(1)}" rx="5" fill="#10b981"/>
            <rect x="${(cx + gap / 2).toFixed(1)}" y="${expY.toFixed(1)}" width="${barW.toFixed(1)}" height="${expH.toFixed(1)}" rx="5" fill="#f43f5e"/>
            <text x="${cx.toFixed(1)}" y="${H - 12}" text-anchor="middle" fill="var(--text-muted)" font-size="11" font-weight="650">${C.escapeHtml(label)}</text>
          </g>
        `;
      })
      .join("");

    container.innerHTML = `
      <svg viewBox="0 0 ${W} ${H}" width="100%" style="display:block;max-height:240px" role="img" aria-label="Monthly Income vs Expense chart">
        ${gridSvg}
        ${barsSvg}
      </svg>
    `;
  }

  function renderDonutChart(container, categoryStats, type) {
    if (!container) return;
    if (!categoryStats || !categoryStats.rows || categoryStats.rows.length === 0 || categoryStats.total <= 0) {
      container.innerHTML = `<div class="empty-state" style="padding:36px 12px"><p style="margin:0">No ${C.escapeHtml(type.toLowerCase())} entries in this period.</p></div>`;
      return;
    }

    const rows = categoryStats.rows;
    const total = categoryStats.total;
    const r = 64;
    const cx = 85;
    const cy = 85;
    const strokeW = 20;
    const circumference = 2 * Math.PI * r;
    let offset = 0;

    const slices = rows
      .map((item) => {
        const len = Math.max(0, (item.amount / total) * circumference);
        const color = C.colorForCategory(item.category, type);
        const dashGap = rows.length > 1 ? Math.min(2.5, len * 0.15) : 0;
        const svg = `
          <circle
            cx="${cx}" cy="${cy}" r="${r}"
            fill="none"
            stroke="${color}"
            stroke-width="${strokeW}"
            stroke-dasharray="${Math.max(0, len - dashGap).toFixed(2)} ${circumference.toFixed(2)}"
            stroke-dashoffset="${(-offset).toFixed(2)}"
            transform="rotate(-90 ${cx} ${cy})"
          >
            <title>${C.escapeHtml(item.category)}: ${C.escapeHtml(C.formatINR(item.amount))} (${(item.share * 100).toFixed(1)}%)</title>
          </circle>
        `;
        offset += len;
        return svg;
      })
      .join("");

    const legend = rows
      .map((item) => {
        const color = C.colorForCategory(item.category, type);
        return `
          <div class="donut-row">
            <div class="donut-row-left">
              <span class="bank-dot" style="background:${color}"></span>
              <span class="donut-row-label" title="${C.escapeHtml(item.category)}">${C.escapeHtml(item.category)}</span>
            </div>
            <div class="donut-row-val tabular">
              ${C.escapeHtml(C.formatINR(item.amount, { compact: true }))}<span class="donut-row-pct">${(item.share * 100).toFixed(0)}%</span>
            </div>
          </div>
        `;
      })
      .join("");

    container.innerHTML = `
      <div class="donut-wrap">
        <div class="donut-svg-box">
          <svg viewBox="0 0 170 170" width="170" height="170" role="img" aria-label="${C.escapeHtml(type)} breakdown donut chart">
            <circle cx="${cx}" cy="${cy}" r="${r}" fill="none" stroke="var(--bg-muted)" stroke-width="${strokeW}"/>
            ${slices}
          </svg>
          <div class="donut-center">
            <span>Total ${C.escapeHtml(type)}</span>
            <strong class="tabular">${C.escapeHtml(C.formatShortINR(total))}</strong>
          </div>
        </div>
        <div class="donut-list">${legend}</div>
      </div>
    `;
  }

  global.SpendVibeCharts = {
    renderTrendChart,
    renderDonutChart,
  };
})(window);
