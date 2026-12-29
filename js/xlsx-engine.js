/**
 * ExcelJS 4-sheet .xlsx builder & flexible parser.
 * Produces a styled workbook: Summary, SBI, HDFC, Janata Sahakari
 * with live Excel formulas, running balances, freeze panes, and INR formatting.
 */
(function (global) {
  "use strict";

  const C = global.SpendVibeConstants;
  const INR_FMT = '"₹"#,##0.00;-"₹"#,##0.00;"₹"0.00';
  const PCT_FMT = "0.0%";
  const DATE_FMT = "dd-mmm-yyyy";

  const THIN_BORDER = {
    top: { style: "thin", color: { argb: "FFE2E8F0" } },
    left: { style: "thin", color: { argb: "FFE2E8F0" } },
    bottom: { style: "thin", color: { argb: "FFE2E8F0" } },
    right: { style: "thin", color: { argb: "FFE2E8F0" } },
  };

  const TOTAL_BORDER = {
    top: { style: "thin", color: { argb: "FF0F172A" } },
    bottom: { style: "double", color: { argb: "FF0F172A" } },
    left: { style: "thin", color: { argb: "FFE2E8F0" } },
    right: { style: "thin", color: { argb: "FFE2E8F0" } },
  };

  function ensureExcelJS() {
    if (!global.ExcelJS) {
      throw new Error("ExcelJS library failed to load. Check your internet connection and reload.");
    }
    return global.ExcelJS;
  }

  function isoToExcelDate(iso) {
    const parts = String(iso || "").split("-").map(Number);
    if (parts.length !== 3 || parts.some(Number.isNaN)) return iso || "";
    return new Date(Date.UTC(parts[0], parts[1] - 1, parts[2]));
  }

  function sheetRef(name) {
    return `'${String(name).replace(/'/g, "''")}'`;
  }

  function computeBankTotals(transactions, openingBalances) {
    const totals = {};
    for (const bank of C.BANKS) {
      const opening = C.roundMoney(openingBalances[bank.id] || 0);
      const txs = C.sortTransactions(transactions.filter((t) => t.bank === bank.id));
      let income = 0;
      let expense = 0;
      for (const tx of txs) {
        if (tx.type === "Income") income += Number(tx.amount) || 0;
        else expense += Number(tx.amount) || 0;
      }
      income = C.roundMoney(income);
      expense = C.roundMoney(expense);
      const net = C.roundMoney(income - expense);
      const closing = C.roundMoney(opening + net);
      totals[bank.id] = { opening, income, expense, net, closing, count: txs.length, txs };
    }
    return totals;
  }

  function buildMonthlyStats(transactions) {
    const map = new Map();
    for (const tx of transactions) {
      if (!tx.date || tx.date.length < 7) continue;
      const key = tx.date.slice(0, 7);
      if (!map.has(key)) map.set(key, { month: key, income: 0, expense: 0 });
      const entry = map.get(key);
      if (tx.type === "Income") entry.income += Number(tx.amount) || 0;
      else entry.expense += Number(tx.amount) || 0;
    }
    return [...map.values()]
      .sort((a, b) => a.month.localeCompare(b.month))
      .map((m) => {
        const income = C.roundMoney(m.income);
        const expense = C.roundMoney(m.expense);
        const net = C.roundMoney(income - expense);
        const savingsRate = income > 0 ? net / income : 0;
        return { month: m.month, income, expense, net, savingsRate };
      });
  }

  function buildCategoryStats(transactions, type) {
    const map = new Map();
    let total = 0;
    for (const tx of transactions) {
      if (tx.type !== type) continue;
      const cat = tx.category || (type === "Income" ? "Other Income" : "Other Expense");
      const amt = Number(tx.amount) || 0;
      total += amt;
      const cur = map.get(cat) || { category: cat, amount: 0, count: 0 };
      cur.amount += amt;
      cur.count += 1;
      map.set(cat, cur);
    }
    return {
      total: C.roundMoney(total),
      rows: [...map.values()]
        .map((r) => ({
          category: r.category,
          amount: C.roundMoney(r.amount),
          count: r.count,
          share: total > 0 ? r.amount / total : 0,
        }))
        .sort((a, b) => b.amount - a.amount),
    };
  }

  function styleHeaderRow(row, fillHex = "FF0F172A", colCount = 10) {
    row.height = 26;
    for (let c = 1; c <= colCount; c++) {
      const cell = row.getCell(c);
      cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: fillHex } };
      cell.font = { name: "Calibri", size: 10.5, bold: true, color: { argb: "FFFFFFFF" } };
      cell.alignment = { vertical: "middle", horizontal: c >= 7 && c <= 9 ? "right" : (c === 3 ? "center" : "left") };
      cell.border = THIN_BORDER;
    }
  }

  function buildBankSheet(wb, bank, info, updatedLabel) {
    const ws = wb.addWorksheet(bank.id, {
      properties: { tabColor: { argb: bank.excelHex } },
      views: [{ state: "frozen", ySplit: 6, showGridLines: true }],
    });

    ws.columns = [
      { key: "id", width: 14 },
      { key: "date", width: 14 },
      { key: "type", width: 11 },
      { key: "category", width: 20 },
      { key: "description", width: 32 },
      { key: "mode", width: 16 },
      { key: "income", width: 16 },
      { key: "expense", width: 16 },
      { key: "balance", width: 17 },
      { key: "notes", width: 28 },
    ];

    // Row 1: Title Banner
    ws.mergeCells("A1:J1");
    const titleCell = ws.getCell("A1");
    titleCell.value = `${bank.id} — ${bank.fullName}`;
    titleCell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: bank.excelHex } };
    titleCell.font = { name: "Calibri", size: 15, bold: true, color: { argb: "FFFFFFFF" } };
    titleCell.alignment = { vertical: "middle", horizontal: "left", indent: 1 };
    ws.getRow(1).height = 32;

    // Row 2: Subtitle
    ws.mergeCells("A2:J2");
    const subCell = ws.getCell("A2");
    subCell.value = `SpendVibe Source of Truth  •  Currency: INR (₹)  •  Updated: ${updatedLabel}`;
    subCell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: bank.excelLightHex } };
    subCell.font = { name: "Calibri", size: 9.5, italic: true, color: { argb: "FF475569" } };
    subCell.alignment = { vertical: "middle", horizontal: "left", indent: 1 };
    ws.getRow(2).height = 20;

    // Row 3 & 4: KPI Strip (Opening Balance is editable input cell A4)
    const txCount = info.txs.length;
    const sumEndRow = txCount > 0 ? 6 + txCount : 7;

    const kpis = [
      { rangeLbl: "A3:B3", rangeVal: "A4:B4", valCell: "A4", label: "Opening Balance", value: info.opening, bg: "FFEFF6FF", color: "FF1D4ED8", isEditable: true },
      { rangeLbl: "C3:D3", rangeVal: "C4:D4", valCell: "C4", label: "Total Income", formula: `SUM(G7:G${sumEndRow})`, result: info.income, bg: "FFECFDF5", color: "FF047857" },
      { rangeLbl: "E3:F3", rangeVal: "E4:F4", valCell: "E4", label: "Total Expense", formula: `SUM(H7:H${sumEndRow})`, result: info.expense, bg: "FFFFF1F2", color: "FFBE123C" },
      { rangeLbl: "G3:H3", rangeVal: "G4:H4", valCell: "G4", label: "Net Change", formula: "C4-E4", result: info.net, bg: "FFF8FAFC", color: info.net >= 0 ? "FF047857" : "FFBE123C" },
      { rangeLbl: "I3:J3", rangeVal: "I4:J4", valCell: "I4", label: "Closing Balance", formula: "A4+C4-E4", result: info.closing, bg: "FFF1F5F9", color: "FF0F172A" },
    ];

    ws.getRow(3).height = 18;
    ws.getRow(4).height = 26;

    for (const k of kpis) {
      ws.mergeCells(k.rangeLbl);
      ws.mergeCells(k.rangeVal);
      const [lblStart, lblEnd] = k.rangeLbl.split(":");
      const [valStart, valEnd] = k.rangeVal.split(":");
      const lblColStart = ws.getCell(lblStart).col;
      const lblColEnd = ws.getCell(lblEnd).col;
      const valColStart = ws.getCell(valStart).col;
      const valColEnd = ws.getCell(valEnd).col;

      for (let c = lblColStart; c <= lblColEnd; c++) {
        const cell = ws.getRow(3).getCell(c);
        cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: k.bg } };
        cell.border = {
          top: THIN_BORDER.top,
          left: c === lblColStart ? THIN_BORDER.left : undefined,
          right: c === lblColEnd ? THIN_BORDER.right : undefined,
        };
      }
      const lbl = ws.getCell(lblStart);
      lbl.value = k.label;
      lbl.font = { name: "Calibri", size: 9, bold: true, color: { argb: "FF64748B" } };
      lbl.alignment = { vertical: "middle", horizontal: "center" };

      for (let c = valColStart; c <= valColEnd; c++) {
        const cell = ws.getRow(4).getCell(c);
        cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: k.bg } };
        cell.border = {
          bottom: THIN_BORDER.bottom,
          left: c === valColStart ? THIN_BORDER.left : undefined,
          right: c === valColEnd ? THIN_BORDER.right : undefined,
        };
      }
      const val = ws.getCell(k.valCell);
      val.value = k.isEditable ? k.value : { formula: k.formula, result: k.result };
      val.numFmt = INR_FMT;
      val.font = { name: "Calibri", size: 12.5, bold: true, color: { argb: k.color } };
      val.alignment = { vertical: "middle", horizontal: "center" };
    }

    // Row 5: Spacer
    ws.getRow(5).height = 10;

    // Row 6: Table Header
    const headerRow = ws.getRow(6);
    headerRow.values = [
      "ID",
      "Date",
      "Type",
      "Category",
      "Description",
      "Payment Mode",
      "Income (₹)",
      "Expense (₹)",
      "Balance (₹)",
      "Notes",
    ];
    styleHeaderRow(headerRow, "FF0F172A", 10);

    // Rows 7+: Transactions with running balance formulas
    let running = info.opening;
    info.txs.forEach((tx, idx) => {
      const r = 7 + idx;
      const amt = C.roundMoney(tx.amount);
      const isIncome = tx.type === "Income";
      running = C.roundMoney(running + (isIncome ? amt : -amt));

      const row = ws.getRow(r);
      row.values = [
        tx.id,
        isoToExcelDate(tx.date),
        tx.type,
        tx.category,
        tx.description,
        tx.mode || "",
        isIncome ? amt : null,
        isIncome ? null : amt,
        { formula: r === 7 ? `A4+G${r}-H${r}` : `I${r - 1}+G${r}-H${r}`, result: running },
        tx.notes || "",
      ];
      row.height = 22;
      const stripe = idx % 2 === 1 ? "FFF8FAFC" : "FFFFFFFF";

      for (let c = 1; c <= 10; c++) {
        const cell = row.getCell(c);
        cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: stripe } };
        cell.font = { name: "Calibri", size: 10, color: { argb: "FF0F172A" } };
        cell.border = THIN_BORDER;
        cell.alignment = { vertical: "middle", horizontal: c >= 7 && c <= 9 ? "right" : (c === 3 ? "center" : "left") };
      }

      row.getCell(1).font = { name: "Calibri", size: 9, color: { argb: "FF94A3B8" } };
      row.getCell(2).numFmt = DATE_FMT;
      row.getCell(3).font = {
        name: "Calibri",
        size: 10,
        bold: true,
        color: { argb: isIncome ? "FF059669" : "FFE11D48" },
      };
      row.getCell(7).numFmt = INR_FMT;
      if (isIncome) row.getCell(7).font = { name: "Calibri", size: 10, bold: true, color: { argb: "FF059669" } };
      row.getCell(8).numFmt = INR_FMT;
      if (!isIncome) row.getCell(8).font = { name: "Calibri", size: 10, bold: true, color: { argb: "FFE11D48" } };
      row.getCell(9).numFmt = INR_FMT;
      row.getCell(9).font = { name: "Calibri", size: 10, bold: true, color: { argb: running >= 0 ? "FF0F172A" : "FFBE123C" } };
    });

    // If empty, leave row 7 formatted nicely so manual edits in Excel start neatly
    if (txCount === 0) {
      const emptyRow = ws.getRow(7);
      emptyRow.height = 20;
      emptyRow.getCell(2).numFmt = DATE_FMT;
      emptyRow.getCell(7).numFmt = INR_FMT;
      emptyRow.getCell(8).numFmt = INR_FMT;
      emptyRow.getCell(9).numFmt = INR_FMT;
    }

    // Total Row
    const totalRowIdx = 7 + Math.max(txCount, 1);
    const totalRow = ws.getRow(totalRowIdx);
    totalRow.height = 25;
    totalRow.values = [
      "",
      "",
      "",
      "",
      "TOTAL",
      `${txCount} entr${txCount === 1 ? "y" : "ies"}`,
      { formula: `SUM(G7:G${sumEndRow})`, result: info.income },
      { formula: `SUM(H7:H${sumEndRow})`, result: info.expense },
      { formula: `A4+G${totalRowIdx}-H${totalRowIdx}`, result: info.closing },
      "",
    ];

    for (let c = 1; c <= 10; c++) {
      const cell = totalRow.getCell(c);
      cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FFF1F5F9" } };
      cell.font = { name: "Calibri", size: 10.5, bold: true, color: { argb: "FF0F172A" } };
      cell.border = TOTAL_BORDER;
      cell.alignment = { vertical: "middle", horizontal: c >= 7 && c <= 9 ? "right" : "left" };
    }
    totalRow.getCell(7).numFmt = INR_FMT;
    totalRow.getCell(7).font = { name: "Calibri", size: 10.5, bold: true, color: { argb: "FF047857" } };
    totalRow.getCell(8).numFmt = INR_FMT;
    totalRow.getCell(8).font = { name: "Calibri", size: 10.5, bold: true, color: { argb: "FFBE123C" } };
    totalRow.getCell(9).numFmt = INR_FMT;

    // Auto-filter on header + transaction range
    ws.autoFilter = {
      from: { row: 6, column: 1 },
      to: { row: Math.max(6 + txCount, 7), column: 10 },
    };

    // Page setup for clean PDF/print
    ws.pageSetup = { orientation: "landscape", fitToPage: true, fitToWidth: 1, fitToHeight: 0 };
  }

  function buildSummarySheet(wb, bankTotals, allTransactions, updatedLabel) {
    const ws = wb.addWorksheet(C.SUMMARY_SHEET, {
      properties: { tabColor: { argb: "FF059669" } },
      views: [{ showGridLines: true }],
    });

    ws.columns = [
      { width: 22 },
      { width: 17 },
      { width: 17 },
      { width: 17 },
      { width: 17 },
      { width: 17 },
      { width: 13 },
    ];

    // Title
    ws.mergeCells("A1:G1");
    const t = ws.getCell("A1");
    t.value = "SpendVibe — Personal Finance Summary";
    t.fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FF0F172A" } };
    t.font = { name: "Calibri", size: 16, bold: true, color: { argb: "FFFFFFFF" } };
    t.alignment = { vertical: "middle", horizontal: "left", indent: 1 };
    ws.getRow(1).height = 36;

    ws.mergeCells("A2:G2");
    const s = ws.getCell("A2");
    s.value = `All Bank Accounts Overview (INR ₹)  •  Last Synced: ${updatedLabel}`;
    s.fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FFECFDF5" } };
    s.font = { name: "Calibri", size: 9.5, italic: true, color: { argb: "FF065F46" } };
    s.alignment = { vertical: "middle", horizontal: "left", indent: 1 };
    ws.getRow(2).height = 21;

    ws.getRow(3).height = 12;

    // Section 1: Bank Overview
    ws.mergeCells("A4:G4");
    const sec1 = ws.getCell("A4");
    sec1.value = "Bank Account Balances (Live Formulas)";
    sec1.font = { name: "Calibri", size: 12, bold: true, color: { argb: "FF0F172A" } };
    ws.getRow(4).height = 22;

    const h1 = ws.getRow(5);
    h1.values = ["Bank Account", "Opening Balance", "Total Income", "Total Expense", "Net Flow", "Closing Balance", "Entries"];
    h1.height = 25;
    for (let c = 1; c <= 7; c++) {
      const cell = h1.getCell(c);
      cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FF1E293B" } };
      cell.font = { name: "Calibri", size: 10, bold: true, color: { argb: "FFFFFFFF" } };
      cell.alignment = { vertical: "middle", horizontal: c === 1 ? "left" : (c === 7 ? "center" : "right") };
      cell.border = THIN_BORDER;
    }

    let grandOpening = 0;
    let grandIncome = 0;
    let grandExpense = 0;
    let grandCount = 0;

    C.BANKS.forEach((bank, idx) => {
      const info = bankTotals[bank.id];
      const ref = sheetRef(bank.id);
      const countEnd = info.count > 0 ? 6 + info.count : 7;
      grandOpening += info.opening;
      grandIncome += info.income;
      grandExpense += info.expense;
      grandCount += info.count;

      const row = ws.getRow(6 + idx);
      row.height = 24;
      row.values = [
        bank.id,
        { formula: `${ref}!A4`, result: info.opening },
        { formula: `${ref}!C4`, result: info.income },
        { formula: `${ref}!E4`, result: info.expense },
        { formula: `${ref}!G4`, result: info.net },
        { formula: `${ref}!I4`, result: info.closing },
        { formula: `COUNTA(${ref}!B7:B${countEnd})`, result: info.count },
      ];
      for (let c = 1; c <= 7; c++) {
        const cell = row.getCell(c);
        cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: idx % 2 === 1 ? "FFF8FAFC" : "FFFFFFFF" } };
        cell.border = THIN_BORDER;
        cell.font = { name: "Calibri", size: 10.5, bold: c === 1 || c === 6, color: { argb: "FF0F172A" } };
        cell.alignment = { vertical: "middle", horizontal: c === 1 ? "left" : (c === 7 ? "center" : "right") };
        if (c >= 2 && c <= 6) cell.numFmt = INR_FMT;
      }
      row.getCell(1).font = { name: "Calibri", size: 10.5, bold: true, color: { argb: bank.excelHex } };
      row.getCell(3).font = { name: "Calibri", size: 10.5, color: { argb: "FF059669" } };
      row.getCell(4).font = { name: "Calibri", size: 10.5, color: { argb: "FFE11D48" } };
      row.getCell(5).font = { name: "Calibri", size: 10.5, bold: true, color: { argb: info.net >= 0 ? "FF059669" : "FFE11D48" } };
    });

    const grandNet = C.roundMoney(grandIncome - grandExpense);
    const grandClosing = C.roundMoney(grandOpening + grandNet);
    const totRow = ws.getRow(9);
    totRow.height = 26;
    totRow.values = [
      "ALL BANKS TOTAL",
      { formula: "SUM(B6:B8)", result: C.roundMoney(grandOpening) },
      { formula: "SUM(C6:C8)", result: C.roundMoney(grandIncome) },
      { formula: "SUM(D6:D8)", result: C.roundMoney(grandExpense) },
      { formula: "SUM(E6:E8)", result: grandNet },
      { formula: "SUM(F6:F8)", result: grandClosing },
      { formula: "SUM(G6:G8)", result: grandCount },
    ];
    for (let c = 1; c <= 7; c++) {
      const cell = totRow.getCell(c);
      cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FFF1F5F9" } };
      cell.font = { name: "Calibri", size: 10.5, bold: true, color: { argb: "FF0F172A" } };
      cell.border = TOTAL_BORDER;
      cell.alignment = { vertical: "middle", horizontal: c === 1 ? "left" : (c === 7 ? "center" : "right") };
      if (c >= 2 && c <= 6) cell.numFmt = INR_FMT;
    }

    // Section 2: Monthly Trend
    let curRow = 11;
    ws.mergeCells(`A${curRow}:E${curRow}`);
    ws.getCell(`A${curRow}`).value = "Monthly Income vs Expense";
    ws.getCell(`A${curRow}`).font = { name: "Calibri", size: 12, bold: true, color: { argb: "FF0F172A" } };
    ws.getRow(curRow).height = 22;
    curRow++;

    const hm = ws.getRow(curRow);
    hm.values = ["Month", "Income (₹)", "Expense (₹)", "Net Flow (₹)", "Savings Rate"];
    hm.height = 23;
    for (let c = 1; c <= 5; c++) {
      const cell = hm.getCell(c);
      cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FF334155" } };
      cell.font = { name: "Calibri", size: 10, bold: true, color: { argb: "FFFFFFFF" } };
      cell.alignment = { vertical: "middle", horizontal: c === 1 ? "left" : "right" };
      cell.border = THIN_BORDER;
    }
    curRow++;

    const monthly = buildMonthlyStats(allTransactions);
    if (monthly.length === 0) {
      ws.mergeCells(`A${curRow}:E${curRow}`);
      const emptyM = ws.getCell(`A${curRow}`);
      emptyM.value = "No transactions recorded yet.";
      emptyM.font = { name: "Calibri", size: 10, italic: true, color: { argb: "FF94A3B8" } };
      emptyM.border = THIN_BORDER;
      curRow++;
    } else {
      monthly.forEach((m, i) => {
        const r = ws.getRow(curRow);
        r.height = 21;
        r.values = [
          C.monthLabel(m.month),
          m.income,
          m.expense,
          { formula: `B${curRow}-C${curRow}`, result: m.net },
          { formula: `IF(B${curRow}>0,D${curRow}/B${curRow},0)`, result: m.savingsRate },
        ];
        for (let c = 1; c <= 5; c++) {
          const cell = r.getCell(c);
          cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: i % 2 === 1 ? "FFF8FAFC" : "FFFFFFFF" } };
          cell.border = THIN_BORDER;
          cell.font = { name: "Calibri", size: 10, color: { argb: "FF0F172A" } };
          cell.alignment = { vertical: "middle", horizontal: c === 1 ? "left" : "right" };
        }
        r.getCell(2).numFmt = INR_FMT;
        r.getCell(2).font = { name: "Calibri", size: 10, color: { argb: "FF059669" } };
        r.getCell(3).numFmt = INR_FMT;
        r.getCell(3).font = { name: "Calibri", size: 10, color: { argb: "FFE11D48" } };
        r.getCell(4).numFmt = INR_FMT;
        r.getCell(5).numFmt = PCT_FMT;
        curRow++;
      });
    }

    // Section 3: Category Breakdowns (Expenses, then Income)
    curRow += 1;
    const writeCategorySection = (title, stats, headerHex) => {
      ws.mergeCells(`A${curRow}:D${curRow}`);
      ws.getCell(`A${curRow}`).value = title;
      ws.getCell(`A${curRow}`).font = { name: "Calibri", size: 12, bold: true, color: { argb: "FF0F172A" } };
      ws.getRow(curRow).height = 22;
      curRow++;

      const hdr = ws.getRow(curRow);
      hdr.values = ["Category", "Amount (₹)", "% Share", "Entries"];
      hdr.height = 22;
      for (let c = 1; c <= 4; c++) {
        const cell = hdr.getCell(c);
        cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: headerHex } };
        cell.font = { name: "Calibri", size: 10, bold: true, color: { argb: "FFFFFFFF" } };
        cell.alignment = { vertical: "middle", horizontal: c === 1 ? "left" : (c === 4 ? "center" : "right") };
        cell.border = THIN_BORDER;
      }
      curRow++;

      if (stats.rows.length === 0) {
        ws.mergeCells(`A${curRow}:D${curRow}`);
        const cell = ws.getCell(`A${curRow}`);
        cell.value = "No entries yet.";
        cell.font = { name: "Calibri", size: 10, italic: true, color: { argb: "FF94A3B8" } };
        cell.border = THIN_BORDER;
        curRow++;
      } else {
        stats.rows.forEach((item, i) => {
          const r = ws.getRow(curRow);
          r.height = 21;
          r.values = [item.category, item.amount, item.share, item.count];
          for (let c = 1; c <= 4; c++) {
            const cell = r.getCell(c);
            cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: i % 2 === 1 ? "FFF8FAFC" : "FFFFFFFF" } };
            cell.border = THIN_BORDER;
            cell.font = { name: "Calibri", size: 10, color: { argb: "FF0F172A" } };
            cell.alignment = { vertical: "middle", horizontal: c === 1 ? "left" : (c === 4 ? "center" : "right") };
          }
          r.getCell(2).numFmt = INR_FMT;
          r.getCell(3).numFmt = PCT_FMT;
          curRow++;
        });
      }
      curRow += 1;
    };

    writeCategorySection("Expense Breakdown by Category", buildCategoryStats(allTransactions, "Expense"), "FFE11D48");
    writeCategorySection("Income Breakdown by Category", buildCategoryStats(allTransactions, "Income"), "FF059669");

    ws.pageSetup = { orientation: "landscape", fitToPage: true, fitToWidth: 1, fitToHeight: 0 };
  }

  /**
   * Build a styled 4-sheet .xlsx ArrayBuffer from in-memory state.
   */
  async function buildWorkbookBuffer(state) {
    const ExcelJS = ensureExcelJS();
    const wb = new ExcelJS.Workbook();
    wb.creator = "SpendVibe";
    wb.created = new Date();
    wb.modified = new Date();
    wb.calcProperties.fullCalcOnLoad = true;

    const transactions = C.sortTransactions(state.transactions || []);
    const openingBalances = state.openingBalances || {};
    const updatedLabel = new Date().toLocaleString("en-IN", {
      dateStyle: "medium",
      timeStyle: "short",
    });

    const bankTotals = computeBankTotals(transactions, openingBalances);

    buildSummarySheet(wb, bankTotals, transactions, updatedLabel);
    for (const bank of C.BANKS) {
      buildBankSheet(wb, bank, bankTotals[bank.id], updatedLabel);
    }

    return await wb.xlsx.writeBuffer();
  }

  function findOpeningBalance(ws) {
    // Check rows 1-10 for "opening balance" label
    for (let r = 1; r <= Math.min(10, ws.rowCount); r++) {
      const row = ws.getRow(r);
      const maxCol = Math.min(12, Math.max(row.cellCount, 10));
      for (let c = 1; c <= maxCol; c++) {
        const txt = C.cellText(row.getCell(c).value).toLowerCase();
        if (txt === "opening balance" || txt.startsWith("opening bal")) {
          // Prefer value directly below (SpendVibe layout: A3 -> A4)
          const below = ws.getRow(r + 1).getCell(c).value;
          const right = row.getCell(c + 1).value;
          if (below != null && below !== "" && C.cellText(below).toLowerCase() !== "opening balance") {
            return C.parseFlexibleNumber(below);
          }
          if (right != null && right !== "") {
            return C.parseFlexibleNumber(right);
          }
        }
      }
    }
    return 0;
  }

  function detectHeaderMapping(ws) {
    const maxScan = Math.min(20, ws.rowCount);
    for (let r = 1; r <= maxScan; r++) {
      const row = ws.getRow(r);
      const cols = {};
      const maxCol = Math.min(20, Math.max(row.cellCount, 12));
      for (let c = 1; c <= maxCol; c++) {
        const h = C.cellText(row.getCell(c).value).toLowerCase().replace(/\s+/g, " ").trim();
        if (!h) continue;
        if (h === "id" || h === "tx id" || h === "transaction id") cols.id = c;
        else if (h === "date" || h.includes("txn date") || h.includes("transaction date")) cols.date = c;
        else if (h === "type" || h.includes("tx type")) cols.type = c;
        else if (h.includes("category")) cols.category = c;
        else if (h.includes("description") || h.includes("narration") || h.includes("particular") || h === "merchant" || h === "details") cols.description = c;
        else if (h.includes("mode") || h.includes("payment") || h.includes("method")) cols.mode = c;
        else if (h.startsWith("income") || h.startsWith("credit") || h.includes("deposit") || h === "cr") cols.income = c;
        else if (h.startsWith("expense") || h.startsWith("debit") || h.includes("withdraw") || h === "dr") cols.expense = c;
        else if (h === "amount" || h.startsWith("amount ")) cols.amount = c;
        else if (h.startsWith("balance") || h.includes("running bal")) cols.balance = c;
        else if (h.includes("note") || h.includes("remark") || h.includes("memo")) cols.notes = c;
      }

      const hasDate = Boolean(cols.date);
      const hasMoney = Boolean(cols.income || cols.expense || cols.amount);
      const hasText = Boolean(cols.description || cols.category || cols.type);
      if (hasDate && (hasMoney || hasText)) {
        return { headerRow: r, cols };
      }
    }
    return null;
  }

  /**
   * Parse an .xlsx ArrayBuffer into SpendVibe in-memory state.
   */
  async function parseWorkbookBuffer(buffer) {
    const ExcelJS = ensureExcelJS();
    const wb = new ExcelJS.Workbook();
    await wb.xlsx.load(buffer);

    const openingBalances = { SBI: 0, HDFC: 0, "Janata Sahakari": 0 };
    const transactions = [];
    const sheetsFound = [];
    const warnings = [];
    const usedIds = new Set();

    for (const ws of wb.worksheets) {
      const sheetName = String(ws.name || "").trim();
      if (sheetName.toLowerCase() === "summary" || sheetName.toLowerCase() === "dashboard") {
        continue;
      }
      const bankId = C.matchBankName(sheetName);
      if (!bankId) {
        continue;
      }

      sheetsFound.push(bankId);
      openingBalances[bankId] = findOpeningBalance(ws);

      const mapping = detectHeaderMapping(ws);
      if (!mapping) {
        warnings.push(`Could not detect a transaction header row in sheet "${sheetName}".`);
        continue;
      }

      const { headerRow, cols } = mapping;
      for (let r = headerRow + 1; r <= ws.rowCount; r++) {
        const row = ws.getRow(r);
        const rawDate = cols.date ? row.getCell(cols.date).value : "";
        const rawDesc = cols.description ? C.cellText(row.getCell(cols.description).value) : "";
        const rawCat = cols.category ? C.cellText(row.getCell(cols.category).value) : "";
        const rawType = cols.type ? C.cellText(row.getCell(cols.type).value) : "";
        const rawMode = cols.mode ? C.cellText(row.getCell(cols.mode).value) : "";
        const rawNotes = cols.notes ? C.cellText(row.getCell(cols.notes).value) : "";
        const rawId = cols.id ? C.cellText(row.getCell(cols.id).value) : "";

        // Stop/skip total rows
        if (
          rawDesc.toUpperCase() === "TOTAL" ||
          rawDesc.toUpperCase() === "GRAND TOTAL" ||
          rawCat.toUpperCase() === "TOTAL" ||
          rawType.toUpperCase() === "TOTAL"
        ) {
          continue;
        }

        const date = C.parseFlexibleDate(rawDate);
        let incAmt = cols.income ? C.parseFlexibleNumber(row.getCell(cols.income).value) : 0;
        let expAmt = cols.expense ? C.parseFlexibleNumber(row.getCell(cols.expense).value) : 0;
        const genericAmt = cols.amount ? C.parseFlexibleNumber(row.getCell(cols.amount).value) : 0;

        if (!date && !rawDesc && incAmt === 0 && expAmt === 0 && genericAmt === 0) {
          continue; // Blank row
        }
        if (!date) {
          continue;
        }

        let type = "Expense";
        let amount = 0;

        if (incAmt > 0 && expAmt === 0) {
          type = "Income";
          amount = incAmt;
        } else if (expAmt > 0 && incAmt === 0) {
          type = "Expense";
          amount = expAmt;
        } else if (incAmt > 0 || expAmt > 0) {
          if (rawType.toLowerCase().includes("inc") || rawType.toLowerCase().includes("cr")) {
            type = "Income";
            amount = incAmt || expAmt;
          } else {
            type = expAmt >= incAmt ? "Expense" : "Income";
            amount = Math.max(expAmt, incAmt);
          }
        } else if (genericAmt !== 0) {
          const typeLower = rawType.toLowerCase();
          if (typeLower.includes("inc") || typeLower.includes("credit") || typeLower === "cr") {
            type = "Income";
            amount = Math.abs(genericAmt);
          } else if (typeLower.includes("exp") || typeLower.includes("debit") || typeLower === "dr") {
            type = "Expense";
            amount = Math.abs(genericAmt);
          } else if (genericAmt < 0) {
            type = "Expense";
            amount = Math.abs(genericAmt);
          } else {
            type = "Income";
            amount = Math.abs(genericAmt);
          }
        }

        if (amount <= 0) {
          continue;
        }

        let id = rawId && !usedIds.has(rawId) ? rawId : C.generateId();
        while (usedIds.has(id)) id = C.generateId();
        usedIds.add(id);

        transactions.push({
          id,
          bank: bankId,
          date,
          type,
          category: rawCat || (type === "Income" ? "Other Income" : "Other Expense"),
          description: rawDesc || rawCat || (type === "Income" ? "Income" : "Expense"),
          mode: rawMode || "UPI",
          amount: C.roundMoney(amount),
          notes: rawNotes,
          createdAt: `${date}T00:00:${String(r % 60).padStart(2, "0")}.000Z`,
        });
      }
    }

    const missingBanks = C.BANK_NAMES.filter((b) => !sheetsFound.includes(b));
    if (missingBanks.length > 0 && sheetsFound.length > 0) {
      warnings.push(`Missing sheet(s): ${missingBanks.join(", ")}. They will be added on the next save.`);
    }

    return {
      openingBalances,
      transactions: C.sortTransactions(transactions),
      sheetsFound,
      warnings,
      allSheetNames: wb.worksheets.map((w) => w.name),
    };
  }

  function downloadBuffer(buffer, filename = "SpendVibe.xlsx") {
    const blob = new Blob([buffer], {
      type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = filename;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1500);
  }

  global.SpendVibeXLSX = {
    buildWorkbookBuffer,
    parseWorkbookBuffer,
    downloadBuffer,
    computeBankTotals,
    buildMonthlyStats,
    buildCategoryStats,
  };
})(window);
