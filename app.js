(() => {
  const BANK_ACCOUNTS = [
    { name: "SBI", color: "#3b82f6", keywords: ["sbi", "state bank"] },
    { name: "HDFC", color: "#ef4444", keywords: ["hdfc"] },
    { name: "Janata Sahakari", color: "#f59e0b", keywords: ["janata", "sahakari", "jsb"] },
  ];

  const EXPENSE_CATEGORIES = [
    { name: "Food & Dining", emoji: "🍜", color: "#f59e0b", keywords: ["coffee", "tea", "chai", "lunch", "dinner", "breakfast", "food", "pizza", "burger", "swiggy", "zomato", "cafe", "restaurant", "snack", "biryani", "drink", "bar", "starbucks", "blue tokai"] },
    { name: "Groceries", emoji: "🛒", color: "#10b981", keywords: ["grocery", "groceries", "blinkit", "zepto", "instamart", "bigbasket", "milk", "veggies", "fruits", "vegetables", "mart", "supermarket", "eggs", "bread"] },
    { name: "Transport", emoji: "🚕", color: "#0ea5e9", keywords: ["uber", "ola", "rapido", "cab", "taxi", "auto", "metro", "bus", "train", "petrol", "fuel", "diesel", "parking", "toll", "commute"] },
    { name: "Shopping", emoji: "🛍️", color: "#8b5cf6", keywords: ["amazon", "flipkart", "myntra", "shopping", "clothes", "shoes", "shirt", "jeans", "bag", "watch", "gift", "electronics", "gadget"] },
    { name: "Bills & Utilities", emoji: "💡", color: "#6366f1", keywords: ["rent", "electricity", "power", "water", "wifi", "broadband", "internet", "mobile", "recharge", "gas", "bill", "maintenance", "emi"] },
    { name: "Health", emoji: "💊", color: "#ec4899", keywords: ["pharmacy", "medicine", "doctor", "hospital", "clinic", "gym", "fitness", "health", "test", "dental", "protein"] },
    { name: "Entertainment", emoji: "🎬", color: "#f43f5e", keywords: ["movie", "cinema", "pvr", "inox", "concert", "game", "gaming", "bowling", "party", "book", "music"] },
    { name: "Travel", emoji: "✈️", color: "#14b8a6", keywords: ["flight", "hotel", "airbnb", "trip", "travel", "visa", "resort", "booking", "makemytrip", "indigo"] },
    { name: "Subscriptions", emoji: "🔁", color: "#a855f7", keywords: ["netflix", "spotify", "prime", "youtube", "icloud", "chatgpt", "claude", "subscription", "saas", "membership", "apple"] },
    { name: "Other", emoji: "✨", color: "#64748b", keywords: [] },
  ];

  const INCOME_CATEGORIES = [
    { name: "Salary", emoji: "💼", color: "#10b981", keywords: ["salary", "payroll", "paycheck", "stipend", "wages"] },
    { name: "Bank Interest", emoji: "🏦", color: "#0ea5e9", keywords: ["interest", "fd interest", "sb interest", "savings interest", "rd interest"] },
    { name: "Share Dividend", emoji: "📈", color: "#6366f1", keywords: ["dividend", "dividends", "share dividend", "stock dividend", "equity dividend"] },
    { name: "Freelance / Bonus", emoji: "💎", color: "#a855f7", keywords: ["freelance", "bonus", "incentive", "consulting", "commission"] },
    { name: "Refund / Cashback", emoji: "↩️", color: "#14b8a6", keywords: ["refund", "cashback", "reimbursement", "reward"] },
    { name: "Other Income", emoji: "💰", color: "#22c55e", keywords: ["income", "received", "credit", "rent received"] },
  ];

  const ALL_CATEGORIES = [...INCOME_CATEGORIES, ...EXPENSE_CATEGORIES];

  const PAYMENTS = [
    { name: "UPI", keywords: ["upi", "gpay", "phonepe", "paytm", "bhim", "qr"] },
    { name: "NEFT / RTGS", keywords: ["neft", "rtgs", "imps", "transfer"] },
    { name: "Auto Credit", keywords: ["auto credit", "autocredit", "ecs", "nach", "ach"] },
    { name: "Credit Card", keywords: ["credit", "cc", "card", "amex", "visa", "mastercard"] },
    { name: "Debit Card", keywords: ["debit", "dc", "atm"] },
    { name: "Net Banking", keywords: ["netbank", "netbanking", "bank"] },
    { name: "Cash", keywords: ["cash", "notes"] },
    { name: "Wallet", keywords: ["wallet", "amazonpay", "simpl", "lazypay"] },
  ];

  const CURRENCIES = {
    INR: { symbol: "₹", locale: "en-IN" },
    USD: { symbol: "$", locale: "en-US" },
    EUR: { symbol: "€", locale: "de-DE" },
    GBP: { symbol: "£", locale: "en-GB" },
    JPY: { symbol: "¥", locale: "ja-JP" },
  };

  const LOCAL_STATE_KEY = "spendvibe_state_v1";
  const drive = new window.DriveSync();

  const defaultSettings = () => ({
    currency: "INR",
    dailyBudget: 1500,
    monthlyBudget: 40000,
    theme: "dark",
    driveFileName: "Daily_Expenses.xlsx",
    driveFolderName: "SpendVibe Expenses",
    autoSync: true,
    clearAfterSync: true,
  });

  const state = {
    expenses: [],
    openingBalances: {},
    deletedIds: [],
    settings: defaultSettings(),
    filters: {
      account: "All", // All | SBI | HDFC | Janata Sahakari
      type: "all",    // all | expense | income
      month: todayIso().slice(0, 7),
      category: "All",
      search: "",
      sort: "date-desc",
      date: "",
      trendRange: 14,
      donutType: "expense",
    },
    driveUiState: "disconnected",
    syncTimer: null,
    syncInFlight: false,
    lastAutoPullAt: 0,
    lastDiag: "",
    serverOnline: false,
  };

  const $ = (id) => document.getElementById(id);

  function todayIso() {
    const d = new Date();
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
  }

  function offsetDateIso(daysAgo) {
    const d = new Date();
    d.setDate(d.getDate() - daysAgo);
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
  }

  function uid() {
    return "tx-" + Date.now().toString(36) + "-" + Math.random().toString(36).slice(2, 7);
  }

  function normalizeAccount(raw) {
    const v = String(raw || "").toLowerCase();
    if (v.includes("hdfc")) return "HDFC";
    if (v.includes("janata") || v.includes("sahakari")) return "Janata Sahakari";
    return "SBI";
  }

  function normalizeType(raw, category = "") {
    const v = String(raw || "").toLowerCase();
    if (v === "income" || v === "credit" || v === "in") return "income";
    if (v === "expense" || v === "debit" || v === "out") return "expense";
    if (INCOME_CATEGORIES.some((c) => c.name === category)) return "income";
    return "expense";
  }

  function normalizeEntry(raw) {
    const category = raw.category || (raw.type === "income" ? "Other Income" : "Other");
    const type = normalizeType(raw.type, category);
    return {
      ...raw,
      type,
      account: normalizeAccount(raw.account),
      category,
      payment: raw.payment || (type === "income" ? "NEFT / RTGS" : "UPI"),
      amount: Math.round(Number(raw.amount || 0) * 100) / 100,
      notes: raw.notes || "",
      currency: raw.currency || state.settings.currency,
    };
  }

  function getBank(name) {
    return BANK_ACCOUNTS.find((b) => b.name === name) || BANK_ACCOUNTS[0];
  }

  function getCat(name) {
    return ALL_CATEGORIES.find((c) => c.name === name) || EXPENSE_CATEGORIES[EXPENSE_CATEGORIES.length - 1];
  }

  function fmtMoney(amount, opts = {}) {
    const cur = CURRENCIES[state.settings.currency] || CURRENCIES.INR;
    const num = Number(amount || 0);
    const showDecimals = opts.decimals ?? Math.abs(num - Math.round(num)) > 0.005;
    const absStr = new Intl.NumberFormat(cur.locale, {
      style: "currency",
      currency: state.settings.currency || "INR",
      minimumFractionDigits: showDecimals ? 2 : 0,
      maximumFractionDigits: showDecimals ? 2 : 0,
    }).format(Math.abs(num));
    if (opts.signed) {
      if (num > 0) return `+${absStr}`;
      if (num < 0) return `−${absStr}`;
    } else if (num < 0) {
      return `−${absStr}`;
    }
    return absStr;
  }

  function fmtDayLabel(iso) {
    if (iso === todayIso()) return "Today";
    if (iso === offsetDateIso(1)) return "Yesterday";
    const [y, m, d] = iso.split("-").map(Number);
    return new Date(y, m - 1, d).toLocaleDateString("en-IN", {
      weekday: "short",
      day: "numeric",
      month: "short",
      year: y !== new Date().getFullYear() ? "numeric" : undefined,
    });
  }

  function fmtMonthLabel(ym) {
    if (!ym) return "All months";
    const [y, m] = ym.split("-").map(Number);
    return new Date(y, m - 1, 1).toLocaleDateString("en-IN", { month: "short", year: "numeric" });
  }

  function escapeHtml(str) {
    return String(str ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function showToast(message, { type = "ok", actionLabel, onAction, timeout = 3600 } = {}) {
    const stack = $("toastStack");
    const el = document.createElement("div");
    el.className = `toast ${type}`;
    const text = document.createElement("span");
    text.textContent = message;
    el.appendChild(text);
    if (actionLabel && onAction) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.textContent = actionLabel;
      btn.addEventListener("click", () => {
        onAction();
        el.remove();
      });
      el.appendChild(btn);
    }
    stack.appendChild(el);
    setTimeout(() => el.remove(), timeout);
  }

  function normalizeOpeningBalances(raw) {
    const out = {};
    if (!raw || typeof raw !== "object") return out;
    for (const [m, bmap] of Object.entries(raw)) {
      const mk = String(m || "").trim().slice(0, 7);
      if (!/^\d{4}-\d{2}$/.test(mk) || !bmap || typeof bmap !== "object") continue;
      out[mk] = {
        SBI: Math.round((Number(bmap["SBI"]) || 0) * 100) / 100,
        HDFC: Math.round((Number(bmap["HDFC"]) || 0) * 100) / 100,
        "Janata Sahakari": Math.round((Number(bmap["Janata Sahakari"]) || 0) * 100) / 100,
      };
    }
    return out;
  }

  function prevMonthKey(ym) {
    if (!ym || !/^\d{4}-\d{2}$/.test(ym)) return "";
    const [y, m] = ym.split("-").map(Number);
    const d = new Date(y, m - 2, 1);
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}`;
  }

  function getOpeningFor(month, account) {
    const m = month || state.filters.month || todayIso().slice(0, 7);
    const bmap = state.openingBalances[m] || {};
    if (account === "All") {
      return (Number(bmap["SBI"]) || 0) + (Number(bmap["HDFC"]) || 0) + (Number(bmap["Janata Sahakari"]) || 0);
    }
    return Number(bmap[account]) || 0;
  }

  function getClosingFor(month, account) {
    const open = getOpeningFor(month, account);
    const items = state.expenses.filter(
      (e) => (e.date || "").startsWith(month) && (account === "All" || e.account === account)
    );
    const inc = items.filter((e) => e.type === "income").reduce((s, e) => s + Number(e.amount || 0), 0);
    const exp = items.filter((e) => e.type === "expense").reduce((s, e) => s + Number(e.amount || 0), 0);
    return Math.round((open + inc - exp) * 100) / 100;
  }

  /* Persistence */
  async function loadInitialState() {
    try {
      const res = await fetch("/api/state", { cache: "no-store" });
      if (res.ok) {
        const data = await res.json();
        state.serverOnline = true;
        state.settings = { ...defaultSettings(), ...(data.settings || {}) };
        state.openingBalances = normalizeOpeningBalances(data.openingBalances);
        state.deletedIds = Array.isArray(data.deletedIds) ? data.deletedIds : [];
        state.expenses = (Array.isArray(data.expenses) ? data.expenses : []).map(normalizeEntry);
        localStorage.setItem(LOCAL_STATE_KEY, JSON.stringify({ expenses: state.expenses, openingBalances: state.openingBalances, deletedIds: state.deletedIds, settings: state.settings }));
        return;
      }
    } catch {
      state.serverOnline = false;
    }

    try {
      const cached = JSON.parse(localStorage.getItem(LOCAL_STATE_KEY) || "null");
      if (cached) {
        state.settings = { ...defaultSettings(), ...(cached.settings || {}) };
        state.openingBalances = normalizeOpeningBalances(cached.openingBalances);
        state.deletedIds = Array.isArray(cached.deletedIds) ? cached.deletedIds : [];
        state.expenses = (Array.isArray(cached.expenses) ? cached.expenses : []).map(normalizeEntry);
      }
    } catch {
      // ignore
    }
  }

  function clearBrowserFinancialData() {
    // Keep only non-sensitive UI/Drive settings in browser storage;
    // wipe all expenses, opening balances, and deletion tombstones once Drive is in sync.
    try {
      const settingsOnly = { expenses: [], openingBalances: {}, deletedIds: [], settings: state.settings };
      localStorage.setItem(LOCAL_STATE_KEY, JSON.stringify(settingsOnly));
    } catch {
      // ignore
    }
    state.browserCacheCleared = true;
  }

  function persistState({ triggerSync = true, skipLocalData = false } = {}) {
    if (skipLocalData && state.settings.clearAfterSync && drive.isConnected()) {
      clearBrowserFinancialData();
    } else {
      state.browserCacheCleared = false;
      const payload = {
        expenses: state.expenses,
        openingBalances: state.openingBalances,
        deletedIds: state.deletedIds.slice(-300),
        settings: state.settings,
      };
      localStorage.setItem(LOCAL_STATE_KEY, JSON.stringify(payload));
      if (state.serverOnline) {
        fetch("/api/state", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(payload),
        }).catch(() => {});
      }
    }
    if (triggerSync && state.settings.autoSync && drive.isConnected()) {
      scheduleDriveSync();
    } else if (triggerSync && drive.isConfigured() && !drive.isConnected()) {
      setDriveUiState("pending", "Drive: Unsynced");
    }
  }

  function scheduleDriveSync() {
    clearTimeout(state.syncTimer);
    setDriveUiState("pending", "Drive: Queued");
    state.syncTimer = setTimeout(() => {
      pushToDrive({ silent: true });
    }, 1100);
  }

  /* Multi-sheet Client-Side .xlsx Builder (Summary + Opening Balances + SBI + HDFC + Janata Sahakari) */
  function buildXlsxBlobClientSide() {
    if (!window.XLSX) {
      throw new Error("Spreadsheet library did not load. Check your internet connection and reload.");
    }
    const XLSX = window.XLSX;
    const wb = XLSX.utils.book_new();
    const bankNames = BANK_ACCOUNTS.map((b) => b.name);

    const monthSet = new Set(Object.keys(state.openingBalances));
    for (const e of state.expenses) {
      if (e.date && /^\d{4}-\d{2}/.test(e.date)) monthSet.add(e.date.slice(0, 7));
    }
    if (monthSet.size === 0) monthSet.add(todayIso().slice(0, 7));
    const months = Array.from(monthSet).sort();
    const latestMonth = months[months.length - 1];

    // Sheet 2: Opening Balances
    const obAoa = [["Month", "SBI", "HDFC", "Janata Sahakari", "Total Opening"]];
    months.forEach((m, i) => {
      const r = i + 2;
      const bm = state.openingBalances[m] || {};
      const sbi = Number(bm["SBI"]) || 0;
      const hdfc = Number(bm["HDFC"]) || 0;
      const jsb = Number(bm["Janata Sahakari"]) || 0;
      obAoa.push([m, sbi, hdfc, jsb, { f: `SUM(B${r}:D${r})`, v: Math.round((sbi + hdfc + jsb) * 100) / 100 }]);
    });
    const wsOb = XLSX.utils.aoa_to_sheet(obAoa);
    wsOb["!cols"] = [{ wch: 14 }, { wch: 16 }, { wch: 16 }, { wch: 19 }, { wch: 17 }];
    wsOb["!autofilter"] = { ref: `A1:E${Math.max(1, months.length + 1)}` };
    const obLastRow = Math.max(1, months.length + 1);

    const bankStats = {};
    const bankSheets = {};

    for (const acc of bankNames) {
      const rows = state.expenses
        .filter((e) => normalizeAccount(e.account) === acc)
        .sort((a, b) => (a.date + (a.createdAt || "") + (a.id || "")).localeCompare(b.date + (b.createdAt || "") + (b.id || "")));

      const monthTx = {};
      for (const e of rows) {
        const mk = e.date && /^\d{4}-\d{2}/.test(e.date) ? e.date.slice(0, 7) : todayIso().slice(0, 7);
        (monthTx[mk] ||= []).push(e);
      }
      const obMonths = new Set(
        Object.keys(state.openingBalances).filter((m) => Math.abs(Number(state.openingBalances[m]?.[acc]) || 0) > 1e-9)
      );
      const sheetMonths = Array.from(new Set([...Object.keys(monthTx), ...obMonths])).sort();

      const aoa = [["Date", "Type", "Title", "Category", "Payment Method", "Income", "Expense", "Balance", "Currency", "Notes", "ID"]];
      let incTotal = 0;
      let expTotal = 0;
      let runningBal = 0;
      let excelRow = 2;
      let txCount = 0;

      for (const mk of sheetMonths) {
        if (obMonths.has(mk)) {
          runningBal = Math.round((Number(state.openingBalances[mk]?.[acc]) || 0) * 100) / 100;
          aoa.push([`${mk}-01`, "Opening", `Opening Balance (${mk})`, "Opening Balance", "", "", "", runningBal, state.settings.currency, `Starting balance for ${mk}`, ""]);
          excelRow += 1;
        }
        for (const e of monthTx[mk] || []) {
          const isInc = e.type === "income";
          const amt = Number(e.amount || 0);
          if (isInc) incTotal += amt;
          else expTotal += amt;
          runningBal = Math.round((runningBal + (isInc ? amt : -amt)) * 100) / 100;
          txCount += 1;
          const balFormula = excelRow === 2 ? `F${excelRow}-G${excelRow}` : `H${excelRow - 1}+F${excelRow}-G${excelRow}`;
          aoa.push([
            e.date || "",
            isInc ? "Income" : "Expense",
            e.title || "",
            e.category || (isInc ? "Other Income" : "Other"),
            e.payment || "UPI",
            isInc ? amt : "",
            isInc ? "" : amt,
            { f: balFormula, v: runningBal },
            e.currency || state.settings.currency,
            e.notes || "",
            e.id || "",
          ]);
          excelRow += 1;
        }
      }

      const ws = XLSX.utils.aoa_to_sheet(aoa);
      ws["!cols"] = [{ wch: 13 }, { wch: 11 }, { wch: 28 }, { wch: 19 }, { wch: 16 }, { wch: 14 }, { wch: 14 }, { wch: 15 }, { wch: 9 }, { wch: 28 }, { wch: 22 }];
      const lr = Math.max(1, excelRow - 1);
      if (lr >= 2) {
        XLSX.utils.sheet_add_aoa(
          ws,
          [[
            "TOTAL",
            acc,
            `${txCount} transactions`,
            "",
            "",
            { f: `SUM(F2:F${lr})`, v: Math.round(incTotal * 100) / 100 },
            { f: `SUM(G2:G${lr})`, v: Math.round(expTotal * 100) / 100 },
            { f: `H${lr}`, v: runningBal },
            state.settings.currency,
            `Current Balance: ${runningBal.toFixed(2)}`,
            "",
          ]],
          { origin: `A${lr + 1}` }
        );
        ws["!autofilter"] = { ref: `A1:K${lr}` };
      }
      bankSheets[acc] = ws;
      bankStats[acc] = { count: txCount, lastRow: lr, incTotal, expTotal, runningBal };
    }

    // Sheet 1: Summary (Latest Month Closing Balance + All-Time Bank Totals + Categories)
    const sumAoa = [
      [`Monthly Balance Summary (${latestMonth})`],
      [],
      ["Bank Account", "Opening Balance", "Month Income", "Month Expense", "Closing Balance"],
    ];
    let mOpenTot = 0, mIncTot = 0, mExpTot = 0;
    bankNames.forEach((acc, i) => {
      const r = 4 + i;
      const openVal = getOpeningFor(latestMonth, acc);
      const mItems = state.expenses.filter((e) => e.account === acc && (e.date || "").startsWith(latestMonth));
      const mInc = mItems.filter((e) => e.type === "income").reduce((s, e) => s + Number(e.amount || 0), 0);
      const mExp = mItems.filter((e) => e.type === "expense").reduce((s, e) => s + Number(e.amount || 0), 0);
      mOpenTot += openVal; mIncTot += mInc; mExpTot += mExp;
      const obCol = ["B", "C", "D"][i];
      sumAoa.push([
        acc,
        { f: `SUMIF('Opening Balances'!$A$2:$A$${obLastRow},"${latestMonth}",'Opening Balances'!$${obCol}$2:$${obCol}$${obLastRow})`, v: openVal },
        Math.round(mInc * 100) / 100,
        Math.round(mExp * 100) / 100,
        { f: `B${r}+C${r}-D${r}`, v: Math.round((openVal + mInc - mExp) * 100) / 100 },
      ]);
    });
    const mTotR = 4 + bankNames.length;
    sumAoa.push([
      `TOTAL (${latestMonth})`,
      { f: `SUM(B4:B${mTotR - 1})`, v: Math.round(mOpenTot * 100) / 100 },
      { f: `SUM(C4:C${mTotR - 1})`, v: Math.round(mIncTot * 100) / 100 },
      { f: `SUM(D4:D${mTotR - 1})`, v: Math.round(mExpTot * 100) / 100 },
      { f: `B${mTotR}+C${mTotR}-D${mTotR}`, v: Math.round((mOpenTot + mIncTot - mExpTot) * 100) / 100 },
    ]);

    sumAoa.push([]);
    sumAoa.push(["All-Time Bank Totals"]);
    const allHdrRow = mTotR + 3;
    sumAoa.push(["Bank Account", "Transactions", "Total Income", "Total Expense", "Net Cashflow"]);
    let grandCount = 0, grandInc = 0, grandExp = 0;
    bankNames.forEach((acc, i) => {
      const r = allHdrRow + 1 + i;
      const st = bankStats[acc];
      grandCount += st.count; grandInc += st.incTotal; grandExp += st.expTotal;
      const ref = acc.includes(" ") ? `'${acc}'` : acc;
      if (st.count > 0) {
        sumAoa.push([
          acc,
          { f: `COUNTIF(${ref}!B2:B${st.lastRow},"Income")+COUNTIF(${ref}!B2:B${st.lastRow},"Expense")`, v: st.count },
          { f: `SUM(${ref}!F2:F${st.lastRow})`, v: Math.round(st.incTotal * 100) / 100 },
          { f: `SUM(${ref}!G2:G${st.lastRow})`, v: Math.round(st.expTotal * 100) / 100 },
          { f: `C${r}-D${r}`, v: Math.round((st.incTotal - st.expTotal) * 100) / 100 },
        ]);
      } else {
        sumAoa.push([acc, 0, 0, 0, { f: `C${r}-D${r}`, v: 0 }]);
      }
    });
    const aTotR = allHdrRow + 1 + bankNames.length;
    sumAoa.push([
      "ALL BANKS TOTAL",
      { f: `SUM(B${allHdrRow + 1}:B${aTotR - 1})`, v: grandCount },
      { f: `SUM(C${allHdrRow + 1}:C${aTotR - 1})`, v: Math.round(grandInc * 100) / 100 },
      { f: `SUM(D${allHdrRow + 1}:D${aTotR - 1})`, v: Math.round(grandExp * 100) / 100 },
      { f: `C${aTotR}-D${aTotR}`, v: Math.round((grandInc - grandExp) * 100) / 100 },
    ]);

    sumAoa.push([]);
    sumAoa.push(["Category Breakdown (All Banks)"]);
    sumAoa.push(["Category", "Type", "Transactions", "Total Amount"]);
    const catMap = new Map();
    for (const e of state.expenses) {
      const k = `${e.type}::${e.category}`;
      const cur = catMap.get(k) || { type: e.type, category: e.category, count: 0, total: 0 };
      cur.count += 1; cur.total += Number(e.amount || 0);
      catMap.set(k, cur);
    }
    Array.from(catMap.values())
      .sort((a, b) => (a.type === b.type ? b.total - a.total : a.type === "income" ? -1 : 1))
      .forEach((row) => {
        sumAoa.push([row.category, row.type === "income" ? "Income" : "Expense", row.count, Math.round(row.total * 100) / 100]);
      });

    const wsSum = XLSX.utils.aoa_to_sheet(sumAoa);
    wsSum["!cols"] = [{ wch: 24 }, { wch: 17 }, { wch: 17 }, { wch: 17 }, { wch: 18 }];

    XLSX.utils.book_append_sheet(wb, wsSum, "Summary");
    XLSX.utils.book_append_sheet(wb, wsOb, "Opening Balances");
    for (const acc of bankNames) {
      XLSX.utils.book_append_sheet(wb, bankSheets[acc], acc);
    }

    const out = XLSX.write(wb, { bookType: "xlsx", type: "array" });
    return new Blob([out], {
      type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    });
  }

  function parseMoneyValue(raw) {
    if (typeof raw === "number" && Number.isFinite(raw)) return raw;
    let s = String(raw ?? "").trim();
    if (!s) return 0;
    // Remove currency labels like "Rs.", "INR", "₹", "$", commas, spaces
    s = s.replace(/(?:^|\s)rs\.?\s*/gi, " ").replace(/\b(inr|usd|eur|gbp|jpy)\b/gi, "").replace(/[^0-9.\-]/g, "");
    // Guard against stray leading dot left behind after prefix stripping
    const firstDot = s.indexOf(".");
    if (firstDot !== -1 && s.lastIndexOf(".") !== firstDot) {
      const parts = s.split(".");
      s = parts.slice(0, -1).join("") + "." + parts[parts.length - 1];
    }
    const n = parseFloat(s);
    return Number.isFinite(n) ? n : 0;
  }

  function parseFlexDate(raw) {
    if (raw instanceof Date && !Number.isNaN(raw.getTime())) {
      return `${raw.getFullYear()}-${String(raw.getMonth() + 1).padStart(2, "0")}-${String(raw.getDate()).padStart(2, "0")}`;
    }
    const s = String(raw ?? "").trim();
    if (/^\d+(\.\d+)?$/.test(s)) {
      const serial = Math.floor(parseFloat(s));
      if (serial > 1 && serial < 100000) {
        const d = new Date(Date.UTC(1899, 11, 30) + serial * 86400000);
        return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}-${String(d.getUTCDate()).padStart(2, "0")}`;
      }
    }
    const iso = s.match(/^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})/);
    if (iso) {
      return `${iso[1]}-${iso[2].padStart(2, "0")}-${iso[3].padStart(2, "0")}`;
    }
    const dmy = s.match(/^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$/);
    if (dmy) {
      const p1 = Number(dmy[1]), p2 = Number(dmy[2]);
      const day = p2 > 12 ? p2 : p1;
      const mon = p2 > 12 ? p1 : p2;
      return `${dmy[3]}-${String(mon).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
    }
    return todayIso();
  }

  async function waitForXlsx(timeoutMs = 6000) {
    if (window.XLSX) return window.XLSX;
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      await new Promise((r) => setTimeout(r, 120));
      if (window.XLSX) return window.XLSX;
    }
    throw new Error("Spreadsheet library (SheetJS) did not load. Check your internet connection and hard-refresh.");
  }

  function findHeaderRowIndex(aoa) {
    const limit = Math.min(aoa.length, 10);
    for (let r = 0; r < limit; r++) {
      const cells = (aoa[r] || []).map((v) => String(v ?? "").trim().toLowerCase());
      const hasDate = cells.some((c) => c === "date" || c === "day" || c === "transaction date");
      const hasMoney = cells.some((c) => ["income", "expense", "amount", "debit", "credit", "cost", "price"].includes(c));
      if (hasDate && hasMoney) return r;
    }
    return 0;
  }

  function parseXlsxBufferClientSide(buffer) {
    if (!window.XLSX) {
      throw new Error("Spreadsheet library did not load. Check your internet connection and reload.");
    }
    const XLSX = window.XLSX;
    const wb = XLSX.read(buffer, { type: "array", cellDates: true });

    const openingBalances = {};
    const obName = wb.SheetNames.find((n) => n.trim().toLowerCase() === "opening balances");
    if (obName) {
      const obAoa = XLSX.utils.sheet_to_json(wb.Sheets[obName], { header: 1, defval: "" });
      if (obAoa.length >= 2) {
        const hdr = obAoa[0].map((v) => String(v ?? "").trim().toLowerCase());
        const idxM = hdr.indexOf("month") >= 0 ? hdr.indexOf("month") : 0;
        const idxS = hdr.indexOf("sbi") >= 0 ? hdr.indexOf("sbi") : 1;
        const idxH = hdr.indexOf("hdfc") >= 0 ? hdr.indexOf("hdfc") : 2;
        const idxJ = hdr.findIndex((h) => h.includes("janata") || h.includes("sahakari"));
        for (let i = 1; i < obAoa.length; i++) {
          const r = obAoa[i] || [];
          const m = String(r[idxM] ?? "").trim().slice(0, 7);
          if (/^\d{4}-\d{2}$/.test(m)) {
            openingBalances[m] = {
              SBI: Math.round(parseMoneyValue(r[idxS]) * 100) / 100,
              HDFC: Math.round(parseMoneyValue(r[idxH]) * 100) / 100,
              "Janata Sahakari": Math.round(parseMoneyValue(r[idxJ >= 0 ? idxJ : 3]) * 100) / 100,
            };
          }
        }
      }
    }

    const bankLower = new Set(["sbi", "hdfc", "janata sahakari"]);
    const bankSheetNames = wb.SheetNames.filter((n) => bankLower.has(n.trim().toLowerCase()));
    const targetNames = bankSheetNames.length
      ? bankSheetNames
      : wb.SheetNames.filter((n) => !n.toLowerCase().includes("summary") && n.trim().toLowerCase() !== "opening balances");

    const parsed = [];
    const sheetStats = [];
    for (const sheetName of targetNames) {
      const ws = wb.Sheets[sheetName];
      const aoa = XLSX.utils.sheet_to_json(ws, { header: 1, defval: "" });
      if (!aoa.length) {
        sheetStats.push(`${sheetName}:0`);
        continue;
      }
      const hdrIdx = findHeaderRowIndex(aoa);
      const headers = (aoa[hdrIdx] || []).map((v) => String(v ?? "").trim().toLowerCase());
      const defaultAcc = normalizeAccount(sheetName);
      let sheetCount = 0;

      for (let i = hdrIdx + 1; i < aoa.length; i++) {
        const arr = aoa[i] || [];
        const norm = {};
        headers.forEach((h, cIdx) => {
          if (h) norm[h] = arr[cIdx] ?? "";
        });

        const rawDate = norm["date"] ?? norm["day"] ?? norm["transaction date"] ?? "";
        const firstCell = String(arr[0] ?? "").trim().toUpperCase();
        if (String(rawDate).trim().toUpperCase() === "TOTAL" || firstCell === "TOTAL") continue;
        const typeStr = String(norm["type"] ?? norm["txn type"] ?? "").trim().toLowerCase();
        if (typeStr === "opening" || typeStr === "opening balance") continue;

        const hasSplit = "income" in norm || "expense" in norm || "credit" in norm || "debit" in norm;
        let type = "expense";
        let amount = 0;
        const categoryRaw = String(norm["category"] ?? "").trim();

        if (hasSplit) {
          const inc = parseMoneyValue(norm["income"] ?? norm["credit"]);
          const exp = parseMoneyValue(norm["expense"] ?? norm["debit"]);
          if (inc > 0 && exp <= 0) {
            type = "income";
            amount = inc;
          } else if (exp > 0) {
            type = "expense";
            amount = exp;
          } else {
            continue;
          }
        } else {
          amount = parseMoneyValue(norm["amount"] ?? norm["cost"] ?? norm["price"] ?? norm["value"]);
          if (amount <= 0) continue;
          type = normalizeType(typeStr, categoryRaw);
        }

        const dateIso = parseFlexDate(rawDate);
        const category = categoryRaw || (type === "income" ? "Other Income" : "Other");
        const title = String(norm["title"] ?? norm["description"] ?? norm["item"] ?? norm["particulars"] ?? "").trim();
        const account = normalizeAccount(norm["account"] || norm["bank"] || defaultAcc);
        parsed.push({
          id: String(norm["id"] || `imp-${account.slice(0, 3).toLowerCase()}-${dateIso}-${i + 1}-${Math.round(amount * 100)}`),
          type,
          account,
          date: dateIso,
          title: title || category,
          category,
          payment: String(norm["payment method"] ?? norm["payment"] ?? norm["mode"] ?? (type === "income" ? "NEFT / RTGS" : "UPI")).trim() || "UPI",
          amount: Math.round(amount * 100) / 100,
          currency: String(norm["currency"] || state.settings.currency).trim() || "INR",
          notes: String(norm["notes"] ?? norm["note"] ?? norm["remarks"] ?? "").trim(),
          createdAt: `${dateIso}T12:00:00.000Z`,
        });
        sheetCount += 1;
      }
      sheetStats.push(`${sheetName}:${sheetCount}`);
    }
    return {
      expenses: parsed,
      openingBalances,
      diag: `Tabs: [${wb.SheetNames.join(", ")}] | Parsed: ${parsed.length} (${sheetStats.join(", ")}) | OB months: ${Object.keys(openingBalances).length}`,
    };
  }

  async function buildXlsxBlob() {
    if (state.serverOnline) {
      const res = await fetch("/api/xlsx", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          expenses: state.expenses,
          openingBalances: state.openingBalances,
          currency: state.settings.currency,
          fileName: state.settings.driveFileName,
        }),
      });
      if (!res.ok) throw new Error("Server failed to generate .xlsx workbook.");
      return res.blob();
    }
    return buildXlsxBlobClientSide();
  }

  async function downloadXlsx() {
    try {
      const blob = await buildXlsxBlob();
      const name = state.settings.driveFileName?.toLowerCase().endsWith(".xlsx")
        ? state.settings.driveFileName
        : `${state.settings.driveFileName || "Daily_Expenses"}.xlsx`;
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = name;
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      showToast(`Exported ${name} (5 sheets with Opening Balances)`);
    } catch (err) {
      showToast(err.message || "Could not export .xlsx", { type: "err" });
    }
  }

  async function parseIncomingBuffer(buffer) {
    let incoming = [];
    let incomingOb = {};
    let diag = "";
    if (state.serverOnline) {
      const res = await fetch("/api/import-xlsx", {
        method: "POST",
        headers: { "Content-Type": "application/octet-stream" },
        body: buffer,
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || "Import failed");
      incoming = (Array.isArray(data.expenses) ? data.expenses : []).map(normalizeEntry);
      incomingOb = normalizeOpeningBalances(data.openingBalances);
      diag = `Server parsed ${incoming.length} rows | OB months: ${Object.keys(incomingOb).length}`;
    } else {
      await waitForXlsx();
      const parsed = parseXlsxBufferClientSide(buffer);
      incoming = parsed.expenses.map(normalizeEntry);
      incomingOb = normalizeOpeningBalances(parsed.openingBalances);
      diag = parsed.diag || "";
    }
    return { incoming, incomingOb, diag };
  }

  function mergeRemoteData(incoming, incomingOb, { respectDeletes = true, preferRemote = false } = {}) {
    const deletedSet = respectDeletes ? new Set(state.deletedIds) : new Set();
    const byId = new Map(state.expenses.map((e) => [e.id, e]));
    let addedFromRemote = 0;
    let updatedFromRemote = 0;
    for (const item of incoming) {
      if (deletedSet.has(item.id)) continue;
      if (!byId.has(item.id)) {
        byId.set(item.id, item);
        addedFromRemote++;
      } else {
        const local = byId.get(item.id);
        const changed =
          local.amount !== item.amount ||
          local.title !== item.title ||
          local.category !== item.category ||
          local.account !== item.account ||
          local.type !== item.type ||
          local.date !== item.date ||
          local.payment !== item.payment ||
          local.notes !== item.notes;
        if (!changed) continue;
        if (preferRemote) {
          byId.set(item.id, item);
          updatedFromRemote++;
        } else {
          const lTime = String(local.updatedAt || local.createdAt || "");
          const rTime = String(item.updatedAt || item.createdAt || "");
          if (rTime > lTime) {
            byId.set(item.id, item);
            updatedFromRemote++;
          }
        }
      }
    }
    state.expenses = Array.from(byId.values());

    // Merge opening balances (remote wins on preferRemote for non-zero values)
    for (const [m, bmap] of Object.entries(incomingOb || {})) {
      if (!state.openingBalances[m]) {
        state.openingBalances[m] = bmap;
      } else {
        for (const acc of ["SBI", "HDFC", "Janata Sahakari"]) {
          if (preferRemote && (bmap[acc] !== undefined)) {
            if (bmap[acc] !== 0 || !state.openingBalances[m][acc]) {
              state.openingBalances[m][acc] = bmap[acc];
            }
          } else if (!state.openingBalances[m][acc] && bmap[acc]) {
            state.openingBalances[m][acc] = bmap[acc];
          }
        }
      }
    }
    return addedFromRemote + updatedFromRemote;
  }

  async function importXlsxBuffer(buffer, sourceLabel = "file") {
    const { incoming, incomingOb } = await parseIncomingBuffer(buffer);
    const added = mergeRemoteData(incoming, incomingOb, { respectDeletes: false });
    persistState({ triggerSync: false });
    renderAll();
    const obCount = Object.keys(incomingOb).length;
    showToast(`Imported ${incoming.length} rows (${added} new)${obCount ? ` + ${obCount} opening balance month(s)` : ""} from ${sourceLabel}`);
  }

  /* Google Drive UI & Actions */
  function setDriveUiState(mode, pillText) {
    state.driveUiState = mode;
    $("driveStatusBtn").dataset.state = mode;
    $("driveBanner").dataset.state = mode;
    $("driveStatusText").textContent = pillText;

    const connected = drive.isConnected();
    $("drivePushBtn").disabled = !connected;
    $("drivePullBtn").disabled = !connected;
    $("driveDisconnectBtn").classList.toggle("hidden", !connected && !drive.fileId);
    $("driveConnectBtn").textContent = connected ? "Reconnect Drive" : "Connect Google Drive";
    $("refreshDriveBtn")?.classList.toggle("hidden", !drive.isConfigured() || !drive.fileId);
    $("refreshDriveBtn")?.classList.toggle("spinning", mode === "syncing");

    const openLink = $("openInDriveLink");
    const shareLink = drive.getShareableLink();
    if (shareLink) {
      openLink.href = shareLink;
      openLink.classList.remove("hidden");
    } else {
      openLink.classList.add("hidden");
    }
    const linkInput = $("driveFileLink");
    if (linkInput && document.activeElement !== linkInput && shareLink && !linkInput.value) {
      linkInput.value = shareLink;
    }

    const titleEl = $("driveBannerTitle");
    const metaEl = $("driveBannerMeta");
    const diagEl = $("driveDiagBox");
    if (diagEl) {
      if (state.lastDiag) {
        diagEl.textContent = state.lastDiag;
        diagEl.classList.remove("hidden");
      } else {
        diagEl.classList.add("hidden");
      }
    }
    if (mode === "synced") {
      titleEl.textContent = drive.accountEmail ? `Synced with ${drive.accountEmail}` : "Connected to Google Drive";
      const when = drive.lastSyncedAt ? new Date(drive.lastSyncedAt).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }) : "just now";
      const minsLeft = Math.max(0, Math.round((drive.tokenExpiry - Date.now()) / 60000));
      const clearedNote = state.browserCacheCleared ? " • Browser storage cleared" : "";
      metaEl.textContent = `${state.settings.driveFolderName} / ${state.settings.driveFileName} • Synced ${when} • Session ~${minsLeft}m left${clearedNote}`;
    } else if (mode === "syncing") {
      titleEl.textContent = "Syncing 5-sheet workbook to Google Drive…";
      metaEl.textContent = `Uploading ${state.settings.driveFileName}`;
    } else if (mode === "error") {
      titleEl.textContent = "Google Drive sync needs attention";
      metaEl.textContent = "Check your connection or click Reconnect Drive.";
    } else if (drive.isConfigured() && drive.lastSyncedAt) {
      titleEl.textContent = "Session expired (~1 hr Google limit) — tap Reconnect";
      metaEl.textContent = `Last synced ${new Date(drive.lastSyncedAt).toLocaleString()} • 1-tap reconnect keeps your sheet linked`;
    } else {
      titleEl.textContent = "Not connected to Google Drive";
      metaEl.textContent = "Transactions are safely saved locally. Connect Google Drive to auto-sync your .xlsx workbook.";
    }
  }

  function hydrateDriveStatus() {
    if (drive.isConnected()) setDriveUiState("synced", "Drive: Synced");
    else if (drive.isConfigured() && drive.fileId) setDriveUiState("pending", "Drive: Reconnect");
    else setDriveUiState("disconnected", "Drive: Setup");
  }

  async function quickReconnectAndPull() {
    try {
      await drive.requestToken({ interactive: true });
      await pushToDrive({ silent: false, pullOnly: true });
    } catch (err) {
      setDriveUiState("pending", "Drive: Reconnect");
      showToast(err.message || "Could not reconnect Drive", { type: "err", timeout: 4500 });
    }
  }

  async function quickReconnectAndPush() {
    try {
      await drive.requestToken({ interactive: true });
      await pushToDrive({ silent: false });
    } catch (err) {
      setDriveUiState("pending", "Drive: Reconnect");
      showToast(err.message || "Could not reconnect Drive", { type: "err", timeout: 4500 });
    }
  }

  // Safe 2-way merge sync: always pull remote Drive sheet & merge before pushing back,
  // so entries added on mobile never get overwritten by desktop (and vice versa).
  async function pushToDrive({ silent = false, pullOnly = false } = {}) {
    if (state.syncInFlight) return;
    state.syncInFlight = true;
    try {
      setDriveUiState("syncing", pullOnly ? "Drive: Pulling…" : "Drive: Syncing…");
      let mergedChanges = 0;
      try {
        const buf = await drive.downloadXlsx(state.settings.driveFileName, state.settings.driveFolderName);
        const { incoming, incomingOb, diag } = await parseIncomingBuffer(buf);
        state.lastDiag = `Last pull (${new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}): ${diag}`;
        mergedChanges = mergeRemoteData(incoming, incomingOb, {
          respectDeletes: true,
          preferRemote: pullOnly,
        });
        // If current selected month has no entries but other months do, auto-jump to latest month with data
        if (state.filters.month && state.expenses.length > 0 && !state.expenses.some((e) => (e.date || "").startsWith(state.filters.month))) {
          const latest = state.expenses.map((e) => (e.date || "").slice(0, 7)).filter((m) => /^\d{4}-\d{2}$/.test(m)).sort().pop();
          if (latest) {
            state.filters.month = latest;
            $("monthFilter").value = latest;
          }
        }
        persistState({ triggerSync: false, skipLocalData: pullOnly });
        renderAll();
      } catch (pullErr) {
        state.lastDiag = `Pull error: ${pullErr?.message || pullErr}`;
        if (
          pullErr?.code === "TOKEN_EXPIRED" ||
          pullErr?.code === "WRONG_FILE_TYPE" ||
          pullErr?.code === "FILE_ACCESS_DENIED"
        ) {
          throw pullErr;
        }
        // FILE_NOT_FOUND is expected the very first time we create the sheet
        if (pullErr?.code !== "FILE_NOT_FOUND" && pullOnly) throw pullErr;
      }

      if (!pullOnly) {
        if (!state.serverOnline) await waitForXlsx();
        const blob = await buildXlsxBlob();
        await drive.uploadXlsx(blob, state.settings.driveFileName, state.settings.driveFolderName);
        state.deletedIds = [];
        persistState({ triggerSync: false, skipLocalData: true });
      }
      state.lastAutoPullAt = Date.now();
      setDriveUiState("synced", "Drive: Synced");
      if (!silent) {
        const cacheMsg = state.settings.clearAfterSync ? " • browser memory cleared" : "";
        const bankBreakdown = BANK_ACCOUNTS.map((b) => {
          const n = state.expenses.filter((e) => e.account === b.name).length;
          return n > 0 ? `${b.name}: ${n}` : "";
        }).filter(Boolean).join(", ");
        const totalMsg = bankBreakdown ? ` [${bankBreakdown}]` : "";
        const note = mergedChanges > 0 ? ` (${mergedChanges} updated)` : " (up to date)";
        showToast(`${pullOnly ? "Pulled" : "Synced"} ${state.expenses.length} rows${totalMsg}${note}${cacheMsg}`, { timeout: 5200 });
      } else if (mergedChanges > 0) {
        showToast(`Pulled ${mergedChanges} update${mergedChanges === 1 ? "" : "s"} from Google Drive`);
      }
    } catch (err) {
      if (err?.code === "TOKEN_EXPIRED") {
        setDriveUiState("pending", "Drive: Reconnect");
        showToast("Drive session expired (~1 hr limit)", {
          type: "ok",
          actionLabel: pullOnly ? "Reconnect & Pull" : "Reconnect",
          timeout: 6500,
          onAction: pullOnly ? quickReconnectAndPull : quickReconnectAndPush,
        });
        return;
      }
      state.lastDiag = `Sync error: ${err?.message || err}`;
      setDriveUiState("error", "Drive: Error");
      showToast(err.message || "Google Drive sync failed", { type: "err", timeout: 5200 });
    } finally {
      state.syncInFlight = false;
    }
  }

  async function pullFromDrive() {
    await pushToDrive({ silent: false, pullOnly: true });
  }

  /* Quick Add Smart Parser (Expense + Income + Bank detection!) */
  function parseQuickText(input) {
    const raw = (input || "").trim();
    if (!raw) return null;

    const amtMatch = raw.match(/([+-]?)\s*(?:₹|\$|€|£|rs\.?|inr)?\s*(\d[\d,]*(?:\.\d{1,2})?)/i);
    if (!amtMatch) return null;
    const explicitPlus = amtMatch[1] === "+";
    const amount = parseFloat(amtMatch[2].replace(/,/g, ""));
    if (!Number.isFinite(amount) || amount <= 0) return null;

    let remainder = (raw.slice(0, amtMatch.index) + " " + raw.slice(amtMatch.index + amtMatch[0].length)).trim();

    // Detect date
    let date = todayIso();
    if (/\byesterday\b|\byest\b/i.test(remainder)) {
      date = offsetDateIso(1);
      remainder = remainder.replace(/\byesterday\b|\byest\b/gi, "").trim();
    } else if (/\btoday\b/i.test(remainder)) {
      remainder = remainder.replace(/\btoday\b/gi, "").trim();
    }

    // Detect bank account (default to active tab if specific bank is selected, else SBI)
    let account = state.filters.account !== "All" ? state.filters.account : "SBI";
    for (const b of BANK_ACCOUNTS) {
      const hit = b.keywords.find((kw) => new RegExp(`\\b${kw}\\b`, "i").test(remainder));
      if (hit) {
        account = b.name;
        remainder = remainder.replace(new RegExp(`\\b${hit}\\b`, "gi"), "").trim();
        break;
      }
    }

    // Detect payment method
    let payment = "";
    for (const p of PAYMENTS) {
      const hit = p.keywords.find((kw) => new RegExp(`\\b${kw}\\b`, "i").test(remainder));
      if (hit) {
        payment = p.name;
        remainder = remainder.replace(new RegExp(`\\b${hit}\\b`, "gi"), "").trim();
        break;
      }
    }

    // Detect Income category first
    const checkLower = remainder.toLowerCase();
    let type = explicitPlus ? "income" : "expense";
    let category = "";
    for (const c of INCOME_CATEGORIES) {
      if (c.keywords.some((kw) => checkLower.includes(kw))) {
        type = "income";
        category = c.name;
        break;
      }
    }
    if (!category) {
      if (type === "income") {
        category = "Other Income";
      } else {
        for (const c of EXPENSE_CATEGORIES) {
          if (c.keywords.some((kw) => checkLower.includes(kw))) {
            category = c.name;
            break;
          }
        }
        category = category || "Other";
      }
    }

    if (!payment) payment = type === "income" ? "Auto Credit" : "UPI";
    const title = remainder.replace(/\s+/g, " ").trim().replace(/^[-,:]+|[-,:]+$/g, "");
    const prettyTitle = title ? title.charAt(0).toUpperCase() + title.slice(1) : category;

    return {
      type,
      account,
      amount: Math.round(amount * 100) / 100,
      title: prettyTitle,
      category,
      payment,
      date,
    };
  }

  /* Filtering helpers */
  function getMonthItems() {
    const m = state.filters.month;
    return m ? state.expenses.filter((e) => (e.date || "").startsWith(m)) : state.expenses.slice();
  }

  function getScopedItems() {
    let list = getMonthItems();
    if (state.filters.account !== "All") {
      list = list.filter((e) => e.account === state.filters.account);
    }
    return list;
  }

  function getFilteredItems() {
    let list = getScopedItems();
    if (state.filters.type !== "all") {
      list = list.filter((e) => e.type === state.filters.type);
    }
    if (state.filters.date) {
      list = list.filter((e) => e.date === state.filters.date);
    }
    if (state.filters.category !== "All") {
      list = list.filter((e) => e.category === state.filters.category);
    }
    if (state.filters.search) {
      const q = state.filters.search.toLowerCase();
      list = list.filter(
        (e) =>
          (e.title || "").toLowerCase().includes(q) ||
          (e.category || "").toLowerCase().includes(q) ||
          (e.account || "").toLowerCase().includes(q) ||
          (e.payment || "").toLowerCase().includes(q) ||
          (e.notes || "").toLowerCase().includes(q)
      );
    }
    const sort = state.filters.sort;
    list.sort((a, b) => {
      if (sort === "date-asc") return (a.date + a.createdAt).localeCompare(b.date + b.createdAt);
      if (sort === "amount-desc") return Number(b.amount) - Number(a.amount);
      if (sort === "amount-asc") return Number(a.amount) - Number(b.amount);
      return (b.date + (b.createdAt || "")).localeCompare(a.date + (a.createdAt || ""));
    });
    return list;
  }

  /* Rendering */
  function renderTheme() {
    document.documentElement.setAttribute("data-theme", state.settings.theme || "dark");
    const isLight = state.settings.theme === "light";
    $("themeIconSun").classList.toggle("hidden", isLight);
    $("themeIconMoon").classList.toggle("hidden", !isLight);
  }

  function renderOpeningStrip() {
    const m = state.filters.month || todayIso().slice(0, 7);
    const sbi = getOpeningFor(m, "SBI");
    const hdfc = getOpeningFor(m, "HDFC");
    const jsb = getOpeningFor(m, "Janata Sahakari");
    const total = sbi + hdfc + jsb;
    $("openingStripMonth").textContent = `Opening Balance (${fmtMonthLabel(m)})`;
    $("openingStripTotal").textContent = fmtMoney(total, { decimals: false });
    $("openingStripBreakdown").textContent = `SBI: ${fmtMoney(sbi, { decimals: false })} · HDFC: ${fmtMoney(hdfc, { decimals: false })} · Janata Sahakari: ${fmtMoney(jsb, { decimals: false })}`;
  }

  function renderBankTabs() {
    const wrap = $("bankTabs");
    const m = state.filters.month || todayIso().slice(0, 7);
    const monthItems = getMonthItems();
    const tabs = [
      { name: "All", label: "All Banks", color: "#10b981" },
      ...BANK_ACCOUNTS.map((b) => ({ name: b.name, label: b.name, color: b.color })),
    ];

    wrap.innerHTML = tabs
      .map((t) => {
        const subset = t.name === "All" ? monthItems : monthItems.filter((e) => e.account === t.name);
        const openVal = getOpeningFor(m, t.name);
        const inc = subset.filter((e) => e.type === "income").reduce((s, e) => s + Number(e.amount || 0), 0);
        const exp = subset.filter((e) => e.type === "expense").reduce((s, e) => s + Number(e.amount || 0), 0);
        const closing = openVal + inc - exp;
        const active = state.filters.account === t.name ? "active" : "";
        return `
          <button type="button" class="bank-tab ${active}" data-bank="${escapeHtml(t.name)}" style="--bank-color:${t.color}">
            <div class="bank-tab-top">
              <span class="bank-tab-name"><span class="bank-dot"></span>${escapeHtml(t.label)}</span>
              <span class="bank-tab-count">${subset.length} tx</span>
            </div>
            <div class="bank-tab-net tabular ${closing > 0 ? "income-text" : closing < 0 ? "expense-text" : ""}">${escapeHtml(fmtMoney(closing, { decimals: false }))}</div>
            <div class="bank-tab-sub tabular">Open: ${escapeHtml(fmtMoney(openVal, { decimals: false }))} &middot; In: ${escapeHtml(fmtMoney(inc, { decimals: false }))} &middot; Out: ${escapeHtml(fmtMoney(exp, { decimals: false }))}</div>
          </button>
        `;
      })
      .join("");

    wrap.querySelectorAll(".bank-tab").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.filters.account = btn.dataset.bank;
        renderAll();
      });
    });
  }

  function renderKpis() {
    const m = state.filters.month || todayIso().slice(0, 7);
    const scoped = getScopedItems();
    const incItems = scoped.filter((e) => e.type === "income");
    const expItems = scoped.filter((e) => e.type === "expense");
    const openVal = getOpeningFor(m, state.filters.account);
    const totalInc = incItems.reduce((s, e) => s + Number(e.amount || 0), 0);
    const totalExp = expItems.reduce((s, e) => s + Number(e.amount || 0), 0);
    const net = totalInc - totalExp;
    const closing = openVal + net;
    const scopeLabel = state.filters.account === "All" ? fmtMonthLabel(m) : `${state.filters.account} • ${fmtMonthLabel(m)}`;

    $("kpiIncomeValue").textContent = fmtMoney(totalInc);
    $("kpiIncomeBadge").textContent = `${incItems.length} tx`;
    $("kpiIncomeFoot").textContent = scopeLabel;

    const monthlyBudget = Math.max(1, Number(state.settings.monthlyBudget || 40000));
    const budgetPct = (totalExp / monthlyBudget) * 100;
    $("kpiMonthValue").textContent = fmtMoney(totalExp);
    const mbBadge = $("kpiMonthBadge");
    mbBadge.textContent = `${Math.round(budgetPct)}%`;
    mbBadge.className = `badge ${budgetPct > 100 ? "badge-rose" : budgetPct > 80 ? "badge-amber" : "badge-indigo"}`;
    const monthBar = $("kpiMonthBar");
    monthBar.style.width = `${Math.min(100, budgetPct)}%`;
    monthBar.classList.toggle("progress-over", budgetPct > 100);
    $("kpiMonthFoot").textContent = `Budget ${fmtMoney(monthlyBudget)}`;

    $("kpiNetLabel").textContent = openVal !== 0 ? "Closing Balance" : "Net Cashflow";
    const netEl = $("kpiNetValue");
    netEl.textContent = fmtMoney(closing);
    netEl.className = `kpi-value tabular ${closing > 0 ? "income-text" : closing < 0 ? "expense-text" : ""}`;
    const savBadge = $("kpiSavingsBadge");
    if (totalInc > 0) {
      const savingsRate = Math.round((net / totalInc) * 100);
      savBadge.textContent = `${savingsRate}% saved`;
      savBadge.className = `badge ${savingsRate >= 0 ? "badge-emerald" : "badge-rose"}`;
    } else {
      savBadge.textContent = "—";
      savBadge.className = "badge badge-neutral";
    }
    $("kpiNetFoot").textContent =
      openVal !== 0
        ? `Open ${fmtMoney(openVal, { decimals: false })} + In − Out`
        : "Set Opening Balance above to track closing";

    const byCat = {};
    for (const e of expItems) byCat[e.category] = (byCat[e.category] || 0) + Number(e.amount || 0);
    const topEntry = Object.entries(byCat).sort((a, b) => b[1] - a[1])[0];
    if (topEntry && totalExp > 0) {
      const cat = getCat(topEntry[0]);
      $("kpiTopCat").textContent = `${cat.emoji} ${cat.name}`;
      $("kpiTopPct").textContent = `${Math.round((topEntry[1] / totalExp) * 100)}%`;
      $("kpiTopFoot").textContent = `${fmtMoney(topEntry[1])} of expenses`;
    } else {
      $("kpiTopCat").textContent = "No expenses yet";
      $("kpiTopPct").textContent = "—";
      $("kpiTopFoot").textContent = scopeLabel;
    }
  }

  function showTooltip(ev, html) {
    const tip = $("chartTooltip");
    tip.innerHTML = html;
    tip.classList.remove("hidden");
    const pad = 12;
    const rect = tip.getBoundingClientRect();
    let x = ev.clientX + pad;
    let y = ev.clientY - rect.height - pad;
    if (x + rect.width > window.innerWidth - 10) x = ev.clientX - rect.width - pad;
    if (y < 10) y = ev.clientY + pad;
    tip.style.left = `${x}px`;
    tip.style.top = `${y}px`;
  }

  function hideTooltip() {
    $("chartTooltip").classList.add("hidden");
  }

  function renderTrendChart() {
    const wrap = $("trendChartWrap");
    const days = state.filters.trendRange;
    const source = state.filters.account === "All"
      ? state.expenses
      : state.expenses.filter((e) => e.account === state.filters.account);

    const incByDay = {};
    const expByDay = {};
    for (const e of source) {
      if (e.type === "income") incByDay[e.date] = (incByDay[e.date] || 0) + Number(e.amount || 0);
      else expByDay[e.date] = (expByDay[e.date] || 0) + Number(e.amount || 0);
    }

    const series = [];
    for (let i = days - 1; i >= 0; i--) {
      const iso = offsetDateIso(i);
      series.push({ date: iso, inc: incByDay[iso] || 0, exp: expByDay[iso] || 0 });
    }

    const maxVal = Math.max(...series.map((s) => Math.max(s.inc, s.exp)), Number(state.settings.dailyBudget || 1500), 100);
    const W = 620, H = 210, padL = 8, padR = 8, padT = 16, padB = 28;
    const innerW = W - padL - padR;
    const innerH = H - padT - padB;
    const step = innerW / series.length;
    const pairW = Math.max(6, Math.min(28, step * 0.72));
    const singleW = Math.max(2.5, (pairW - 2) / 2);

    let barsSvg = "";
    series.forEach((pt, idx) => {
      const baseX = padL + idx * step + (step - pairW) / 2;
      const isSelected = state.filters.date === pt.date;
      const opacity = state.filters.date && !isSelected ? 0.35 : 1;

      const hInc = pt.inc > 0 ? Math.max(4, (pt.inc / maxVal) * innerH) : 2;
      const hExp = pt.exp > 0 ? Math.max(4, (pt.exp / maxVal) * innerH) : 2;
      const yInc = padT + innerH - hInc;
      const yExp = padT + innerH - hExp;

      const labelStep = days === 30 ? 5 : 2;
      const showLbl = idx % labelStep === 0 || idx === series.length - 1;

      barsSvg += `
        <g class="bar-rect" data-date="${pt.date}" data-inc="${pt.inc}" data-exp="${pt.exp}" opacity="${opacity}">
          <rect x="${baseX.toFixed(1)}" y="${yInc.toFixed(1)}" width="${singleW.toFixed(1)}" height="${hInc.toFixed(1)}"
            rx="2.5" fill="${pt.inc > 0 ? "#10b981" : "rgba(148,163,184,0.14)"}" />
          <rect x="${(baseX + singleW + 2).toFixed(1)}" y="${yExp.toFixed(1)}" width="${singleW.toFixed(1)}" height="${hExp.toFixed(1)}"
            rx="2.5" fill="${pt.exp > 0 ? "#fb7185" : "rgba(148,163,184,0.14)"}" />
          <rect x="${baseX.toFixed(1)}" y="${padT}" width="${pairW.toFixed(1)}" height="${innerH}" fill="transparent" />
        </g>
        ${showLbl ? `<text x="${(baseX + pairW / 2).toFixed(1)}" y="${H - 8}" text-anchor="middle" font-size="10" fill="var(--text-dim)">${pt.date.slice(8)}</text>` : ""}
      `;
    });

    wrap.innerHTML = `<svg viewBox="0 0 ${W} ${H}" preserveAspectRatio="none">${barsSvg}</svg>`;
    wrap.querySelectorAll(".bar-rect").forEach((g) => {
      g.addEventListener("mousemove", (ev) => {
        showTooltip(
          ev,
          `<strong>${escapeHtml(fmtDayLabel(g.dataset.date))}</strong><br/>
           <span style="color:#10b981">Income: +${escapeHtml(fmtMoney(Number(g.dataset.inc)))}</span><br/>
           <span style="color:#fb7185">Expense: −${escapeHtml(fmtMoney(Number(g.dataset.exp)))}</span>`
        );
      });
      g.addEventListener("mouseleave", hideTooltip);
      g.addEventListener("click", () => {
        const d = g.dataset.date;
        state.filters.date = state.filters.date === d ? "" : d;
        state.filters.month = d.slice(0, 7);
        $("monthFilter").value = state.filters.month;
        renderAll();
      });
    });
  }

  function renderDonutChart() {
    const wrap = $("donutChartWrap");
    const legend = $("donutLegend");
    const dtype = state.filters.donutType;
    const items = getScopedItems().filter((e) => e.type === dtype);

    const totals = {};
    let grand = 0;
    for (const e of items) {
      totals[e.category] = (totals[e.category] || 0) + Number(e.amount || 0);
      grand += Number(e.amount || 0);
    }

    const entries = Object.entries(totals).sort((a, b) => b[1] - a[1]);
    if (entries.length === 0 || grand <= 0) {
      wrap.innerHTML = `
        <svg viewBox="0 0 170 170" width="170" height="170">
          <circle cx="85" cy="85" r="64" fill="none" stroke="rgba(148,163,184,0.16)" stroke-width="20"/>
          <text x="85" y="88" text-anchor="middle" font-size="12.5" font-weight="700" fill="var(--text-dim)">No ${dtype}</text>
        </svg>
      `;
      legend.innerHTML = `<p class="muted">Log ${dtype === "income" ? "salary, interest, or dividends" : "an expense"} to see the breakdown.</p>`;
      return;
    }

    const r = 64, c = 2 * Math.PI * r;
    let offset = 0, arcs = "";
    entries.forEach(([catName, amt]) => {
      const cat = getCat(catName);
      const frac = amt / grand;
      const len = frac * c;
      const isActive = state.filters.category === catName;
      const dim = state.filters.category !== "All" && !isActive ? 0.3 : 1;
      arcs += `
        <circle class="donut-slice" data-cat="${escapeHtml(catName)}" data-amt="${amt}" data-pct="${Math.round(frac * 100)}"
          cx="85" cy="85" r="${r}" fill="none" stroke="${cat.color}"
          stroke-width="${isActive ? 24 : 20}" stroke-dasharray="${len.toFixed(2)} ${c.toFixed(2)}"
          stroke-dashoffset="${(-offset).toFixed(2)}" transform="rotate(-90 85 85)"
          opacity="${dim}" style="cursor:pointer;transition:stroke-width 150ms, opacity 150ms" />
      `;
      offset += len;
    });

    wrap.innerHTML = `
      <svg viewBox="0 0 170 170" width="170" height="170">
        ${arcs}
        <text x="85" y="80" text-anchor="middle" font-size="10" fill="var(--text-dim)" font-weight="600">${dtype === "income" ? "INCOME" : "EXPENSE"}</text>
        <text x="85" y="99" text-anchor="middle" font-size="13.5" fill="var(--text)" font-weight="800" class="tabular">${escapeHtml(fmtMoney(grand, { decimals: false }))}</text>
      </svg>
    `;

    wrap.querySelectorAll(".donut-slice").forEach((el) => {
      el.addEventListener("mousemove", (ev) => {
        showTooltip(ev, `<strong>${escapeHtml(el.dataset.cat)}</strong><br/>${escapeHtml(fmtMoney(Number(el.dataset.amt)))} (${el.dataset.pct}%)`);
      });
      el.addEventListener("mouseleave", hideTooltip);
      el.addEventListener("click", () => {
        const cat = el.dataset.cat;
        state.filters.category = state.filters.category === cat ? "All" : cat;
        renderAll();
      });
    });

    legend.innerHTML = entries
      .map(([catName, amt]) => {
        const cat = getCat(catName);
        const pct = Math.round((amt / grand) * 100);
        const active = state.filters.category === catName ? "active" : "";
        return `
          <button type="button" class="legend-item ${active}" data-cat="${escapeHtml(catName)}">
            <span class="legend-left">
              <span class="legend-dot" style="background:${cat.color}"></span>
              <span class="legend-name">${escapeHtml(cat.emoji)} ${escapeHtml(catName)}</span>
            </span>
            <span class="legend-amt tabular">${escapeHtml(fmtMoney(amt, { decimals: false }))} <small style="color:var(--text-dim)">${pct}%</small></span>
          </button>
        `;
      })
      .join("");

    legend.querySelectorAll(".legend-item").forEach((btn) => {
      btn.addEventListener("click", () => {
        const cat = btn.dataset.cat;
        state.filters.category = state.filters.category === cat ? "All" : cat;
        renderAll();
      });
    });
  }

  function renderCategoryChips() {
    const row = $("categoryChips");
    let pool = ALL_CATEGORIES;
    if (state.filters.type === "income") pool = INCOME_CATEGORIES;
    else if (state.filters.type === "expense") pool = EXPENSE_CATEGORIES;
    const names = ["All", ...pool.map((c) => c.name)];
    row.innerHTML = names
      .map((name) => {
        const active = state.filters.category === name ? "active" : "";
        const label = name === "All" ? "All" : `${getCat(name).emoji} ${name}`;
        return `<button type="button" class="chip ${active}" data-cat="${escapeHtml(name)}">${escapeHtml(label)}</button>`;
      })
      .join("");
    row.querySelectorAll(".chip").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.filters.category = btn.dataset.cat;
        renderAll();
      });
    });
  }

  function computeRunningBalanceMap() {
    const map = {};
    const bankNames = BANK_ACCOUNTS.map((b) => b.name);
    for (const acc of bankNames) {
      const rows = state.expenses
        .filter((e) => e.account === acc)
        .sort((a, b) => (a.date + (a.createdAt || "") + (a.id || "")).localeCompare(b.date + (b.createdAt || "") + (b.id || "")));
      const monthTx = {};
      for (const e of rows) {
        const mk = e.date && /^\d{4}-\d{2}/.test(e.date) ? e.date.slice(0, 7) : todayIso().slice(0, 7);
        (monthTx[mk] ||= []).push(e);
      }
      const obMonths = new Set(
        Object.keys(state.openingBalances).filter((m) => Math.abs(Number(state.openingBalances[m]?.[acc]) || 0) > 1e-9)
      );
      const sheetMonths = Array.from(new Set([...Object.keys(monthTx), ...obMonths])).sort();
      let bal = 0;
      for (const mk of sheetMonths) {
        if (obMonths.has(mk)) bal = Number(state.openingBalances[mk]?.[acc]) || 0;
        for (const e of monthTx[mk] || []) {
          bal = Math.round((bal + (e.type === "income" ? Number(e.amount || 0) : -Number(e.amount || 0))) * 100) / 100;
          map[e.id] = bal;
        }
      }
    }
    return map;
  }

  function renderLedger() {
    const runningMap = computeRunningBalanceMap();
    const items = getFilteredItems();
    const inc = items.filter((e) => e.type === "income").reduce((s, e) => s + Number(e.amount || 0), 0);
    const exp = items.filter((e) => e.type === "expense").reduce((s, e) => s + Number(e.amount || 0), 0);

    $("ledgerTitle").textContent = state.filters.account === "All" ? "Transactions (All Banks)" : `${state.filters.account} Sheet`;
    $("ledgerSummary").textContent = `${items.length} transaction${items.length === 1 ? "" : "s"} • Income: ${fmtMoney(inc, { decimals: false })} • Expense: ${fmtMoney(exp, { decimals: false })}`;

    const hasFilters = state.filters.category !== "All" || state.filters.type !== "all" || Boolean(state.filters.search) || Boolean(state.filters.date);
    $("clearFiltersBtn").classList.toggle("hidden", !hasFilters);

    const datePill = $("activeDatePill");
    if (state.filters.date) {
      datePill.classList.remove("hidden");
      datePill.innerHTML = `Filtered by ${escapeHtml(fmtDayLabel(state.filters.date))} <button type="button" id="clearDatePillBtn" title="Clear date filter">&times;</button>`;
      $("clearDatePillBtn").addEventListener("click", () => {
        state.filters.date = "";
        renderAll();
      });
    } else {
      datePill.classList.add("hidden");
    }

    const list = $("ledgerList");
    if (items.length === 0) {
      const accountScope = state.filters.account === "All"
        ? state.expenses
        : state.expenses.filter((e) => e.account === state.filters.account);
      const otherMonthCount = state.filters.month
        ? accountScope.filter((e) => !(e.date || "").startsWith(state.filters.month)).length
        : 0;
      const needsReconnect = state.expenses.length === 0 && !drive.isConnected() && drive.isConfigured() && Boolean(drive.fileId);
      list.innerHTML = `
        <div class="empty-state">
          <div class="empty-emoji">${needsReconnect ? "🔄" : state.expenses.length === 0 ? "✨" : "🔍"}</div>
          <h3>${
            needsReconnect
              ? "Reconnect to load your Google Drive sheet"
              : otherMonthCount > 0
                ? `${otherMonthCount} transaction${otherMonthCount === 1 ? "" : "s"} in other months`
                : state.expenses.length === 0
                  ? "Track income & expenses across all 3 banks"
                  : "No matching transactions"
          }</h3>
          <p>${
            needsReconnect
              ? "Browser memory was cleared after your last sync. Tap below to pull your latest sheet data."
              : otherMonthCount > 0
                ? `Nothing found in ${fmtMonthLabel(state.filters.month)}. Switch months or view all months.`
                : state.expenses.length === 0
                  ? 'Try "65000 salary sbi", "420 interest hdfc", or "250 coffee janata upi" above.'
                  : "Try clearing your search or bank/category filter."
          }</p>
          <div class="empty-actions">
            ${
              needsReconnect
                ? `<button type="button" class="btn btn-primary btn-sm" id="emptyReconnectBtn">Reconnect &amp; Pull Sheet</button>`
                : otherMonthCount > 0
                  ? `<button type="button" class="btn btn-primary btn-sm" id="emptyAllMonthsBtn">Show All Months</button>
                     <button type="button" class="btn btn-ghost btn-sm" id="emptyResetBtn">Clear Filters</button>`
                  : state.expenses.length === 0
                    ? `<button type="button" class="btn btn-income btn-sm" id="emptyIncomeBtn">Add Income</button>
                       <button type="button" class="btn btn-expense btn-sm" id="emptyExpenseBtn">Add Expense</button>
                       <button type="button" class="btn btn-ghost btn-sm" id="emptySampleBtn">Load Sample Data</button>`
                    : `<button type="button" class="btn btn-ghost btn-sm" id="emptyResetBtn">Clear Filters</button>`
            }
          </div>
        </div>
      `;
      $("emptyReconnectBtn")?.addEventListener("click", quickReconnectAndPull);
      $("emptyAllMonthsBtn")?.addEventListener("click", () => {
        state.filters.month = "";
        $("monthFilter").value = "";
        clearFilters();
      });
      $("emptyIncomeBtn")?.addEventListener("click", () => openExpenseModal("", "income"));
      $("emptyExpenseBtn")?.addEventListener("click", () => openExpenseModal("", "expense"));
      $("emptySampleBtn")?.addEventListener("click", loadSampleData);
      $("emptyResetBtn")?.addEventListener("click", clearFilters);
      return;
    }

    const shouldGroup = state.filters.sort.startsWith("date");
    if (!shouldGroup) {
      list.innerHTML = `<div class="day-group">${items.map((e) => renderTxRow(e, runningMap)).join("")}</div>`;
    } else {
      const groups = new Map();
      for (const e of items) {
        if (!groups.has(e.date)) groups.set(e.date, []);
        groups.get(e.date).push(e);
      }
      list.innerHTML = Array.from(groups.entries())
        .map(([date, rows]) => {
          const dInc = rows.filter((r) => r.type === "income").reduce((s, r) => s + Number(r.amount || 0), 0);
          const dExp = rows.filter((r) => r.type === "expense").reduce((s, r) => s + Number(r.amount || 0), 0);
          const net = dInc - dExp;
          return `
            <div class="day-group">
              <div class="day-header">
                <span>${escapeHtml(fmtDayLabel(date))}</span>
                <span class="tabular">${escapeHtml(fmtMoney(net, { signed: true }))}</span>
              </div>
              ${rows.map((e) => renderTxRow(e, runningMap)).join("")}
            </div>
          `;
        })
        .join("");
    }

    list.querySelectorAll("[data-edit]").forEach((b) => b.addEventListener("click", () => openExpenseModal(b.dataset.edit)));
    list.querySelectorAll("[data-dup]").forEach((b) => b.addEventListener("click", () => duplicateEntry(b.dataset.dup)));
    list.querySelectorAll("[data-del]").forEach((b) => b.addEventListener("click", () => deleteEntry(b.dataset.del)));
  }

  function renderTxRow(e, runningMap = {}) {
    const cat = getCat(e.category);
    const bank = getBank(e.account);
    const isInc = e.type === "income";
    const rowBal = runningMap[e.id];
    return `
      <div class="tx-row">
        <div class="tx-icon" style="background:${cat.color}22;color:${cat.color}">${escapeHtml(cat.emoji)}</div>
        <div class="tx-main">
          <div class="tx-title">${escapeHtml(e.title)}</div>
          <div class="tx-meta">
            <span class="badge ${isInc ? "badge-emerald" : "badge-rose"}">${isInc ? "Income" : "Expense"}</span>
            <span class="bank-pill" style="background:${bank.color}22;color:${bank.color}">${escapeHtml(bank.name)}</span>
            <span>${escapeHtml(e.category)}</span>
            <span>&middot;</span>
            <span>${escapeHtml(e.payment || "UPI")}</span>
            ${!state.filters.sort.startsWith("date") ? `<span>&middot;</span><span>${escapeHtml(fmtDayLabel(e.date))}</span>` : ""}
            ${e.notes ? `<span>&middot;</span><span>${escapeHtml(e.notes)}</span>` : ""}
          </div>
        </div>
        <div class="tx-amount-col">
          <div class="tx-amount tabular ${isInc ? "income-text" : "expense-text"}">${escapeHtml(fmtMoney(e.amount))}</div>
          ${rowBal !== undefined ? `<div class="tx-bal tabular">Bal: ${escapeHtml(fmtMoney(rowBal, { decimals: false }))}</div>` : ""}
        </div>
        <div class="tx-actions">
          <button type="button" class="tx-btn" data-edit="${escapeHtml(e.id)}" title="Edit" aria-label="Edit">✎</button>
          <button type="button" class="tx-btn" data-dup="${escapeHtml(e.id)}" title="Duplicate" aria-label="Duplicate">⧉</button>
          <button type="button" class="tx-btn del" data-del="${escapeHtml(e.id)}" title="Delete" aria-label="Delete">✕</button>
        </div>
      </div>
    `;
  }

  function renderAll() {
    renderTheme();
    renderBankTabs();
    renderOpeningStrip();
    renderKpis();
    renderTrendChart();
    renderDonutChart();
    renderCategoryChips();
    renderLedger();
  }

  function updateOpeningModalPreview() {
    const tot = (Number($("obSBI").value) || 0) + (Number($("obHDFC").value) || 0) + (Number($("obJSB").value) || 0);
    $("obTotalPreview").textContent = fmtMoney(tot);
  }

  function loadOpeningFieldsForMonth(month) {
    $("obMonth").value = month;
    $("obSBI").value = getOpeningFor(month, "SBI") || "";
    $("obHDFC").value = getOpeningFor(month, "HDFC") || "";
    $("obJSB").value = getOpeningFor(month, "Janata Sahakari") || "";
    const pm = prevMonthKey(month);
    const prevTot = getClosingFor(pm, "All");
    $("obPrevHint").textContent = `Prev month (${fmtMonthLabel(pm)}) closing total: ${fmtMoney(prevTot, { decimals: false })}`;
    updateOpeningModalPreview();
  }

  function openOpeningModal() {
    const m = state.filters.month || todayIso().slice(0, 7);
    loadOpeningFieldsForMonth(m);
    openModal("openingModal");
  }

  /* Actions */
  function clearFilters() {
    state.filters.category = "All";
    state.filters.type = "all";
    state.filters.search = "";
    state.filters.date = "";
    $("searchInput").value = "";
    document.querySelectorAll("[data-type-filter]").forEach((b) => b.classList.toggle("active", b.dataset.typeFilter === "all"));
    renderAll();
  }

  function openModal(id) { $(id).classList.remove("hidden"); }
  function closeModal(id) { $(id).classList.add("hidden"); }

  function populateModalCategories(type, selected = "") {
    const list = type === "income" ? INCOME_CATEGORIES : EXPENSE_CATEGORIES;
    $("expCategory").innerHTML = list
      .map((c) => `<option value="${escapeHtml(c.name)}">${escapeHtml(c.emoji)} ${escapeHtml(c.name)}</option>`)
      .join("");
    if (selected && list.some((c) => c.name === selected)) $("expCategory").value = selected;
  }

  function setModalType(type, preferredCategory = "") {
    $("expType").value = type;
    document.querySelectorAll("[data-modal-type]").forEach((b) => {
      b.classList.toggle("active", b.dataset.modalType === type);
    });
    populateModalCategories(type, preferredCategory);
    const isEdit = Boolean($("expId").value);
    $("expenseModalTitle").textContent = `${isEdit ? "Edit" : "Add"} ${type === "income" ? "Income" : "Expense"}`;
    const saveBtn = $("saveExpenseBtn");
    saveBtn.textContent = `${isEdit ? "Update" : "Save"} ${type === "income" ? "Income" : "Expense"}`;
    saveBtn.className = `btn ${type === "income" ? "btn-income" : "btn-expense"}`;
  }

  function openExpenseModal(editId = "", defaultType = "expense") {
    const existing = editId ? state.expenses.find((e) => e.id === editId) : null;
    const type = existing ? existing.type : defaultType;
    $("expenseModalTitle").textContent = existing ? `Edit ${type === "income" ? "Income" : "Expense"}` : `Add ${type === "income" ? "Income" : "Expense"}`;
    $("expId").value = existing ? existing.id : "";
    $("expAmount").value = existing ? existing.amount : "";
    $("expDate").value = existing ? existing.date : state.filters.date || todayIso();
    $("expAccount").value = existing ? existing.account : (state.filters.account !== "All" ? state.filters.account : "SBI");
    $("expTitle").value = existing ? existing.title : "";
    $("expPayment").value = existing ? existing.payment || "UPI" : (type === "income" ? "NEFT / RTGS" : "UPI");
    $("expNotes").value = existing ? existing.notes || "" : "";
    setModalType(type, existing ? existing.category : "");
    openModal("expenseModal");
    setTimeout(() => $("expAmount").focus(), 40);
  }

  function addEntry(entry) {
    const tx = normalizeEntry({
      id: entry.id || uid(),
      type: entry.type || "expense",
      account: entry.account || (state.filters.account !== "All" ? state.filters.account : "SBI"),
      date: entry.date || todayIso(),
      title: (entry.title || "Entry").trim(),
      category: entry.category || (entry.type === "income" ? "Other Income" : "Other"),
      payment: entry.payment || (entry.type === "income" ? "Auto Credit" : "UPI"),
      amount: entry.amount,
      currency: state.settings.currency,
      notes: (entry.notes || "").trim(),
      createdAt: entry.createdAt || new Date().toISOString(),
    });
    state.expenses.unshift(tx);
    if (state.filters.month && tx.date.slice(0, 7) !== state.filters.month) {
      state.filters.month = tx.date.slice(0, 7);
      $("monthFilter").value = state.filters.month;
    }
    persistState();
    renderAll();
    const label = tx.type === "income" ? "Income" : "Expense";
    showToast(`Logged ${label}: ${fmtMoney(tx.amount)} in ${tx.account} — ${tx.title}`);
  }

  function duplicateEntry(id) {
    const found = state.expenses.find((e) => e.id === id);
    if (!found) return;
    addEntry({ ...found, id: uid(), date: todayIso(), createdAt: new Date().toISOString() });
  }

  function deleteEntry(id) {
    const idx = state.expenses.findIndex((e) => e.id === id);
    if (idx === -1) return;
    const [removed] = state.expenses.splice(idx, 1);
    if (!state.deletedIds.includes(id)) state.deletedIds.push(id);
    persistState();
    renderAll();
    showToast(`Deleted ${removed.title}`, {
      actionLabel: "Undo",
      timeout: 5500,
      onAction: () => {
        state.deletedIds = state.deletedIds.filter((x) => x !== id);
        state.expenses.splice(Math.min(idx, state.expenses.length), 0, removed);
        persistState();
        renderAll();
      },
    });
  }

  function loadSampleData() {
    const samples = [
      [0, "income", "SBI", "Monthly Salary", "Salary", "NEFT / RTGS", 85000, "December payroll"],
      [1, "income", "HDFC", "SB Interest Credit", "Bank Interest", "Auto Credit", 640, "Quarterly interest"],
      [2, "income", "SBI", "Infosys Share Dividend", "Share Dividend", "Auto Credit", 2150, "Interim dividend"],
      [3, "income", "Janata Sahakari", "FD Interest Payout", "Bank Interest", "Auto Credit", 1420, "Monthly FD interest"],
      [0, "expense", "HDFC", "Blue Tokai Iced Latte", "Food & Dining", "UPI", 290, "Morning coffee"],
      [0, "expense", "SBI", "Blinkit Groceries", "Groceries", "UPI", 780, "Fruits & milk"],
      [1, "expense", "HDFC", "Uber to Office", "Transport", "Credit Card", 340, ""],
      [1, "expense", "Janata Sahakari", "Electricity Bill", "Bills & Utilities", "Net Banking", 2150, "Home MSEB"],
      [2, "expense", "HDFC", "Dinner at Indiranagar", "Food & Dining", "Credit Card", 1480, "With friends"],
      [3, "expense", "SBI", "Spotify Duo", "Subscriptions", "Credit Card", 149, "Monthly plan"],
      [4, "expense", "Janata Sahakari", "Pharmacy Essentials", "Health", "UPI", 415, ""],
      [5, "expense", "SBI", "Petrol Refill", "Transport", "Credit Card", 1600, ""],
      [6, "expense", "HDFC", "Running Shoes", "Shopping", "Credit Card", 3499, "Sale pickup"],
      [8, "expense", "Janata Sahakari", "Broadband Wi-Fi", "Bills & Utilities", "Net Banking", 999, "Fiber plan"],
      [10, "expense", "SBI", "Weekend Homestay", "Travel", "Credit Card", 4200, "Booking"],
    ];
    for (const [daysAgo, type, account, title, category, payment, amount, notes] of samples) {
      const date = offsetDateIso(daysAgo);
      state.expenses.push(
        normalizeEntry({ id: uid(), type, account, date, title, category, payment, amount, notes, createdAt: `${date}T10:00:00.000Z` })
      );
    }
    state.filters.month = todayIso().slice(0, 7);
    $("monthFilter").value = state.filters.month;
    persistState();
    renderAll();
    closeModal("settingsModal");
    showToast("Loaded sample income & expenses across SBI, HDFC & Janata Sahakari");
  }

  /* Bind Events */
  function bindEvents() {
    $("currentOriginCode").textContent = window.location.origin;
    $("currentOriginCode").addEventListener("click", () => {
      navigator.clipboard?.writeText(window.location.origin).then(() => showToast("Origin URL copied!"));
    });

    // Modal type toggle
    document.querySelectorAll("[data-modal-type]").forEach((btn) => {
      btn.addEventListener("click", () => setModalType(btn.dataset.modalType));
    });

    // Quick add preview & submit
    const quickInput = $("quickAddInput");
    const preview = $("quickPreview");
    quickInput.addEventListener("input", () => {
      const parsed = parseQuickText(quickInput.value);
      if (!parsed) {
        preview.classList.add("hidden");
        return;
      }
      const cat = getCat(parsed.category);
      const bank = getBank(parsed.account);
      preview.classList.remove("hidden");
      preview.innerHTML = `
        <span class="badge ${parsed.type === "income" ? "badge-emerald" : "badge-rose"}">${parsed.type === "income" ? "Income" : "Expense"}</span>
        <span class="badge ${parsed.type === "income" ? "badge-emerald" : "badge-rose"} tabular">${escapeHtml(fmtMoney(parsed.amount))}</span>
        <span class="bank-pill" style="background:${bank.color}22;color:${bank.color}">${escapeHtml(bank.name)}</span>
        <span class="badge badge-neutral">${escapeHtml(parsed.title)}</span>
        <span class="badge badge-indigo">${escapeHtml(cat.emoji)} ${escapeHtml(parsed.category)}</span>
        <span class="badge badge-amber">${escapeHtml(fmtDayLabel(parsed.date))}</span>
      `;
    });

    $("quickAddForm").addEventListener("submit", (e) => {
      e.preventDefault();
      const parsed = parseQuickText(quickInput.value);
      if (!parsed) {
        showToast('Try "65000 salary sbi" or "250 coffee hdfc"', { type: "err" });
        return;
      }
      addEntry(parsed);
      quickInput.value = "";
      preview.classList.add("hidden");
    });

    // Header actions
    $("openIncomeModalBtn").addEventListener("click", () => openExpenseModal("", "income"));
    $("openExpenseModalBtn").addEventListener("click", () => openExpenseModal("", "expense"));
    $("exportXlsxBtn").addEventListener("click", downloadXlsx);
    $("downloadXlsxModalBtn").addEventListener("click", downloadXlsx);
    $("themeToggleBtn").addEventListener("click", () => {
      state.settings.theme = state.settings.theme === "dark" ? "light" : "dark";
      persistState({ triggerSync: false });
      renderTheme();
    });

    $("openOpeningModalBtn").addEventListener("click", openOpeningModal);
    $("obMonth").addEventListener("change", (e) => loadOpeningFieldsForMonth(e.target.value));
    ["obSBI", "obHDFC", "obJSB"].forEach((id) => $(id).addEventListener("input", updateOpeningModalPreview));
    $("obCarryBtn").addEventListener("click", () => {
      const m = $("obMonth").value || todayIso().slice(0, 7);
      const pm = prevMonthKey(m);
      $("obSBI").value = getClosingFor(pm, "SBI");
      $("obHDFC").value = getClosingFor(pm, "HDFC");
      $("obJSB").value = getClosingFor(pm, "Janata Sahakari");
      updateOpeningModalPreview();
      showToast(`Filled closing balances from ${fmtMonthLabel(pm)}`);
    });
    $("openingForm").addEventListener("submit", (e) => {
      e.preventDefault();
      const m = $("obMonth").value || todayIso().slice(0, 7);
      state.openingBalances[m] = {
        SBI: Math.round((Number($("obSBI").value) || 0) * 100) / 100,
        HDFC: Math.round((Number($("obHDFC").value) || 0) * 100) / 100,
        "Janata Sahakari": Math.round((Number($("obJSB").value) || 0) * 100) / 100,
      };
      state.filters.month = m;
      $("monthFilter").value = m;
      persistState();
      renderAll();
      closeModal("openingModal");
      showToast(`Saved opening balances for ${fmtMonthLabel(m)}`);
    });

    $("settingsBtn").addEventListener("click", () => {
      $("setCurrency").value = state.settings.currency;
      $("setDailyBudget").value = state.settings.dailyBudget;
      $("setMonthlyBudget").value = state.settings.monthlyBudget;
      openModal("settingsModal");
    });

    $("refreshDriveBtn").addEventListener("click", () => {
      if (drive.isConnected()) {
        pushToDrive({ silent: false, pullOnly: true });
      } else {
        quickReconnectAndPull();
      }
    });

    $("driveStatusBtn").addEventListener("click", () => {
      $("driveClientId").value = drive.clientId;
      $("driveFileLink").value = drive.getShareableLink();
      $("driveFileName").value = state.settings.driveFileName;
      $("driveFolderName").value = state.settings.driveFolderName;
      $("driveAutoSync").checked = Boolean(state.settings.autoSync);
      $("driveClearAfterSync").checked = Boolean(state.settings.clearAfterSync);
      hydrateDriveStatus();
      openModal("driveModal");
    });

    document.querySelectorAll("[data-close]").forEach((btn) => btn.addEventListener("click", () => closeModal(btn.dataset.close)));
    document.querySelectorAll(".modal-backdrop").forEach((bd) => {
      bd.addEventListener("click", (e) => { if (e.target === bd) bd.classList.add("hidden"); });
    });

    // Transaction Form
    $("expenseForm").addEventListener("submit", (e) => {
      e.preventDefault();
      const id = $("expId").value;
      const payload = {
        type: $("expType").value,
        account: $("expAccount").value,
        amount: parseFloat($("expAmount").value),
        date: $("expDate").value,
        title: $("expTitle").value.trim(),
        category: $("expCategory").value,
        payment: $("expPayment").value,
        notes: $("expNotes").value.trim(),
      };
      if (!Number.isFinite(payload.amount) || payload.amount <= 0) {
        showToast("Enter a valid positive amount", { type: "err" });
        return;
      }
      if (id) {
        const idx = state.expenses.findIndex((x) => x.id === id);
        if (idx !== -1) {
          state.expenses[idx] = normalizeEntry({ ...state.expenses[idx], ...payload, updatedAt: new Date().toISOString() });
          persistState();
          renderAll();
          showToast(`Updated ${payload.title}`);
        }
      } else {
        addEntry(payload);
      }
      closeModal("expenseModal");
    });

    // Settings Form
    $("settingsForm").addEventListener("submit", (e) => {
      e.preventDefault();
      state.settings.currency = $("setCurrency").value;
      state.settings.dailyBudget = Math.max(1, Number($("setDailyBudget").value || 1500));
      state.settings.monthlyBudget = Math.max(1, Number($("setMonthlyBudget").value || 40000));
      persistState();
      renderAll();
      closeModal("settingsModal");
      showToast("Preferences saved");
    });

    $("loadSampleBtn").addEventListener("click", loadSampleData);
    $("clearAllBtn").addEventListener("click", () => {
      if (!confirm("Delete ALL locally saved income & expenses? (Your Google Drive sheet is kept safe until you manually sync.)")) return;
      state.expenses = [];
      persistState({ triggerSync: false });
      renderAll();
      closeModal("settingsModal");
      showToast("Cleared all data");
    });

    // Google Drive modal actions
    $("copyDriveLinkBtn").addEventListener("click", () => {
      const link = drive.getShareableLink() || $("driveFileLink").value.trim();
      if (!link) {
        showToast("Connect Google Drive first to generate a file link", { type: "err" });
        return;
      }
      navigator.clipboard?.writeText(link).then(
        () => showToast("Drive file link copied — paste it on your other device!"),
        () => showToast("Select and copy the link manually", { type: "err" })
      );
    });
    $("driveFileLink").addEventListener("change", () => {
      try {
        const res = drive.setLinkedFile($("driveFileLink").value);
        if (res.webViewLink) $("driveFileLink").value = res.webViewLink;
        hydrateDriveStatus();
        showToast(res.fileId ? "Linked Drive file updated" : "Link cleared (will create/find by name)");
      } catch (err) {
        showToast(err.message, { type: "err" });
      }
    });
    $("driveFileName").addEventListener("change", () => {
      state.settings.driveFileName = ($("driveFileName").value || "Daily_Expenses.xlsx").trim();
      persistState({ triggerSync: false });
    });
    $("driveFolderName").addEventListener("change", () => {
      state.settings.driveFolderName = ($("driveFolderName").value || "SpendVibe Expenses").trim();
      persistState({ triggerSync: false });
    });
    $("driveAutoSync").addEventListener("change", () => {
      state.settings.autoSync = $("driveAutoSync").checked;
      persistState({ triggerSync: false });
    });
    $("driveClearAfterSync").addEventListener("change", () => {
      state.settings.clearAfterSync = $("driveClearAfterSync").checked;
      if (state.settings.clearAfterSync && drive.isConnected() && state.driveUiState === "synced") {
        clearBrowserFinancialData();
        hydrateDriveStatus();
        showToast("Cleared financial data from browser storage");
      } else {
        persistState({ triggerSync: false });
      }
    });

    $("driveConnectBtn").addEventListener("click", async () => {
      try {
        drive.setClientId($("driveClientId").value);
        const rawLink = $("driveFileLink").value.trim();
        if (rawLink) {
          const res = drive.setLinkedFile(rawLink);
          $("driveFileLink").value = res.webViewLink;
        }
        state.settings.driveFileName = ($("driveFileName").value || "Daily_Expenses.xlsx").trim();
        state.settings.driveFolderName = ($("driveFolderName").value || "SpendVibe Expenses").trim();
        persistState({ triggerSync: false });
        await drive.requestToken({ interactive: true });
        showToast("Connected to Google Drive!");
        await pushToDrive({ silent: false });
        const link = drive.getShareableLink();
        if (link) $("driveFileLink").value = link;
      } catch (err) {
        setDriveUiState("error", "Drive: Error");
        showToast(err.message || "Connection failed", { type: "err", timeout: 5200 });
      }
    });

    $("drivePushBtn").addEventListener("click", () => pushToDrive({ silent: false }));
    $("drivePullBtn").addEventListener("click", pullFromDrive);
    $("driveDisconnectBtn").addEventListener("click", () => {
      drive.disconnect();
      hydrateDriveStatus();
      showToast("Disconnected from Google Drive");
    });

    // Import .xlsx
    $("importXlsxBtn").addEventListener("click", () => $("importXlsxInput").click());
    $("importXlsxInput").addEventListener("change", async (e) => {
      const file = e.target.files?.[0];
      if (!file) return;
      try {
        const buf = await file.arrayBuffer();
        await importXlsxBuffer(buf, file.name);
      } catch (err) {
        showToast(err.message || "Import failed", { type: "err" });
      } finally {
        e.target.value = "";
      }
    });

    // Filters
    $("monthFilter").value = state.filters.month;
    $("monthFilter").addEventListener("change", (e) => {
      state.filters.month = e.target.value;
      state.filters.date = "";
      renderAll();
    });
    $("allMonthsBtn")?.addEventListener("click", () => {
      state.filters.month = "";
      state.filters.date = "";
      $("monthFilter").value = "";
      renderAll();
    });
    $("searchInput").addEventListener("input", (e) => {
      state.filters.search = e.target.value.trim();
      renderLedger();
    });
    $("sortSelect").addEventListener("change", (e) => {
      state.filters.sort = e.target.value;
      renderLedger();
    });
    $("clearFiltersBtn").addEventListener("click", clearFilters);

    document.querySelectorAll("[data-type-filter]").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll("[data-type-filter]").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        state.filters.type = btn.dataset.typeFilter;
        state.filters.category = "All";
        renderCategoryChips();
        renderLedger();
      });
    });

    document.querySelectorAll("[data-range]").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll("[data-range]").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        state.filters.trendRange = Number(btn.dataset.range || 14);
        renderTrendChart();
      });
    });

    document.querySelectorAll("[data-donut-type]").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll("[data-donut-type]").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        state.filters.donutType = btn.dataset.donutType;
        state.filters.category = "All";
        renderDonutChart();
        renderCategoryChips();
        renderLedger();
      });
    });

    document.addEventListener("keydown", (e) => {
      if (e.key === "Escape") ["expenseModal", "driveModal", "openingModal", "settingsModal"].forEach(closeModal);
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
        e.preventDefault();
        quickInput.focus();
      }
    });
  }

  async function init() {
    await loadInitialState();
    bindEvents();
    hydrateDriveStatus();
    renderAll();

    // Always pull latest data from the linked Google Drive sheet on every page refresh
    if (drive.isConnected()) {
      pushToDrive({ silent: true, pullOnly: true });
    } else if (drive.isConfigured() && drive.fileId) {
      showToast("Tap to pull latest from Google Drive sheet", {
        type: "ok",
        actionLabel: "Reconnect & Pull",
        timeout: 7000,
        onAction: quickReconnectAndPull,
      });
    }

    // Also pull fresh data whenever returning to this tab / mobile PWA (throttled to every 15s)
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "visible" && drive.isConnected() && Date.now() - state.lastAutoPullAt > 15_000) {
        pushToDrive({ silent: true, pullOnly: true });
      }
    });
  }

  init();
})();
