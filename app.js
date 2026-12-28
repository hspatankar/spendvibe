(() => {
  const CATEGORIES = [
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

  const PAYMENTS = [
    { name: "UPI", keywords: ["upi", "gpay", "phonepe", "paytm", "bhim", "qr"] },
    { name: "Credit Card", keywords: ["credit", "cc", "card", "amex", "hdfc", "icici", "visa", "mastercard"] },
    { name: "Debit Card", keywords: ["debit", "dc", "atm"] },
    { name: "Cash", keywords: ["cash", "notes"] },
    { name: "Net Banking", keywords: ["netbank", "neft", "imps", "bank", "transfer"] },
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
  });

  const state = {
    expenses: [],
    settings: defaultSettings(),
    filters: {
      month: todayIso().slice(0, 7),
      category: "All",
      search: "",
      sort: "date-desc",
      date: "",
      trendRange: 14,
    },
    driveUiState: "disconnected",
    syncTimer: null,
    lastDeleted: null,
    serverOnline: false,
  };

  const $ = (id) => document.getElementById(id);

  function todayIso() {
    const d = new Date();
    const y = d.getFullYear();
    const m = String(d.getMonth() + 1).padStart(2, "0");
    const day = String(d.getDate()).padStart(2, "0");
    return `${y}-${m}-${day}`;
  }

  function offsetDateIso(daysAgo) {
    const d = new Date();
    d.setDate(d.getDate() - daysAgo);
    const y = d.getFullYear();
    const m = String(d.getMonth() + 1).padStart(2, "0");
    const day = String(d.getDate()).padStart(2, "0");
    return `${y}-${m}-${day}`;
  }

  function uid() {
    return "exp-" + Date.now().toString(36) + "-" + Math.random().toString(36).slice(2, 7);
  }

  function getCat(name) {
    return CATEGORIES.find((c) => c.name === name) || CATEGORIES[CATEGORIES.length - 1];
  }

  function fmtMoney(amount, opts = {}) {
    const cur = CURRENCIES[state.settings.currency] || CURRENCIES.INR;
    const num = Number(amount || 0);
    const showDecimals = opts.decimals ?? (Math.abs(num - Math.round(num)) > 0.005);
    return new Intl.NumberFormat(cur.locale, {
      style: "currency",
      currency: state.settings.currency || "INR",
      minimumFractionDigits: showDecimals ? 2 : 0,
      maximumFractionDigits: showDecimals ? 2 : 0,
    }).format(num);
  }

  function fmtDayLabel(iso) {
    const today = todayIso();
    const yest = offsetDateIso(1);
    if (iso === today) return "Today";
    if (iso === yest) return "Yesterday";
    const [y, m, d] = iso.split("-").map(Number);
    const dt = new Date(y, m - 1, d);
    return dt.toLocaleDateString("en-IN", { weekday: "short", day: "numeric", month: "short", year: y !== new Date().getFullYear() ? "numeric" : undefined });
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

  /* Persistence */
  async function loadInitialState() {
    // 1. Try local Python server
    try {
      const res = await fetch("/api/state", { cache: "no-store" });
      if (res.ok) {
        const data = await res.json();
        state.serverOnline = true;
        state.expenses = Array.isArray(data.expenses) ? data.expenses : [];
        state.settings = { ...defaultSettings(), ...(data.settings || {}) };
        localStorage.setItem(LOCAL_STATE_KEY, JSON.stringify({ expenses: state.expenses, settings: state.settings }));
        return;
      }
    } catch {
      state.serverOnline = false;
    }

    // 2. Fallback to localStorage
    try {
      const cached = JSON.parse(localStorage.getItem(LOCAL_STATE_KEY) || "null");
      if (cached) {
        state.expenses = Array.isArray(cached.expenses) ? cached.expenses : [];
        state.settings = { ...defaultSettings(), ...(cached.settings || {}) };
      }
    } catch {
      // ignore
    }
  }

  function persistState({ triggerSync = true } = {}) {
    const payload = { expenses: state.expenses, settings: state.settings };
    localStorage.setItem(LOCAL_STATE_KEY, JSON.stringify(payload));
    if (state.serverOnline) {
      fetch("/api/state", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
      }).catch(() => {});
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

  function buildXlsxBlobClientSide() {
    if (!window.XLSX) {
      throw new Error("Spreadsheet library did not load. Check your internet connection and reload.");
    }
    const XLSX = window.XLSX;
    const wb = XLSX.utils.book_new();
    const sorted = [...state.expenses].sort((a, b) =>
      (b.date + (b.createdAt || "")).localeCompare(a.date + (a.createdAt || ""))
    );

    // Sheet 1: Expenses
    const expRows = [["Date", "Title", "Category", "Payment Method", "Amount", "Currency", "Notes", "ID"]];
    for (const e of sorted) {
      expRows.push([
        e.date || "",
        e.title || "",
        e.category || "Other",
        e.payment || "UPI",
        Number(e.amount || 0),
        e.currency || state.settings.currency,
        e.notes || "",
        e.id || "",
      ]);
    }
    const wsExp = XLSX.utils.aoa_to_sheet(expRows);
    wsExp["!cols"] = [{ wch: 13 }, { wch: 28 }, { wch: 18 }, { wch: 16 }, { wch: 13 }, { wch: 9 }, { wch: 30 }, { wch: 22 }];
    if (sorted.length > 0) {
      const totalRow = sorted.length + 2;
      const grand = sorted.reduce((s, e) => s + Number(e.amount || 0), 0);
      XLSX.utils.sheet_add_aoa(
        wsExp,
        [["TOTAL", `${sorted.length} transactions`, "", "", { f: `SUM(E2:E${sorted.length + 1})`, v: grand }, state.settings.currency, "", ""]],
        { origin: `A${totalRow}` }
      );
      wsExp["!autofilter"] = { ref: `A1:H${sorted.length + 1}` };
    }
    XLSX.utils.book_append_sheet(wb, wsExp, "Expenses");

    // Sheet 2: Category Summary
    const catTotals = {};
    let grandTotal = 0;
    for (const e of state.expenses) {
      const c = e.category || "Other";
      if (!catTotals[c]) catTotals[c] = { count: 0, total: 0 };
      catTotals[c].count += 1;
      catTotals[c].total += Number(e.amount || 0);
      grandTotal += Number(e.amount || 0);
    }
    const catNames = [...new Set([...CATEGORIES.map((c) => c.name), ...Object.keys(catTotals)])];
    const catRows = [["Category", "Transactions", "Total Spent", "% Share"]];
    catNames.forEach((name) => {
      const info = catTotals[name] || { count: 0, total: 0 };
      catRows.push([name, info.count, Math.round(info.total * 100) / 100, grandTotal > 0 ? info.total / grandTotal : 0]);
    });
    catRows.push(["TOTAL", state.expenses.length, Math.round(grandTotal * 100) / 100, grandTotal > 0 ? 1 : 0]);
    const wsCat = XLSX.utils.aoa_to_sheet(catRows);
    wsCat["!cols"] = [{ wch: 22 }, { wch: 14 }, { wch: 16 }, { wch: 12 }];
    XLSX.utils.book_append_sheet(wb, wsCat, "Category Summary");

    // Sheet 3: Daily Summary
    const dayTotals = {};
    for (const e of state.expenses) {
      const d = e.date || "";
      if (!dayTotals[d]) dayTotals[d] = { count: 0, total: 0 };
      dayTotals[d].count += 1;
      dayTotals[d].total += Number(e.amount || 0);
    }
    const dayRows = [["Date", "Transactions", "Total Spent"]];
    Object.keys(dayTotals)
      .sort()
      .reverse()
      .forEach((d) => {
        dayRows.push([d, dayTotals[d].count, Math.round(dayTotals[d].total * 100) / 100]);
      });
    const wsDay = XLSX.utils.aoa_to_sheet(dayRows);
    wsDay["!cols"] = [{ wch: 14 }, { wch: 14 }, { wch: 16 }];
    XLSX.utils.book_append_sheet(wb, wsDay, "Daily Summary");

    const out = XLSX.write(wb, { bookType: "xlsx", type: "array" });
    return new Blob([out], {
      type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    });
  }

  function parseXlsxBufferClientSide(buffer) {
    if (!window.XLSX) {
      throw new Error("Spreadsheet library did not load. Check your internet connection and reload.");
    }
    const XLSX = window.XLSX;
    const wb = XLSX.read(buffer, { type: "array", cellDates: true });
    const sheetName = wb.SheetNames.find((n) => n.toLowerCase() === "expenses") || wb.SheetNames[0];
    const ws = wb.Sheets[sheetName];
    const rows = XLSX.utils.sheet_to_json(ws, { defval: "" });
    const parsed = [];
    rows.forEach((row, idx) => {
      const norm = {};
      for (const [k, v] of Object.entries(row)) norm[String(k).trim().toLowerCase()] = v;
      const rawDate = norm["date"] ?? norm["day"] ?? "";
      if (String(rawDate).trim().toUpperCase() === "TOTAL") return;
      const rawAmt = String(norm["amount"] ?? norm["cost"] ?? norm["price"] ?? "").replace(/[^0-9.\-]/g, "");
      const amount = parseFloat(rawAmt);
      if (!Number.isFinite(amount) || amount <= 0) return;

      let dateIso = todayIso();
      if (rawDate instanceof Date && !Number.isNaN(rawDate.getTime())) {
        dateIso = `${rawDate.getFullYear()}-${String(rawDate.getMonth() + 1).padStart(2, "0")}-${String(rawDate.getDate()).padStart(2, "0")}`;
      } else if (/^\d{4}-\d{2}-\d{2}/.test(String(rawDate))) {
        dateIso = String(rawDate).slice(0, 10);
      }
      const title = String(norm["title"] ?? norm["description"] ?? norm["item"] ?? "").trim();
      const category = String(norm["category"] ?? "Other").trim() || "Other";
      parsed.push({
        id: String(norm["id"] || `imp-${dateIso}-${idx + 2}-${Math.round(amount * 100)}`),
        date: dateIso,
        title: title || category,
        category,
        payment: String(norm["payment method"] ?? norm["payment"] ?? "UPI").trim() || "UPI",
        amount: Math.round(amount * 100) / 100,
        currency: String(norm["currency"] || state.settings.currency).trim() || "INR",
        notes: String(norm["notes"] ?? norm["note"] ?? "").trim(),
        createdAt: `${dateIso}T12:00:00.000Z`,
      });
    });
    return parsed;
  }

  async function buildXlsxBlob() {
    if (state.serverOnline) {
      const res = await fetch("/api/xlsx", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          expenses: state.expenses,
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
      showToast(`Exported ${name} (${state.expenses.length} rows)`);
    } catch (err) {
      showToast(err.message || "Could not export .xlsx", { type: "err" });
    }
  }

  async function importXlsxBuffer(buffer, sourceLabel = "file") {
    let incoming = [];
    if (state.serverOnline) {
      const res = await fetch("/api/import-xlsx", {
        method: "POST",
        headers: { "Content-Type": "application/octet-stream" },
        body: buffer,
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || "Import failed");
      incoming = Array.isArray(data.expenses) ? data.expenses : [];
    } else {
      incoming = parseXlsxBufferClientSide(buffer);
    }
    const byId = new Map(state.expenses.map((e) => [e.id, e]));
    let added = 0;
    for (const item of incoming) {
      if (!byId.has(item.id)) {
        byId.set(item.id, item);
        added++;
      } else {
        byId.set(item.id, item);
      }
    }
    state.expenses = Array.from(byId.values());
    persistState({ triggerSync: false });
    renderAll();
    showToast(`Imported ${incoming.length} rows from ${sourceLabel} (${added} new)`);
  }

  /* Google Drive UI & Actions */
  function setDriveUiState(mode, pillText) {
    state.driveUiState = mode;
    const pill = $("driveStatusBtn");
    const txt = $("driveStatusText");
    const banner = $("driveBanner");
    pill.dataset.state = mode;
    banner.dataset.state = mode;
    txt.textContent = pillText;

    const connected = drive.isConnected();
    $("drivePushBtn").disabled = !connected;
    $("drivePullBtn").disabled = !connected;
    $("driveDisconnectBtn").classList.toggle("hidden", !connected && !drive.fileId);
    $("driveConnectBtn").textContent = connected ? "Reconnect Drive" : "Connect Google Drive";

    const openLink = $("openInDriveLink");
    if (drive.webViewLink) {
      openLink.href = drive.webViewLink;
      openLink.classList.remove("hidden");
    } else {
      openLink.classList.add("hidden");
    }

    const titleEl = $("driveBannerTitle");
    const metaEl = $("driveBannerMeta");
    if (mode === "synced") {
      titleEl.textContent = drive.accountEmail ? `Synced with ${drive.accountEmail}` : "Connected to Google Drive";
      const when = drive.lastSyncedAt ? new Date(drive.lastSyncedAt).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }) : "just now";
      metaEl.textContent = `${state.settings.driveFolderName} / ${state.settings.driveFileName} • Last synced ${when}`;
    } else if (mode === "syncing") {
      titleEl.textContent = "Syncing workbook to Google Drive…";
      metaEl.textContent = `Uploading ${state.settings.driveFileName}`;
    } else if (mode === "error") {
      titleEl.textContent = "Google Drive sync needs attention";
      metaEl.textContent = "Check your connection or click Reconnect Drive.";
    } else if (drive.isConfigured() && drive.lastSyncedAt) {
      titleEl.textContent = "Reconnect to resume auto-sync";
      metaEl.textContent = `Last synced ${new Date(drive.lastSyncedAt).toLocaleString()}`;
    } else {
      titleEl.textContent = "Not connected to Google Drive";
      metaEl.textContent = "Expenses are safely backed up locally. Connect Google Drive to auto-sync your .xlsx file.";
    }
  }

  function hydrateDriveStatus() {
    if (drive.isConnected()) {
      setDriveUiState("synced", "Drive: Synced");
    } else if (drive.isConfigured() && drive.fileId) {
      setDriveUiState("pending", "Drive: Reconnect");
    } else {
      setDriveUiState("disconnected", "Drive: Setup");
    }
  }

  async function pushToDrive({ silent = false } = {}) {
    try {
      setDriveUiState("syncing", "Drive: Syncing…");
      const blob = await buildXlsxBlob();
      await drive.uploadXlsx(blob, state.settings.driveFileName, state.settings.driveFolderName);
      setDriveUiState("synced", "Drive: Synced");
      if (!silent) showToast(`Synced ${state.settings.driveFileName} to Google Drive`);
    } catch (err) {
      setDriveUiState("error", "Drive: Error");
      showToast(err.message || "Google Drive sync failed", { type: "err", timeout: 5200 });
    }
  }

  async function pullFromDrive() {
    try {
      setDriveUiState("syncing", "Drive: Pulling…");
      const buf = await drive.downloadXlsx(state.settings.driveFileName, state.settings.driveFolderName);
      await importXlsxBuffer(buf, "Google Drive");
      setDriveUiState("synced", "Drive: Synced");
    } catch (err) {
      setDriveUiState("error", "Drive: Error");
      showToast(err.message || "Could not pull from Drive", { type: "err", timeout: 5200 });
    }
  }

  /* Quick Add Smart Parser */
  function parseQuickText(input) {
    const raw = (input || "").trim();
    if (!raw) return null;

    // Extract amount (supports ₹, $, comma-separated numbers, decimals)
    const amtMatch = raw.match(/(?:₹|\$|€|£|rs\.?|inr)?\s*(\d[\d,]*(?:\.\d{1,2})?)/i);
    if (!amtMatch) return null;
    const amount = parseFloat(amtMatch[1].replace(/,/g, ""));
    if (!Number.isFinite(amount) || amount <= 0) return null;

    let remainder = (raw.slice(0, amtMatch.index) + " " + raw.slice(amtMatch.index + amtMatch[0].length)).trim();
    const lower = remainder.toLowerCase();

    // Detect date keyword
    let date = todayIso();
    if (/\byesterday\b|\byest\b/i.test(lower)) {
      date = offsetDateIso(1);
      remainder = remainder.replace(/\byesterday\b|\byest\b/gi, "").trim();
    } else if (/\btoday\b/i.test(lower)) {
      remainder = remainder.replace(/\btoday\b/gi, "").trim();
    }

    // Detect payment method
    let payment = "UPI";
    for (const p of PAYMENTS) {
      const hit = p.keywords.find((kw) => new RegExp(`\\b${kw}\\b`, "i").test(remainder));
      if (hit) {
        payment = p.name;
        remainder = remainder.replace(new RegExp(`\\b${hit}\\b`, "gi"), "").trim();
        break;
      }
    }

    // Detect category
    let category = "Other";
    const checkText = remainder.toLowerCase();
    for (const c of CATEGORIES) {
      if (c.keywords.some((kw) => checkText.includes(kw))) {
        category = c.name;
        break;
      }
    }

    const title = remainder.replace(/\s+/g, " ").trim().replace(/^[-,:]+|[-,:]+$/g, "");
    const prettyTitle = title ? title.charAt(0).toUpperCase() + title.slice(1) : category;

    return { amount: Math.round(amount * 100) / 100, title: prettyTitle, category, payment, date };
  }

  /* Filtering */
  function getMonthExpenses() {
    const m = state.filters.month;
    return m ? state.expenses.filter((e) => (e.date || "").startsWith(m)) : state.expenses.slice();
  }

  function getFilteredExpenses() {
    let list = getMonthExpenses();
    if (state.filters.date) {
      list = list.filter((e) => e.date === state.filters.date);
    }
    if (state.filters.category && state.filters.category !== "All") {
      list = list.filter((e) => e.category === state.filters.category);
    }
    if (state.filters.search) {
      const q = state.filters.search.toLowerCase();
      list = list.filter(
        (e) =>
          (e.title || "").toLowerCase().includes(q) ||
          (e.category || "").toLowerCase().includes(q) ||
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

  function renderKpis() {
    const today = todayIso();
    const todayItems = state.expenses.filter((e) => e.date === today);
    const todayTotal = todayItems.reduce((s, e) => s + Number(e.amount || 0), 0);
    const dailyBudget = Math.max(1, Number(state.settings.dailyBudget || 1500));
    const todayPct = (todayTotal / dailyBudget) * 100;

    $("kpiTodayValue").textContent = fmtMoney(todayTotal);
    $("kpiTodayBadge").textContent = `${todayItems.length} tx`;
    const todayBar = $("kpiTodayBar");
    todayBar.style.width = `${Math.min(100, todayPct)}%`;
    todayBar.classList.toggle("progress-over", todayPct > 100);
    $("kpiTodayFoot").textContent =
      todayPct > 100
        ? `Over daily budget by ${fmtMoney(todayTotal - dailyBudget)}`
        : `${fmtMoney(dailyBudget - todayTotal)} left of ${fmtMoney(dailyBudget)}`;

    const monthItems = getMonthExpenses();
    const monthTotal = monthItems.reduce((s, e) => s + Number(e.amount || 0), 0);
    const monthlyBudget = Math.max(1, Number(state.settings.monthlyBudget || 40000));
    const monthPct = (monthTotal / monthlyBudget) * 100;

    $("kpiMonthValue").textContent = fmtMoney(monthTotal);
    const mbBadge = $("kpiMonthBadge");
    mbBadge.textContent = `${Math.round(monthPct)}%`;
    mbBadge.className = `badge ${monthPct > 100 ? "badge-rose" : monthPct > 80 ? "badge-amber" : "badge-indigo"}`;
    const monthBar = $("kpiMonthBar");
    monthBar.style.width = `${Math.min(100, monthPct)}%`;
    monthBar.classList.toggle("progress-over", monthPct > 100);
    $("kpiMonthFoot").textContent = `${fmtMonthLabel(state.filters.month)} • Budget ${fmtMoney(monthlyBudget)}`;

    const activeDays = new Set(monthItems.map((e) => e.date)).size;
    const avg = activeDays > 0 ? monthTotal / activeDays : 0;
    $("kpiAvgValue").textContent = fmtMoney(avg);
    $("kpiAvgFoot").textContent = activeDays > 0 ? `Across ${activeDays} spending day${activeDays === 1 ? "" : "s"}` : "No spending recorded in month";

    const byCat = {};
    for (const e of monthItems) {
      byCat[e.category] = (byCat[e.category] || 0) + Number(e.amount || 0);
    }
    const topEntry = Object.entries(byCat).sort((a, b) => b[1] - a[1])[0];
    if (topEntry && monthTotal > 0) {
      const cat = getCat(topEntry[0]);
      $("kpiTopCat").textContent = `${cat.emoji} ${cat.name}`;
      $("kpiTopPct").textContent = `${Math.round((topEntry[1] / monthTotal) * 100)}%`;
      $("kpiTopFoot").textContent = `${fmtMoney(topEntry[1])} in ${fmtMonthLabel(state.filters.month)}`;
    } else {
      $("kpiTopCat").textContent = "No data yet";
      $("kpiTopPct").textContent = "—";
      $("kpiTopFoot").textContent = "Log an expense to start";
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
    const byDay = {};
    for (const e of state.expenses) {
      byDay[e.date] = (byDay[e.date] || 0) + Number(e.amount || 0);
    }
    const series = [];
    for (let i = days - 1; i >= 0; i--) {
      const iso = offsetDateIso(i);
      series.push({ date: iso, total: byDay[iso] || 0 });
    }

    const dailyBudget = Number(state.settings.dailyBudget || 1500);
    const maxVal = Math.max(dailyBudget * 1.15, ...series.map((s) => s.total), 100);

    const W = 620;
    const H = 210;
    const padL = 8;
    const padR = 8;
    const padT = 18;
    const padB = 28;
    const innerW = W - padL - padR;
    const innerH = H - padT - padB;
    const step = innerW / series.length;
    const barW = Math.max(5, Math.min(28, step * 0.66));

    const budgetY = padT + innerH * (1 - dailyBudget / maxVal);

    let barsSvg = "";
    series.forEach((pt, idx) => {
      const x = padL + idx * step + (step - barW) / 2;
      const h = pt.total > 0 ? Math.max(4, (pt.total / maxVal) * innerH) : 2;
      const y = padT + innerH - h;
      const isSelected = state.filters.date === pt.date;
      const over = pt.total > dailyBudget;
      const fill = pt.total === 0 ? "rgba(148,163,184,0.16)" : over ? "url(#gradOver)" : isSelected ? "#10b981" : "url(#gradBar)";
      const opacity = state.filters.date && !isSelected ? 0.38 : 1;
      const labelStep = days === 30 ? 5 : 2;
      const showLbl = idx % labelStep === 0 || idx === series.length - 1;
      const shortLbl = pt.date.slice(8);
      barsSvg += `
        <rect class="bar-rect" data-date="${pt.date}" data-total="${pt.total}"
          x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${barW.toFixed(1)}" height="${h.toFixed(1)}"
          rx="4" fill="${fill}" opacity="${opacity}" />
        ${showLbl ? `<text x="${(x + barW / 2).toFixed(1)}" y="${H - 8}" text-anchor="middle" font-size="10" fill="var(--text-dim)">${shortLbl}</text>` : ""}
      `;
    });

    wrap.innerHTML = `
      <svg viewBox="0 0 ${W} ${H}" preserveAspectRatio="none">
        <defs>
          <linearGradient id="gradBar" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="#34d399"/>
            <stop offset="100%" stop-color="#059669"/>
          </linearGradient>
          <linearGradient id="gradOver" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="#fb7185"/>
            <stop offset="100%" stop-color="#f59e0b"/>
          </linearGradient>
        </defs>
        <line x1="${padL}" x2="${W - padR}" y1="${budgetY.toFixed(1)}" y2="${budgetY.toFixed(1)}"
          stroke="rgba(129, 140, 248, 0.5)" stroke-dasharray="4 4" stroke-width="1.2" />
        <text x="${W - padR}" y="${Math.max(10, budgetY - 5).toFixed(1)}" text-anchor="end" font-size="9.5" fill="#818cf8">
          Budget ${escapeHtml(fmtMoney(dailyBudget, { decimals: false }))}
        </text>
        ${barsSvg}
      </svg>
    `;

    wrap.querySelectorAll(".bar-rect").forEach((rect) => {
      rect.addEventListener("mousemove", (ev) => {
        const d = rect.dataset.date;
        const tot = Number(rect.dataset.total || 0);
        showTooltip(ev, `<strong>${escapeHtml(fmtDayLabel(d))}</strong><br/>${escapeHtml(fmtMoney(tot))}`);
      });
      rect.addEventListener("mouseleave", hideTooltip);
      rect.addEventListener("click", () => {
        const d = rect.dataset.date;
        state.filters.date = state.filters.date === d ? "" : d;
        state.filters.month = d.slice(0, 7);
        $("monthFilter").value = state.filters.month;
        renderAll();
      });
    });
  }

  function renderDonutChart() {
    $("donutMonthLabel").textContent = fmtMonthLabel(state.filters.month);
    const wrap = $("donutChartWrap");
    const legend = $("donutLegend");
    const items = getMonthExpenses();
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
          <text x="85" y="88" text-anchor="middle" font-size="13" font-weight="700" fill="var(--text-dim)">No data</text>
        </svg>
      `;
      legend.innerHTML = `<p class="muted">Your category breakdown will appear here as soon as you log an expense.</p>`;
      return;
    }

    const r = 64;
    const c = 2 * Math.PI * r;
    let offset = 0;
    let arcs = "";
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
        <text x="85" y="80" text-anchor="middle" font-size="10.5" fill="var(--text-dim)" font-weight="600">TOTAL</text>
        <text x="85" y="99" text-anchor="middle" font-size="14" fill="var(--text)" font-weight="800" class="tabular">${escapeHtml(fmtMoney(grand, { decimals: false }))}</text>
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
    const names = ["All", ...CATEGORIES.map((c) => c.name)];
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

  function renderLedger() {
    const items = getFilteredExpenses();
    const total = items.reduce((s, e) => s + Number(e.amount || 0), 0);
    $("ledgerSummary").textContent = `${items.length} transaction${items.length === 1 ? "" : "s"} • ${fmtMoney(total)}`;

    const hasFilters = state.filters.category !== "All" || Boolean(state.filters.search) || Boolean(state.filters.date);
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
      list.innerHTML = `
        <div class="empty-state">
          <div class="empty-emoji">${state.expenses.length === 0 ? "✨" : "🔍"}</div>
          <h3>${state.expenses.length === 0 ? "Your expense flow starts here" : "No matching expenses"}</h3>
          <p>${state.expenses.length === 0 ? 'Try typing "250 coffee upi" in the quick bar above, or preview with sample data.' : "Try clearing your search or category filter."}</p>
          <div class="empty-actions">
            ${
              state.expenses.length === 0
                ? `<button type="button" class="btn btn-primary btn-sm" id="emptyAddBtn">+ Add First Expense</button>
                   <button type="button" class="btn btn-ghost btn-sm" id="emptySampleBtn">Load Sample Data</button>`
                : `<button type="button" class="btn btn-ghost btn-sm" id="emptyResetBtn">Clear Filters</button>`
            }
          </div>
        </div>
      `;
      $("emptyAddBtn")?.addEventListener("click", () => openExpenseModal());
      $("emptySampleBtn")?.addEventListener("click", loadSampleData);
      $("emptyResetBtn")?.addEventListener("click", clearFilters);
      return;
    }

    // Group by date when sorting by date
    const shouldGroup = state.filters.sort.startsWith("date");
    if (!shouldGroup) {
      list.innerHTML = `<div class="day-group">${items.map(renderTxRow).join("")}</div>`;
    } else {
      const groups = new Map();
      for (const e of items) {
        if (!groups.has(e.date)) groups.set(e.date, []);
        groups.get(e.date).push(e);
      }
      list.innerHTML = Array.from(groups.entries())
        .map(([date, rows]) => {
          const daySum = rows.reduce((s, r) => s + Number(r.amount || 0), 0);
          return `
            <div class="day-group">
              <div class="day-header">
                <span>${escapeHtml(fmtDayLabel(date))}</span>
                <span class="tabular">${escapeHtml(fmtMoney(daySum))}</span>
              </div>
              ${rows.map(renderTxRow).join("")}
            </div>
          `;
        })
        .join("");
    }

    list.querySelectorAll("[data-edit]").forEach((b) =>
      b.addEventListener("click", () => openExpenseModal(b.dataset.edit))
    );
    list.querySelectorAll("[data-dup]").forEach((b) =>
      b.addEventListener("click", () => duplicateExpense(b.dataset.dup))
    );
    list.querySelectorAll("[data-del]").forEach((b) =>
      b.addEventListener("click", () => deleteExpense(b.dataset.del))
    );
  }

  function renderTxRow(e) {
    const cat = getCat(e.category);
    return `
      <div class="tx-row">
        <div class="tx-icon" style="background:${cat.color}22;color:${cat.color}">${escapeHtml(cat.emoji)}</div>
        <div class="tx-main">
          <div class="tx-title">${escapeHtml(e.title)}</div>
          <div class="tx-meta">
            <span>${escapeHtml(e.category)}</span>
            <span>&middot;</span>
            <span>${escapeHtml(e.payment || "UPI")}</span>
            ${!state.filters.sort.startsWith("date") ? `<span>&middot;</span><span>${escapeHtml(fmtDayLabel(e.date))}</span>` : ""}
            ${e.notes ? `<span>&middot;</span><span>${escapeHtml(e.notes)}</span>` : ""}
          </div>
        </div>
        <div class="tx-amount tabular">${escapeHtml(fmtMoney(e.amount))}</div>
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
    renderKpis();
    renderTrendChart();
    renderDonutChart();
    renderCategoryChips();
    renderLedger();
  }

  /* Actions */
  function clearFilters() {
    state.filters.category = "All";
    state.filters.search = "";
    state.filters.date = "";
    $("searchInput").value = "";
    renderAll();
  }

  function openModal(id) {
    $(id).classList.remove("hidden");
  }

  function closeModal(id) {
    $(id).classList.add("hidden");
  }

  function openExpenseModal(editId = "") {
    const existing = editId ? state.expenses.find((e) => e.id === editId) : null;
    $("expenseModalTitle").textContent = existing ? "Edit Expense" : "Add Expense";
    $("saveExpenseBtn").textContent = existing ? "Update Expense" : "Save Expense";
    $("expId").value = existing ? existing.id : "";
    $("expAmount").value = existing ? existing.amount : "";
    $("expDate").value = existing ? existing.date : state.filters.date || todayIso();
    $("expTitle").value = existing ? existing.title : "";
    $("expCategory").value = existing ? existing.category : "Food & Dining";
    $("expPayment").value = existing ? existing.payment || "UPI" : "UPI";
    $("expNotes").value = existing ? existing.notes || "" : "";
    openModal("expenseModal");
    setTimeout(() => $("expAmount").focus(), 40);
  }

  function addExpense(entry) {
    const exp = {
      id: entry.id || uid(),
      date: entry.date || todayIso(),
      title: (entry.title || "Expense").trim(),
      category: entry.category || "Other",
      payment: entry.payment || "UPI",
      amount: Math.round(Number(entry.amount) * 100) / 100,
      currency: state.settings.currency,
      notes: (entry.notes || "").trim(),
      createdAt: entry.createdAt || new Date().toISOString(),
    };
    state.expenses.unshift(exp);
    // Jump month view if user logged into a different month
    if (state.filters.month && exp.date.slice(0, 7) !== state.filters.month) {
      state.filters.month = exp.date.slice(0, 7);
      $("monthFilter").value = state.filters.month;
    }
    persistState();
    renderAll();
    showToast(`Logged ${fmtMoney(exp.amount)} — ${exp.title}`);
  }

  function duplicateExpense(id) {
    const found = state.expenses.find((e) => e.id === id);
    if (!found) return;
    addExpense({ ...found, id: uid(), date: todayIso(), createdAt: new Date().toISOString() });
  }

  function deleteExpense(id) {
    const idx = state.expenses.findIndex((e) => e.id === id);
    if (idx === -1) return;
    const [removed] = state.expenses.splice(idx, 1);
    persistState();
    renderAll();
    showToast(`Deleted ${removed.title}`, {
      actionLabel: "Undo",
      timeout: 5500,
      onAction: () => {
        state.expenses.splice(Math.min(idx, state.expenses.length), 0, removed);
        persistState();
        renderAll();
      },
    });
  }

  function loadSampleData() {
    const samples = [
      [0, "Blue Tokai Iced Latte", "Food & Dining", "UPI", 290, "Morning caffeine"],
      [0, "Blinkit Fresh Produce", "Groceries", "UPI", 640, "Fruits & milk"],
      [0, "Uber to Office", "Transport", "Credit Card", 320, ""],
      [1, "Dinner at Indiranagar", "Food & Dining", "Credit Card", 1480, "With friends"],
      [1, "Metro Top-up", "Transport", "UPI", 500, ""],
      [2, "Spotify Duo", "Subscriptions", "Credit Card", 149, "Monthly plan"],
      [2, "Pharmacy Essentials", "Health", "UPI", 415, ""],
      [3, "Electricity Bill", "Bills & Utilities", "Net Banking", 2150, "Home"],
      [4, "Movie Tickets — IMAX", "Entertainment", "Credit Card", 920, "Weekend show"],
      [5, "Zepto Snacks", "Groceries", "UPI", 385, ""],
      [6, "Running Shoes", "Shopping", "Credit Card", 3499, "Sale pickup"],
      [7, "South Indian Breakfast", "Food & Dining", "UPI", 210, "Dosa & filter coffee"],
      [9, "Broadband Wi-Fi", "Bills & Utilities", "Net Banking", 999, "Fiber 200Mbps"],
      [10, "Petrol Refill", "Transport", "Credit Card", 1600, ""],
      [12, "Weekend Homestay", "Travel", "Credit Card", 4200, "Deposit"],
    ];
    for (const [daysAgo, title, category, payment, amount, notes] of samples) {
      const date = offsetDateIso(daysAgo);
      state.expenses.push({
        id: uid(),
        date,
        title,
        category,
        payment,
        amount,
        currency: state.settings.currency,
        notes,
        createdAt: `${date}T10:00:00.000Z`,
      });
    }
    state.filters.month = todayIso().slice(0, 7);
    $("monthFilter").value = state.filters.month;
    persistState();
    renderAll();
    closeModal("settingsModal");
    showToast("Loaded 15 sample expenses");
  }

  /* Bind Events */
  function bindEvents() {
    // Populate categories select
    $("expCategory").innerHTML = CATEGORIES.map((c) => `<option value="${escapeHtml(c.name)}">${escapeHtml(c.emoji)} ${escapeHtml(c.name)}</option>`).join("");

    // Current origin display
    $("currentOriginCode").textContent = window.location.origin;
    $("currentOriginCode").addEventListener("click", () => {
      navigator.clipboard?.writeText(window.location.origin).then(() => showToast("Origin URL copied!"));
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
      preview.classList.remove("hidden");
      preview.innerHTML = `
        <span class="badge badge-emerald tabular">${escapeHtml(fmtMoney(parsed.amount))}</span>
        <span class="badge badge-neutral">${escapeHtml(parsed.title)}</span>
        <span class="badge badge-indigo">${escapeHtml(cat.emoji)} ${escapeHtml(parsed.category)}</span>
        <span class="badge badge-neutral">${escapeHtml(parsed.payment)}</span>
        <span class="badge badge-amber">${escapeHtml(fmtDayLabel(parsed.date))}</span>
      `;
    });

    $("quickAddForm").addEventListener("submit", (e) => {
      e.preventDefault();
      const parsed = parseQuickText(quickInput.value);
      if (!parsed) {
        showToast('Include an amount, e.g. "250 coffee upi"', { type: "err" });
        return;
      }
      addExpense(parsed);
      quickInput.value = "";
      preview.classList.add("hidden");
    });

    // Header actions
    $("openAddModalBtn").addEventListener("click", () => openExpenseModal());
    $("exportXlsxBtn").addEventListener("click", downloadXlsx);
    $("downloadXlsxModalBtn").addEventListener("click", downloadXlsx);
    $("themeToggleBtn").addEventListener("click", () => {
      state.settings.theme = state.settings.theme === "dark" ? "light" : "dark";
      persistState({ triggerSync: false });
      renderTheme();
    });

    $("settingsBtn").addEventListener("click", () => {
      $("setCurrency").value = state.settings.currency;
      $("setDailyBudget").value = state.settings.dailyBudget;
      $("setMonthlyBudget").value = state.settings.monthlyBudget;
      openModal("settingsModal");
    });

    $("driveStatusBtn").addEventListener("click", () => {
      $("driveClientId").value = drive.clientId;
      $("driveFileName").value = state.settings.driveFileName;
      $("driveFolderName").value = state.settings.driveFolderName;
      $("driveAutoSync").checked = Boolean(state.settings.autoSync);
      hydrateDriveStatus();
      openModal("driveModal");
    });

    // Close modals
    document.querySelectorAll("[data-close]").forEach((btn) => {
      btn.addEventListener("click", () => closeModal(btn.dataset.close));
    });
    document.querySelectorAll(".modal-backdrop").forEach((bd) => {
      bd.addEventListener("click", (e) => {
        if (e.target === bd) bd.classList.add("hidden");
      });
    });

    // Expense Form
    $("expenseForm").addEventListener("submit", (e) => {
      e.preventDefault();
      const id = $("expId").value;
      const payload = {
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
          state.expenses[idx] = { ...state.expenses[idx], ...payload };
          persistState();
          renderAll();
          showToast(`Updated ${payload.title}`);
        }
      } else {
        addExpense(payload);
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
      if (!confirm("Delete ALL locally saved expenses? This cannot be undone (unless synced to Google Drive).")) return;
      state.expenses = [];
      persistState();
      renderAll();
      closeModal("settingsModal");
      showToast("Cleared all expenses");
    });

    // Google Drive modal actions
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

    $("driveConnectBtn").addEventListener("click", async () => {
      try {
        drive.setClientId($("driveClientId").value);
        state.settings.driveFileName = ($("driveFileName").value || "Daily_Expenses.xlsx").trim();
        state.settings.driveFolderName = ($("driveFolderName").value || "SpendVibe Expenses").trim();
        persistState({ triggerSync: false });

        await drive.requestToken({ interactive: true });
        showToast("Connected to Google Drive!");
        await pushToDrive({ silent: false });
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
    $("searchInput").addEventListener("input", (e) => {
      state.filters.search = e.target.value.trim();
      renderLedger();
    });
    $("sortSelect").addEventListener("change", (e) => {
      state.filters.sort = e.target.value;
      renderLedger();
    });
    $("clearFiltersBtn").addEventListener("click", clearFilters);

    // Trend segmented control
    document.querySelectorAll(".seg-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll(".seg-btn").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        state.filters.trendRange = Number(btn.dataset.range || 14);
        renderTrendChart();
      });
    });

    // Keyboard shortcuts
    document.addEventListener("keydown", (e) => {
      if (e.key === "Escape") {
        ["expenseModal", "driveModal", "settingsModal"].forEach(closeModal);
      }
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
  }

  init();
})();
