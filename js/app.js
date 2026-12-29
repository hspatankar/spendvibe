/**
 * SpendVibe main application controller.
 *
 * Financial state lives strictly in JavaScript RAM (pulled fresh from Drive .xlsx).
 * ZERO cookies, ZERO stored expense/income data, ZERO IndexedDB.
 * Only non-sensitive Drive connection pointers use localStorage and the ~1 hr
 * OAuth access token uses tab-scoped sessionStorage (auto-cleared on tab close).
 */
(function (global) {
  "use strict";

  const C = global.SpendVibeConstants;
  const X = global.SpendVibeXLSX;
  const I = global.SpendVibeImporter;
  const D = global.SpendVibeDrive;
  const Charts = global.SpendVibeCharts;

  // Pure in-memory state
  const state = {
    mode: "welcome", // "welcome" | "drive" | "local"
    localFileName: "SpendVibe.xlsx",
    activeBank: "ALL", // "ALL" | "SBI" | "HDFC" | "Janata Sahakari"
    selectedMonth: C.currentMonthKey(), // "YYYY-MM" | "all"
    donutType: "Expense",
    search: "",
    typeFilter: "all",
    categoryFilter: "all",
    openingBalances: { SBI: 0, HDFC: 0, "Janata Sahakari": 0 },
    transactions: [],
    dirty: false,
    syncing: false,
    conflict: false,
    authExpired: false,
    warnings: [],
    importState: {
      fileName: "",
      rows: [],
      filter: "all", // "all" | "new" | "duplicate"
    },
    theme: global.matchMedia?.("(prefers-color-scheme: dark)")?.matches ? "dark" : "light",
  };

  const el = {};

  function $(id) {
    return document.getElementById(id);
  }

  function cacheElements() {
    [
      "localFileInput", "statementFileInput",
      "driveStatusBtn", "driveStatusDot", "driveStatusText",
      "refreshBtn", "importHeaderBtn", "downloadBtn", "themeToggleBtn", "themeIconSun", "themeIconMoon",
      "alertBanner", "alertBannerText", "alertBannerActions",
      "welcomeView", "welcomeConnectDriveBtn", "welcomeConnectDriveLabel", "welcomeDriveSettingsBtn", "welcomeOpenLocalBtn", "welcomeBlankBtn",
      "appView", "bankTabs", "prevMonthBtn", "nextMonthBtn", "monthLabelText", "allMonthsBtn",
      "desktopAddIncomeBtn", "desktopAddExpenseBtn",
      "kpiGrid", "bankStrip", "trendChart", "donutChart", "donutTypeToggle",
      "ledgerTitle", "searchInput", "typeFilter", "categoryFilter", "ledgerImportBtn",
      "ledgerTableHead", "ledgerTableBody", "ledgerMobileList", "ledgerEmpty",
      "sourceLabel", "footerOpeningBtn", "footerStatementBtn", "footerImportBtn", "footerDownloadBtn", "footerDriveBtn",
      "mobileFabBar", "mobileAddIncomeBtn", "mobileAddExpenseBtn",
      "txModal", "txModalTitle", "txForm", "txIdInput", "txTypeIncomeBtn", "txTypeExpenseBtn",
      "txAmountInput", "txBankInput", "txDateInput", "txCategoryInput", "txModeInput",
      "txDescInput", "txNotesInput", "txDeleteBtn", "txSaveBtn",
      "openingModal", "openingForm", "openingFields", "openingSaveBtn",
      "driveModal", "driveConnectedBox", "driveClientIdInput", "driveFileLinkInput",
      "driveFolderInput", "driveFileNameInput", "driveFullScopeInput",
      "originDisplay", "copyOriginBtn", "driveActionsRow", "driveOpenLink",
      "drivePullBtn", "drivePushBtn", "driveDisconnectBtn", "driveForgetBtn", "driveConnectSubmitBtn",
      "importModal", "importDropzone", "importDropTitle", "importDropHint",
      "importPreviewSection", "importSummaryBar", "importFilterToggle",
      "importSelectNewBtn", "importSelectNoneBtn", "importBulkBankSelect", "importApplyBankBtn",
      "importTableBody", "importMobileList", "importChooseAnotherBtn", "importConfirmBtn",
      "toastContainer",
    ].forEach((id) => {
      el[id] = $(id);
    });
  }

  /* ---------------- Theme ---------------- */
  function applyTheme() {
    document.documentElement.setAttribute("data-theme", state.theme);
    const isDark = state.theme === "dark";
    el.themeIconSun.classList.toggle("hidden", !isDark);
    el.themeIconMoon.classList.toggle("hidden", isDark);
  }

  function toggleTheme() {
    state.theme = state.theme === "dark" ? "light" : "dark";
    applyTheme();
  }

  /* ---------------- Toast ---------------- */
  function toast(message, kind = "default", durationMs = 3400) {
    const node = document.createElement("div");
    node.className = `toast ${kind}`;
    node.textContent = message;
    el.toastContainer.appendChild(node);
    setTimeout(() => {
      node.style.opacity = "0";
      node.style.transition = "opacity 0.2s";
      setTimeout(() => node.remove(), 220);
    }, durationMs);
  }

  /* ---------------- Modals ---------------- */
  function openModal(id) {
    const m = $(id);
    if (!m) return;
    m.classList.remove("hidden");
  }

  function closeModal(id) {
    const m = $(id);
    if (!m) return;
    m.classList.add("hidden");
  }

  /* ---------------- Derived Calculations ---------------- */
  function computeRunningBalancesMap() {
    const balanceById = new Map();
    for (const bank of C.BANKS) {
      let bal = C.roundMoney(state.openingBalances[bank.id] || 0);
      const txs = C.sortTransactions(state.transactions.filter((t) => t.bank === bank.id));
      for (const tx of txs) {
        bal = C.roundMoney(bal + (tx.type === "Income" ? Number(tx.amount) : -Number(tx.amount)));
        balanceById.set(tx.id, bal);
      }
    }
    return balanceById;
  }

  function pickInitialMonth() {
    const cur = C.currentMonthKey();
    if (state.transactions.some((t) => t.date.startsWith(cur))) {
      state.selectedMonth = cur;
      return;
    }
    const months = [...new Set(state.transactions.map((t) => t.date.slice(0, 7)).filter(Boolean))].sort();
    if (months.length > 0) {
      state.selectedMonth = months[months.length - 1];
    } else {
      state.selectedMonth = cur;
    }
  }

  function scopedTransactions() {
    return state.transactions.filter((tx) => {
      if (state.activeBank !== "ALL" && tx.bank !== state.activeBank) return false;
      return true;
    });
  }

  function periodTransactions() {
    return scopedTransactions().filter((tx) => {
      if (state.selectedMonth !== "all" && !tx.date.startsWith(state.selectedMonth)) return false;
      return true;
    });
  }

  /* ---------------- Sync & Persistence (.xlsx only) ---------------- */
  function setSyncing(flag) {
    state.syncing = flag;
    el.refreshBtn.classList.toggle("spinning", flag);
    renderTopbar();
  }

  async function saveToDriveIfConnected({ force = false, quiet = false } = {}) {
    if (state.mode !== "drive") {
      state.dirty = true;
      renderAll();
      return true;
    }
    if (!D.hasValidToken()) {
      state.authExpired = true;
      state.dirty = true;
      renderAll();
      toast("Google session expired. Tap Reconnect to save your change to Drive.", "warning", 4500);
      return false;
    }
    if (D.isReadOnlySheet) {
      state.dirty = true;
      renderAll();
      toast("Saved in memory only — download .xlsx or connect a native .xlsx file on Drive.", "warning", 4500);
      return false;
    }

    setSyncing(true);
    try {
      const buffer = await X.buildWorkbookBuffer(state);
      await D.pushWorkbook(buffer, { force });
      state.dirty = false;
      state.conflict = false;
      state.authExpired = false;
      if (!quiet) toast(`Saved to ${D.actualFileName} on Drive`, "success", 2400);
      return true;
    } catch (err) {
      state.dirty = true;
      if (err.code === "CONFLICT") {
        state.conflict = true;
        toast("Drive file changed elsewhere. Pull latest first.", "warning", 5000);
      } else if (err.code === "AUTH_EXPIRED") {
        state.authExpired = true;
        toast(err.message, "warning", 4500);
      } else {
        toast(`Sync failed: ${err.message}`, "error", 5000);
      }
      return false;
    } finally {
      setSyncing(false);
      renderAll();
    }
  }

  async function pullFromDrive({ showToast = true } = {}) {
    if (state.mode !== "drive") return;
    if (!D.hasValidToken()) {
      state.authExpired = true;
      renderAll();
      openDriveModal();
      return;
    }
    setSyncing(true);
    try {
      const { buffer } = await D.pullLatest();
      const parsed = await X.parseWorkbookBuffer(buffer);
      state.openingBalances = parsed.openingBalances;
      state.transactions = parsed.transactions;
      state.warnings = parsed.warnings;
      state.dirty = false;
      state.conflict = false;
      state.authExpired = false;
      if (showToast) toast(`Pulled ${parsed.transactions.length} entries from Drive`, "success", 2400);
    } catch (err) {
      if (err.code === "AUTH_EXPIRED") {
        state.authExpired = true;
      }
      toast(err.message || "Failed to refresh from Google Drive.", "error", 4500);
    } finally {
      setSyncing(false);
      renderAll();
    }
  }

  async function downloadCurrentWorkbook() {
    try {
      const buffer = await X.buildWorkbookBuffer(state);
      const fname = state.mode === "drive" ? D.actualFileName : state.localFileName;
      X.downloadBuffer(buffer, fname || "SpendVibe.xlsx");
      if (state.mode === "local") state.dirty = false;
      toast(`Downloaded ${fname || "SpendVibe.xlsx"}`, "success", 2400);
      renderAll();
    } catch (err) {
      toast(err.message || "Could not generate .xlsx file.", "error", 4500);
    }
  }

  /* ---------------- Rendering ---------------- */
  function renderTopbar() {
    const connected = state.mode === "drive" && D.hasValidToken();
    const isLocal = state.mode === "local";

    el.driveStatusDot.className = "status-dot";
    if (state.syncing) {
      el.driveStatusDot.classList.add("syncing");
      el.driveStatusText.textContent = "Syncing...";
    } else if (state.conflict || state.authExpired) {
      el.driveStatusDot.classList.add("error");
      el.driveStatusText.textContent = state.conflict ? "Drive Conflict" : "Reconnect";
    } else if (connected) {
      el.driveStatusDot.classList.add("connected");
      el.driveStatusText.textContent = state.dirty ? "Drive (unsaved)" : "Drive Synced";
    } else if (isLocal) {
      el.driveStatusDot.classList.add("local");
      el.driveStatusText.textContent = state.dirty ? "Local (unsaved)" : "Local .xlsx";
    } else {
      el.driveStatusText.textContent = "Connect Drive";
    }

    el.refreshBtn.classList.toggle("hidden", state.mode !== "drive");
    el.importHeaderBtn.classList.toggle("hidden", state.mode === "welcome");
    el.downloadBtn.classList.toggle("hidden", state.mode === "welcome");
  }

  function renderBanner() {
    const banner = el.alertBanner;
    el.alertBannerActions.innerHTML = "";

    const addBtn = (label, cls, onClick) => {
      const b = document.createElement("button");
      b.type = "button";
      b.className = `btn btn-sm ${cls}`;
      b.textContent = label;
      b.addEventListener("click", onClick);
      el.alertBannerActions.appendChild(b);
    };

    if (state.conflict) {
      banner.className = "banner warning";
      el.alertBannerText.textContent = "Your .xlsx on Google Drive was updated elsewhere. Pull the latest version so edits aren't overwritten.";
      addBtn("Pull Latest", "btn-primary", () => pullFromDrive());
      addBtn("Overwrite Drive", "btn-secondary", () => saveToDriveIfConnected({ force: true }));
      return;
    }

    if (state.authExpired && state.mode === "drive") {
      banner.className = "banner warning";
      el.alertBannerText.textContent = state.dirty
        ? "Google session expired with unsaved edits in memory. Reconnect to save them to Drive."
        : "Your ~1-hour Google session expired. Tap Reconnect to sync fresh data.";
      addBtn("Reconnect", "btn-income", () => reconnectDrive());
      addBtn("Download .xlsx", "btn-secondary", () => downloadCurrentWorkbook());
      return;
    }

    if (state.mode === "drive" && D.isReadOnlySheet) {
      banner.className = "banner info";
      el.alertBannerText.textContent = `"${D.actualFileName}" is a native Google Sheet. Read-only mode is active — download as .xlsx or create SpendVibe.xlsx on Drive for 2-way .xlsx sync.`;
      addBtn("Download .xlsx", "btn-secondary", () => downloadCurrentWorkbook());
      addBtn("Drive Settings", "btn-primary", () => openDriveModal());
      return;
    }

    if (state.mode === "drive" && state.dirty && !state.syncing) {
      banner.className = "banner error";
      el.alertBannerText.textContent = "Latest change hasn't synced to Google Drive yet. Retry sync or download a backup .xlsx.";
      addBtn("Retry Sync", "btn-primary", () => saveToDriveIfConnected());
      addBtn("Download .xlsx", "btn-secondary", () => downloadCurrentWorkbook());
      return;
    }

    if (state.mode === "local" && state.dirty) {
      banner.className = "banner info";
      el.alertBannerText.textContent = "Changes exist only in browser RAM. Download your updated .xlsx before closing this tab.";
      addBtn("Download .xlsx", "btn-primary", () => downloadCurrentWorkbook());
      addBtn("Connect Drive", "btn-secondary", () => openDriveModal());
      return;
    }

    if (state.warnings.length > 0 && state.mode !== "welcome") {
      banner.className = "banner info";
      el.alertBannerText.textContent = state.warnings.join(" ");
      addBtn("Dismiss", "btn-secondary", () => {
        state.warnings = [];
        renderBanner();
      });
      return;
    }

    banner.className = "banner hidden";
  }

  function renderBankTabs() {
    const items = [
      { id: "ALL", label: "All Banks", color: "#059669" },
      ...C.BANKS.map((b) => ({ id: b.id, label: b.name, color: b.color })),
    ];
    el.bankTabs.innerHTML = items
      .map(
        (item) => `
        <button type="button" class="bank-tab ${state.activeBank === item.id ? "active" : ""}" data-bank="${C.escapeHtml(item.id)}">
          <span class="bank-dot" style="background:${item.color}"></span>
          ${C.escapeHtml(item.label)}
        </button>`
      )
      .join("");
  }

  function renderKPIs(bankTotals) {
    const periodTxs = periodTransactions();
    let income = 0;
    let expense = 0;
    for (const tx of periodTxs) {
      if (tx.type === "Income") income += Number(tx.amount) || 0;
      else expense += Number(tx.amount) || 0;
    }
    income = C.roundMoney(income);
    expense = C.roundMoney(expense);
    const net = C.roundMoney(income - expense);
    const savingsRate = income > 0 ? Math.round((net / income) * 100) : null;

    let opening = 0;
    let closing = 0;
    if (state.activeBank === "ALL") {
      for (const b of C.BANKS) {
        opening += bankTotals[b.id].opening;
        closing += bankTotals[b.id].closing;
      }
    } else {
      opening = bankTotals[state.activeBank].opening;
      closing = bankTotals[state.activeBank].closing;
    }
    opening = C.roundMoney(opening);
    closing = C.roundMoney(closing);

    const periodLabel = C.monthLabel(state.selectedMonth);
    const bankLabel = state.activeBank === "ALL" ? "All 3 Banks" : state.activeBank;

    el.kpiGrid.innerHTML = `
      <div class="kpi-card">
        <div class="kpi-top">
          <span class="kpi-label">${state.activeBank === "ALL" ? "Total Balance" : "Closing Balance"}</span>
          <button type="button" class="kpi-edit-link" id="editOpeningQuickBtn">Opening</button>
        </div>
        <div class="kpi-value tabular">${C.escapeHtml(C.formatINR(closing))}</div>
        <div class="kpi-sub tabular">${C.escapeHtml(bankLabel)} · Open ${C.escapeHtml(C.formatShortINR(opening))}</div>
      </div>

      <div class="kpi-card">
        <div class="kpi-top"><span class="kpi-label">Income</span></div>
        <div class="kpi-value income tabular">${C.escapeHtml(C.formatINR(income))}</div>
        <div class="kpi-sub">${C.escapeHtml(periodLabel)}</div>
      </div>

      <div class="kpi-card">
        <div class="kpi-top"><span class="kpi-label">Expenses</span></div>
        <div class="kpi-value expense tabular">${C.escapeHtml(C.formatINR(expense))}</div>
        <div class="kpi-sub">${C.escapeHtml(periodLabel)}</div>
      </div>

      <div class="kpi-card">
        <div class="kpi-top"><span class="kpi-label">Net Cashflow</span></div>
        <div class="kpi-value tabular ${net >= 0 ? "income" : "expense"}">${C.escapeHtml(C.formatINR(net, { sign: true }))}</div>
        <div class="kpi-sub">${savingsRate !== null ? `Savings rate: ${savingsRate}%` : "No income in period"}</div>
      </div>
    `;

    const quickBtn = $("editOpeningQuickBtn");
    if (quickBtn) quickBtn.addEventListener("click", openOpeningModal);
  }

  function renderBankStrip(bankTotals) {
    if (state.activeBank !== "ALL") {
      el.bankStrip.classList.add("hidden");
      return;
    }
    el.bankStrip.classList.remove("hidden");
    el.bankStrip.innerHTML = C.BANKS.map((bank) => {
      const t = bankTotals[bank.id];
      return `
        <button type="button" class="bank-card" data-jump-bank="${C.escapeHtml(bank.id)}">
          <div class="bank-card-head">
            <span class="bank-card-name">
              <span class="bank-dot" style="background:${bank.color}"></span>
              ${C.escapeHtml(bank.name)}
            </span>
            <span class="pill-tag">${t.count} row${t.count === 1 ? "" : "s"}</span>
          </div>
          <div class="bank-card-bal tabular">${C.escapeHtml(C.formatINR(t.closing))}</div>
          <div class="bank-card-meta tabular">
            <span style="color:var(--income)">+${C.escapeHtml(C.formatShortINR(t.income))}</span>
            <span style="color:var(--expense)">-${C.escapeHtml(C.formatShortINR(t.expense))}</span>
            <span>Open ${C.escapeHtml(C.formatShortINR(t.opening))}</span>
          </div>
        </button>
      `;
    }).join("");
  }

  function renderCategoryFilterOptions() {
    const cats = new Set();
    for (const tx of scopedTransactions()) {
      if (tx.category) cats.add(tx.category);
    }
    const sorted = [...cats].sort();
    const prev = state.categoryFilter;
    el.categoryFilter.innerHTML =
      `<option value="all">All Categories</option>` +
      sorted.map((c) => `<option value="${C.escapeHtml(c)}">${C.escapeHtml(c)}</option>`).join("");
    el.categoryFilter.value = sorted.includes(prev) ? prev : "all";
    state.categoryFilter = el.categoryFilter.value;
  }

  function renderLedger(runningBalances) {
    const showBankCol = state.activeBank === "ALL";
    const q = state.search.trim().toLowerCase();

    const filtered = periodTransactions()
      .filter((tx) => {
        if (state.typeFilter !== "all" && tx.type !== state.typeFilter) return false;
        if (state.categoryFilter !== "all" && tx.category !== state.categoryFilter) return false;
        if (q) {
          const hay = `${tx.description} ${tx.category} ${tx.bank} ${tx.mode} ${tx.notes}`.toLowerCase();
          if (!hay.includes(q)) return false;
        }
        return true;
      })
      .sort((a, b) => {
        // Newest first in UI table (running balance is still chronological!)
        if (a.date !== b.date) return b.date.localeCompare(a.date);
        return (b.createdAt || "").localeCompare(a.createdAt || "");
      });

    el.ledgerTitle.textContent =
      state.activeBank === "ALL"
        ? `Transactions (${filtered.length})`
        : `${state.activeBank} Sheet (${filtered.length})`;

    // Table header
    el.ledgerTableHead.innerHTML = `
      <th>Date</th>
      ${showBankCol ? "<th>Bank</th>" : ""}
      <th>Description</th>
      <th>Category</th>
      <th>Mode</th>
      <th class="num">Income (₹)</th>
      <th class="num">Expense (₹)</th>
      <th class="num">Balance (₹)</th>
      <th class="num">Actions</th>
    `;

    if (filtered.length === 0) {
      el.ledgerTableBody.innerHTML = "";
      el.ledgerMobileList.innerHTML = "";
      el.ledgerEmpty.classList.remove("hidden");
      el.ledgerEmpty.innerHTML = `
        <h4>No entries match this view</h4>
        <p>${state.transactions.length === 0 ? "Start by adding your first income or expense entry." : "Try switching to another month, bank tab, or clearing filters."}</p>
        <div style="display:flex;gap:8px;justify-content:center;flex-wrap:wrap">
          <button type="button" class="btn btn-income btn-sm" id="emptyAddIncomeBtn">+ Add Income</button>
          <button type="button" class="btn btn-expense btn-sm" id="emptyAddExpenseBtn">− Add Expense</button>
          ${state.selectedMonth !== "all" && state.transactions.length > 0 ? `<button type="button" class="btn btn-secondary btn-sm" id="emptyShowAllBtn">Show All Months</button>` : ""}
        </div>
      `;
      const bi = $("emptyAddIncomeBtn");
      const be = $("emptyAddExpenseBtn");
      const ba = $("emptyShowAllBtn");
      if (bi) bi.addEventListener("click", () => openTxModal("Income"));
      if (be) be.addEventListener("click", () => openTxModal("Expense"));
      if (ba) ba.addEventListener("click", () => {
        state.selectedMonth = "all";
        renderAll();
      });
      return;
    }

    el.ledgerEmpty.classList.add("hidden");

    // Desktop table rows
    el.ledgerTableBody.innerHTML = filtered
      .map((tx) => {
        const isInc = tx.type === "Income";
        const bank = C.BANK_MAP[tx.bank] || { color: "#64748b", name: tx.bank };
        const bal = runningBalances.get(tx.id) ?? 0;
        return `
          <tr>
            <td class="tabular" style="white-space:nowrap">${C.escapeHtml(C.formatDisplayDate(tx.date))}</td>
            ${showBankCol ? `<td><span class="pill-tag"><span class="bank-dot" style="background:${bank.color}"></span>${C.escapeHtml(bank.name)}</span></td>` : ""}
            <td>
              <div class="tx-desc">${C.escapeHtml(tx.description)}</div>
              ${tx.notes ? `<div class="tx-note">${C.escapeHtml(tx.notes)}</div>` : ""}
            </td>
            <td><span class="pill-tag">${C.escapeHtml(tx.category)}</span></td>
            <td style="color:var(--text-muted);white-space:nowrap">${C.escapeHtml(tx.mode || "")}</td>
            <td class="num tabular ${isInc ? "amount-income" : ""}">${isInc ? C.escapeHtml(C.formatINR(tx.amount)) : "—"}</td>
            <td class="num tabular ${!isInc ? "amount-expense" : ""}">${!isInc ? C.escapeHtml(C.formatINR(tx.amount)) : "—"}</td>
            <td class="num tabular" style="font-weight:700">${C.escapeHtml(C.formatINR(bal))}</td>
            <td class="num">
              <div class="row-actions">
                <button type="button" class="icon-btn" style="width:30px;height:30px" data-edit-id="${C.escapeHtml(tx.id)}" title="Edit" aria-label="Edit transaction">
                  <svg style="width:14px;height:14px" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M12 20h9"/><path d="M16.5 3.5a2.12 2.12 0 1 1 3 3L7 19l-4 1 1-4Z"/></svg>
                </button>
              </div>
            </td>
          </tr>
        `;
      })
      .join("");

    // Mobile cards
    el.ledgerMobileList.innerHTML = filtered
      .map((tx) => {
        const isInc = tx.type === "Income";
        const bank = C.BANK_MAP[tx.bank] || { color: "#64748b", name: tx.bank };
        const bal = runningBalances.get(tx.id) ?? 0;
        return `
          <button type="button" class="tx-mobile-item" data-edit-id="${C.escapeHtml(tx.id)}">
            <div class="tx-mobile-left">
              <div class="tx-mobile-title">${C.escapeHtml(tx.description)}</div>
              <div class="tx-mobile-meta">
                <span>${C.escapeHtml(C.formatDisplayDate(tx.date))}</span>
                <span>•</span>
                <span style="display:inline-flex;align-items:center;gap:4px"><span class="bank-dot" style="background:${bank.color};width:6px;height:6px"></span>${C.escapeHtml(bank.name)}</span>
                <span>•</span>
                <span>${C.escapeHtml(tx.category)}</span>
              </div>
            </div>
            <div class="tx-mobile-right">
              <div class="tx-mobile-amount tabular ${isInc ? "amount-income" : "amount-expense"}">${isInc ? "+" : "−"}${C.escapeHtml(C.formatINR(tx.amount))}</div>
              <div class="tx-mobile-bal tabular">Bal ${C.escapeHtml(C.formatShortINR(bal))}</div>
            </div>
          </button>
        `;
      })
      .join("");
  }

  function renderAll() {
    renderTopbar();

    const inApp = state.mode !== "welcome";
    el.welcomeView.classList.toggle("hidden", inApp);
    el.appView.classList.toggle("hidden", !inApp);
    el.mobileFabBar.classList.toggle("hidden", !inApp);

    if (!inApp) {
      el.alertBanner.className = "banner hidden";
      const hasSaved = D.isConfigured();
      el.welcomeConnectDriveLabel.textContent = hasSaved ? "Sign in with Google" : "Connect Google Drive";
      el.welcomeDriveSettingsBtn.classList.toggle("hidden", !hasSaved);
      return;
    }

    renderBanner();
    renderBankTabs();

    el.monthLabelText.textContent = C.monthLabel(state.selectedMonth);
    el.allMonthsBtn.classList.toggle("active", state.selectedMonth === "all");

    const bankTotals = X.computeBankTotals(state.transactions, state.openingBalances);
    const runningBalances = computeRunningBalancesMap();

    renderKPIs(bankTotals);
    renderBankStrip(bankTotals);

    // Charts
    Charts.renderTrendChart(el.trendChart, X.buildMonthlyStats(scopedTransactions()));
    const donutStats = X.buildCategoryStats(periodTransactions(), state.donutType);
    Charts.renderDonutChart(el.donutChart, donutStats, state.donutType);
    el.donutTypeToggle.querySelectorAll("button").forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.donutType === state.donutType);
    });

    renderCategoryFilterOptions();
    renderLedger(runningBalances);

    if (state.mode === "drive") {
      const syncedStr = D.lastSyncedAt
        ? new Date(D.lastSyncedAt).toLocaleTimeString("en-IN", { hour: "2-digit", minute: "2-digit" })
        : "";
      el.sourceLabel.textContent = `Drive: ${D.actualFileName}${syncedStr ? ` · Synced ${syncedStr}` : ""}`;
    } else {
      el.sourceLabel.textContent = `Local: ${state.localFileName}`;
    }
  }

  /* ---------------- Transaction Modal ---------------- */
  let currentModalType = "Expense";

  function populateCategorySelect(type, selected = "") {
    const list = type === "Income" ? C.INCOME_CATEGORIES : C.EXPENSE_CATEGORIES;
    const options = [...list];
    if (selected && !options.includes(selected)) options.unshift(selected);
    el.txCategoryInput.innerHTML = options
      .map((cat) => `<option value="${C.escapeHtml(cat)}">${C.escapeHtml(cat)}</option>`)
      .join("");
    if (selected) el.txCategoryInput.value = selected;
  }

  function setModalTxType(type, preserveCat = false) {
    currentModalType = type === "Income" ? "Income" : "Expense";
    el.txTypeIncomeBtn.className = currentModalType === "Income" ? "active-income" : "";
    el.txTypeExpenseBtn.className = currentModalType === "Expense" ? "active-expense" : "";
    populateCategorySelect(currentModalType, preserveCat ? el.txCategoryInput.value : "");
    el.txSaveBtn.className = `btn ${currentModalType === "Income" ? "btn-income" : "btn-expense"}`;
  }

  function openTxModal(type = "Expense", existingTx = null) {
    // Static dropdowns
    el.txBankInput.innerHTML = C.BANKS.map(
      (b) => `<option value="${C.escapeHtml(b.id)}">${C.escapeHtml(b.name)} (${C.escapeHtml(b.fullName)})</option>`
    ).join("");
    el.txModeInput.innerHTML = C.PAYMENT_MODES.map(
      (m) => `<option value="${C.escapeHtml(m)}">${C.escapeHtml(m)}</option>`
    ).join("");

    if (existingTx) {
      el.txModalTitle.textContent = "Edit Entry";
      el.txIdInput.value = existingTx.id;
      el.txAmountInput.value = existingTx.amount;
      el.txBankInput.value = existingTx.bank;
      el.txDateInput.value = existingTx.date;
      el.txModeInput.value = C.PAYMENT_MODES.includes(existingTx.mode) ? existingTx.mode : "Other";
      el.txDescInput.value = existingTx.description;
      el.txNotesInput.value = existingTx.notes || "";
      setModalTxType(existingTx.type);
      populateCategorySelect(existingTx.type, existingTx.category);
      el.txDeleteBtn.classList.remove("hidden");
      el.txSaveBtn.textContent = state.mode === "drive" ? "Update & Sync" : "Update Entry";
    } else {
      el.txModalTitle.textContent = type === "Income" ? "Add Income" : "Add Expense";
      el.txIdInput.value = "";
      el.txAmountInput.value = "";
      el.txBankInput.value = state.activeBank === "ALL" ? C.BANKS[0].id : state.activeBank;
      el.txDateInput.value = C.todayISO();
      el.txModeInput.value = "UPI";
      el.txDescInput.value = "";
      el.txNotesInput.value = "";
      setModalTxType(type);
      el.txDeleteBtn.classList.add("hidden");
      el.txSaveBtn.textContent = state.mode === "drive" ? "Save & Sync" : "Save Entry";
    }

    openModal("txModal");
    setTimeout(() => el.txAmountInput.focus(), 60);
  }

  async function handleTxSubmit(e) {
    e.preventDefault();
    const amount = C.roundMoney(parseFloat(el.txAmountInput.value));
    if (!Number.isFinite(amount) || amount <= 0) {
      toast("Enter an amount greater than 0.", "error");
      return;
    }

    const id = el.txIdInput.value.trim();
    const record = {
      id: id || C.generateId(),
      bank: el.txBankInput.value,
      date: el.txDateInput.value || C.todayISO(),
      type: currentModalType,
      category: el.txCategoryInput.value,
      mode: el.txModeInput.value,
      description: el.txDescInput.value.trim(),
      notes: el.txNotesInput.value.trim(),
      amount,
      createdAt: id
        ? (state.transactions.find((t) => t.id === id)?.createdAt || new Date().toISOString())
        : new Date().toISOString(),
    };

    if (!record.description) {
      toast("Please enter a short description.", "error");
      return;
    }

    if (id) {
      const idx = state.transactions.findIndex((t) => t.id === id);
      if (idx !== -1) state.transactions[idx] = record;
    } else {
      state.transactions.push(record);
    }

    // Jump selectedMonth if user added an entry outside the filtered month
    if (state.selectedMonth !== "all" && !record.date.startsWith(state.selectedMonth)) {
      state.selectedMonth = record.date.slice(0, 7);
    }

    state.transactions = C.sortTransactions(state.transactions);
    closeModal("txModal");
    renderAll();

    await saveToDriveIfConnected();
  }

  async function handleTxDelete() {
    const id = el.txIdInput.value.trim();
    if (!id) return;
    const tx = state.transactions.find((t) => t.id === id);
    if (!tx) return;
    if (!global.confirm(`Delete "${tx.description}" (${C.formatINR(tx.amount)}) from ${tx.bank}?`)) {
      return;
    }
    state.transactions = state.transactions.filter((t) => t.id !== id);
    closeModal("txModal");
    renderAll();
    await saveToDriveIfConnected();
  }

  /* ---------------- Opening Balances Modal ---------------- */
  function openOpeningModal() {
    el.openingFields.innerHTML = C.BANKS.map(
      (bank) => `
      <div class="opening-row">
        <label class="opening-row-label" for="open_${C.escapeHtml(bank.id.replace(/\s+/g, "_"))}">
          <span class="bank-dot" style="background:${bank.color}"></span>
          ${C.escapeHtml(bank.name)}
        </label>
        <input
          id="open_${C.escapeHtml(bank.id.replace(/\s+/g, "_"))}"
          data-opening-bank="${C.escapeHtml(bank.id)}"
          class="tabular"
          type="number"
          step="0.01"
          inputmode="decimal"
          value="${C.roundMoney(state.openingBalances[bank.id] || 0)}"
        />
      </div>`
    ).join("");
    openModal("openingModal");
  }

  async function handleOpeningSubmit(e) {
    e.preventDefault();
    el.openingFields.querySelectorAll("input[data-opening-bank]").forEach((inp) => {
      const bankId = inp.dataset.openingBank;
      const val = parseFloat(inp.value);
      state.openingBalances[bankId] = Number.isFinite(val) ? C.roundMoney(val) : 0;
    });
    closeModal("openingModal");
    renderAll();
    await saveToDriveIfConnected();
  }

  /* ---------------- Google Drive Modal ---------------- */
  function openDriveModal() {
    el.driveClientIdInput.value = D.clientId || "";
    el.driveFileLinkInput.value = D.fileId || "";
    el.driveFolderInput.value = D.folderName || "SpendVibe";
    el.driveFileNameInput.value = D.fileName || "SpendVibe.xlsx";
    el.driveFullScopeInput.checked = Boolean(D.useFullScope);
    el.originDisplay.textContent = global.location.origin;

    const connected = state.mode === "drive" && Boolean(D.fileId);
    const hasSaved = D.isConfigured();
    el.driveActionsRow.classList.toggle("hidden", !(connected || hasSaved));
    el.driveOpenLink.classList.toggle("hidden", !connected);
    el.drivePullBtn.classList.toggle("hidden", !connected);
    el.drivePushBtn.classList.toggle("hidden", !connected);
    el.driveDisconnectBtn.classList.toggle("hidden", !connected);
    el.driveForgetBtn.classList.toggle("hidden", !hasSaved);
    el.driveConnectedBox.classList.toggle("hidden", !connected);

    if (connected) {
      el.driveOpenLink.href = D.webViewLink || `https://drive.google.com/file/d/${D.fileId}/view`;
      el.driveConnectedBox.innerHTML = `
        <strong>${D.hasValidToken() ? "Connected" : "Session Expired"}</strong>
        ${D.accountEmail ? ` as <code>${C.escapeHtml(D.accountEmail)}</code>` : ""}<br />
        Workbook: <code>${C.escapeHtml(D.actualFileName)}</code>
        ${D.lastSyncedAt ? `<br />Last synced: ${C.escapeHtml(new Date(D.lastSyncedAt).toLocaleString("en-IN"))}` : ""}
      `;
    }

    el.driveConnectSubmitBtn.textContent =
      connected && !D.hasValidToken() ? "Reconnect & Pull" : (connected ? "Re-sync with Drive" : "Sign in & Pull .xlsx");

    openModal("driveModal");
  }

  async function handleDriveConnect() {
    try {
      D.setConfig({
        clientId: el.driveClientIdInput.value,
        fileInput: el.driveFileLinkInput.value,
        folderName: el.driveFolderInput.value,
        fileName: el.driveFileNameInput.value,
        useFullScope: el.driveFullScopeInput.checked,
      });
    } catch (err) {
      toast(err.message, "error", 4500);
      return;
    }

    if (!D.isConfigured()) {
      toast("Paste your Google OAuth Web Client ID first.", "error", 4000);
      el.driveClientIdInput.focus();
      return;
    }

    const btn = el.driveConnectSubmitBtn;
    const origText = btn.textContent;
    btn.disabled = true;
    btn.textContent = "Connecting...";
    setSyncing(true);

    try {
      if (!D.hasValidToken() || D.tokenScope !== D.getDesiredScope()) {
        await D.requestToken({ prompt: "consent" });
      }
      const { buffer, created } = await D.connectAndPull(() => X.buildWorkbookBuffer({
        openingBalances: state.openingBalances,
        transactions: state.transactions,
      }));
      const parsed = await X.parseWorkbookBuffer(buffer);
      state.mode = "drive";
      state.openingBalances = parsed.openingBalances;
      state.transactions = parsed.transactions;
      state.warnings = parsed.warnings;
      state.dirty = false;
      state.conflict = false;
      state.authExpired = false;
      pickInitialMonth();
      closeModal("driveModal");
      toast(
        created
          ? `Created ${D.actualFileName} in Google Drive!`
          : `Loaded ${parsed.transactions.length} entries from ${D.actualFileName}`,
        "success",
        3400
      );
    } catch (err) {
      toast(err.message || "Could not connect to Google Drive.", "error", 5500);
    } finally {
      btn.disabled = false;
      btn.textContent = origText;
      setSyncing(false);
      renderAll();
    }
  }

  async function reconnectDrive() {
    if (!D.isConfigured()) {
      openDriveModal();
      return;
    }
    setSyncing(true);
    try {
      await D.requestToken({ prompt: "" });
      state.authExpired = false;
      if (state.dirty) {
        await saveToDriveIfConnected();
      } else {
        await pullFromDrive();
      }
    } catch (err) {
      toast(err.message || "Could not reconnect.", "error", 4500);
      openDriveModal();
    } finally {
      setSyncing(false);
      renderAll();
    }
  }

  function disconnectDrive() {
    D.resetSession({ clearConfig: false });
    state.mode = "welcome";
    state.transactions = [];
    state.openingBalances = { SBI: 0, HDFC: 0, "Janata Sahakari": 0 };
    state.dirty = false;
    state.conflict = false;
    state.authExpired = false;
    state.warnings = [];
    closeModal("driveModal");
    renderAll();
    toast("Disconnected & cleared all data from memory.", "default", 3000);
  }

  /* ---------------- Statement / .xlsx Import Modal ---------------- */
  function resetImportModalUI() {
    state.importState = { fileName: "", rows: [], filter: "all" };
    el.importDropzone.classList.remove("hidden");
    el.importPreviewSection.classList.add("hidden");
    el.importChooseAnotherBtn.classList.add("hidden");
    el.importDropTitle.textContent = "Tap to choose or drag & drop a file";
    el.importDropHint.textContent = "Supports .xlsx and .csv • Parsed strictly in memory";
    el.importConfirmBtn.disabled = true;
    el.importConfirmBtn.textContent = "Import 0 Entries";
    el.importBulkBankSelect.innerHTML = C.BANKS.map(
      (b) => `<option value="${C.escapeHtml(b.id)}">${C.escapeHtml(b.name)}</option>`
    ).join("");
    el.importBulkBankSelect.value = state.activeBank === "ALL" ? C.BANKS[0].id : state.activeBank;
  }

  function openImportModal() {
    resetImportModalUI();
    openModal("importModal");
  }

  function recheckImportDuplicates() {
    const prevSelection = new Map(state.importState.rows.map((r) => [r.tempId, r.selected]));
    const prevStatus = new Map(state.importState.rows.map((r) => [r.tempId, r.dupStatus]));
    const retagged = I.tagDuplicates(state.importState.rows, state.transactions);
    state.importState.rows = retagged.map((r) => {
      // If status changed (e.g. switched bank), adopt recommended checkbox state; otherwise keep user's choice
      if (prevStatus.get(r.tempId) === r.dupStatus && prevSelection.has(r.tempId)) {
        return { ...r, selected: prevSelection.get(r.tempId) };
      }
      return r;
    });
  }

  function categoryOptionsHtml(type, selected) {
    const list = type === "Income" ? C.INCOME_CATEGORIES : C.EXPENSE_CATEGORIES;
    const opts = selected && !list.includes(selected) ? [selected, ...list] : list;
    return opts
      .map((cat) => `<option value="${C.escapeHtml(cat)}" ${cat === selected ? "selected" : ""}>${C.escapeHtml(cat)}</option>`)
      .join("");
  }

  function bankOptionsHtml(selected) {
    return C.BANKS.map(
      (b) => `<option value="${C.escapeHtml(b.id)}" ${b.id === selected ? "selected" : ""}>${C.escapeHtml(b.name)}</option>`
    ).join("");
  }

  function renderImportPreview() {
    const rows = state.importState.rows;
    const filter = state.importState.filter;

    const total = rows.length;
    const newCount = rows.filter((r) => r.dupStatus !== "duplicate").length;
    const dupCount = rows.filter((r) => r.dupStatus === "duplicate").length;
    const selectedRows = rows.filter((r) => r.selected);
    const selInc = C.roundMoney(selectedRows.filter((r) => r.type === "Income").reduce((s, r) => s + r.amount, 0));
    const selExp = C.roundMoney(selectedRows.filter((r) => r.type === "Expense").reduce((s, r) => s + r.amount, 0));

    el.importSummaryBar.innerHTML = `
      <span class="import-stat">${C.escapeHtml(state.importState.fileName)} · ${total} found</span>
      <span class="import-stat new">${newCount} new</span>
      ${dupCount > 0 ? `<span class="import-stat dup">${dupCount} duplicate${dupCount === 1 ? "" : "s"}</span>` : ""}
      <span class="import-stat inc tabular">+${C.escapeHtml(C.formatShortINR(selInc))}</span>
      <span class="import-stat exp tabular">−${C.escapeHtml(C.formatShortINR(selExp))}</span>
    `;

    el.importFilterToggle.querySelectorAll("button").forEach((b) => {
      b.classList.toggle("active", b.dataset.impFilter === filter);
    });

    el.importConfirmBtn.disabled = selectedRows.length === 0;
    el.importConfirmBtn.textContent = `Import ${selectedRows.length} Entr${selectedRows.length === 1 ? "y" : "ies"}`;

    const visible = rows.filter((r) => {
      if (filter === "new") return r.dupStatus !== "duplicate";
      if (filter === "duplicate") return r.dupStatus === "duplicate";
      return true;
    });

    if (visible.length === 0) {
      el.importTableBody.innerHTML = `<tr><td colspan="7" style="text-align:center;padding:24px;color:var(--text-muted)">No rows in this filter.</td></tr>`;
      el.importMobileList.innerHTML = `<div class="empty-state" style="padding:24px 12px"><p style="margin:0">No rows in this filter.</p></div>`;
      return;
    }

    const statusBadge = (st) => {
      if (st === "duplicate") return `<span class="badge-status duplicate" title="Exact match already in your workbook">Duplicate</span>`;
      if (st === "similar") return `<span class="badge-status similar" title="Same bank & amount within ±2 days">Similar</span>`;
      return `<span class="badge-status new">New</span>`;
    };

    el.importTableBody.innerHTML = visible
      .map((r) => {
        const isInc = r.type === "Income";
        return `
          <tr class="${r.dupStatus === "duplicate" ? "row-dup" : ""}">
            <td><input type="checkbox" data-imp-check="${C.escapeHtml(r.tempId)}" ${r.selected ? "checked" : ""} aria-label="Select row" /></td>
            <td>${statusBadge(r.dupStatus)}</td>
            <td class="tabular" style="white-space:nowrap">${C.escapeHtml(C.formatDisplayDate(r.date))}</td>
            <td><select data-imp-bank="${C.escapeHtml(r.tempId)}" aria-label="Bank">${bankOptionsHtml(r.bank)}</select></td>
            <td>
              <div class="import-desc-cell" title="${C.escapeHtml(r.description)}">${C.escapeHtml(r.description)}</div>
              ${r.notes ? `<div class="import-subnote" title="${C.escapeHtml(r.notes)}">${C.escapeHtml(r.notes)}</div>` : ""}
            </td>
            <td><select data-imp-cat="${C.escapeHtml(r.tempId)}" aria-label="Category">${categoryOptionsHtml(r.type, r.category)}</select></td>
            <td class="num tabular ${isInc ? "amount-income" : "amount-expense"}">${isInc ? "+" : "−"}${C.escapeHtml(C.formatINR(r.amount))}</td>
          </tr>
        `;
      })
      .join("");

    el.importMobileList.innerHTML = visible
      .map((r) => {
        const isInc = r.type === "Income";
        return `
          <div class="import-card ${r.dupStatus === "duplicate" ? "row-dup" : ""}">
            <div class="import-card-top">
              <input type="checkbox" data-imp-check="${C.escapeHtml(r.tempId)}" ${r.selected ? "checked" : ""} aria-label="Select row" style="margin-top:2px" />
              <div class="import-card-info">
                <div class="import-card-title">${C.escapeHtml(r.description)}</div>
                <div class="import-card-meta">
                  ${statusBadge(r.dupStatus)}
                  <span class="tabular">${C.escapeHtml(C.formatDisplayDate(r.date))}</span>
                  <span>•</span>
                  <span>${C.escapeHtml(r.mode)}</span>
                </div>
              </div>
              <div class="tabular ${isInc ? "amount-income" : "amount-expense"}" style="font-weight:800;font-size:13.5px;white-space:nowrap">
                ${isInc ? "+" : "−"}${C.escapeHtml(C.formatINR(r.amount))}
              </div>
            </div>
            <div class="import-card-bottom">
              <select data-imp-bank="${C.escapeHtml(r.tempId)}" aria-label="Bank">${bankOptionsHtml(r.bank)}</select>
              <select data-imp-cat="${C.escapeHtml(r.tempId)}" aria-label="Category">${categoryOptionsHtml(r.type, r.category)}</select>
            </div>
          </div>
        `;
      })
      .join("");
  }

  async function processStatementFile(file) {
    if (!file) return;
    el.importDropTitle.textContent = "Reading file...";
    el.importDropHint.textContent = file.name;
    try {
      const defaultBank = state.activeBank === "ALL" ? C.BANKS[0].id : state.activeBank;
      const res = await I.parseUploadedFile(file, {
        defaultBank,
        existingTransactions: state.transactions,
      });
      state.importState = {
        fileName: res.fileName,
        rows: res.rows,
        filter: "all",
      };
      el.importBulkBankSelect.value = res.detectedBank;
      el.importDropzone.classList.add("hidden");
      el.importPreviewSection.classList.remove("hidden");
      el.importChooseAnotherBtn.classList.remove("hidden");
      renderImportPreview();
    } catch (err) {
      el.importDropTitle.textContent = "Tap to choose or drag & drop a file";
      el.importDropHint.textContent = "Supports .xlsx and .csv • Parsed strictly in memory";
      toast(err.message || "Could not parse statement file.", "error", 5500);
    }
  }

  async function handleStatementInputChange(e) {
    const file = e.target.files?.[0];
    e.target.value = "";
    if (file) await processStatementFile(file);
  }

  async function handleImportConfirm() {
    const chosen = state.importState.rows.filter((r) => r.selected);
    if (chosen.length === 0) return;

    const existingIds = new Set(state.transactions.map((t) => t.id));
    const addedMonths = new Set();

    const newRecords = chosen.map((r, idx) => {
      let id = r.sourceId && !existingIds.has(r.sourceId) ? r.sourceId : C.generateId();
      while (existingIds.has(id)) id = C.generateId();
      existingIds.add(id);
      addedMonths.add(r.date.slice(0, 7));

      return {
        id,
        bank: r.bank,
        date: r.date,
        type: r.type,
        category: r.category,
        mode: r.mode || "UPI",
        description: r.description,
        notes: r.notes || "",
        amount: C.roundMoney(r.amount),
        createdAt: `${r.date}T12:00:${String(idx % 60).padStart(2, "0")}.000Z`,
      };
    });

    state.transactions = C.sortTransactions([...state.transactions, ...newRecords]);

    if (addedMonths.size === 1) {
      state.selectedMonth = [...addedMonths][0];
    } else if (addedMonths.size > 1) {
      state.selectedMonth = "all";
    }

    closeModal("importModal");
    renderAll();

    const synced = await saveToDriveIfConnected({ quiet: true });
    toast(
      synced && state.mode === "drive"
        ? `Imported ${newRecords.length} entr${newRecords.length === 1 ? "y" : "ies"} & synced to Drive!`
        : `Imported ${newRecords.length} entr${newRecords.length === 1 ? "y" : "ies"} into memory.`,
      "success",
      3600
    );
  }

  function forgetDriveConfig() {
    if (!global.confirm("Remove saved Google Client ID and Drive file link from this browser?")) {
      return;
    }
    D.resetSession({ clearConfig: true });
    state.mode = "welcome";
    state.transactions = [];
    state.openingBalances = { SBI: 0, HDFC: 0, "Janata Sahakari": 0 };
    state.dirty = false;
    state.conflict = false;
    state.authExpired = false;
    state.warnings = [];
    closeModal("driveModal");
    renderAll();
    toast("Cleared saved Drive config & session token.", "default", 3000);
  }

  async function quickOneTapGoogleSignIn() {
    if (!D.isConfigured()) {
      openDriveModal();
      return;
    }
    const btn = el.welcomeConnectDriveBtn;
    btn.disabled = true;
    el.welcomeConnectDriveLabel.textContent = "Connecting...";
    setSyncing(true);
    try {
      await D.requestToken({ prompt: "" });
      const { buffer, created } = await D.connectAndPull(() => X.buildWorkbookBuffer({
        openingBalances: state.openingBalances,
        transactions: state.transactions,
      }));
      const parsed = await X.parseWorkbookBuffer(buffer);
      state.mode = "drive";
      state.openingBalances = parsed.openingBalances;
      state.transactions = parsed.transactions;
      state.warnings = parsed.warnings;
      state.dirty = false;
      state.conflict = false;
      state.authExpired = false;
      pickInitialMonth();
      toast(
        created
          ? `Created ${D.actualFileName} in Google Drive!`
          : `Loaded ${parsed.transactions.length} entries from ${D.actualFileName}`,
        "success",
        3000
      );
    } catch (err) {
      toast(err.message || "Could not sign in to Google Drive.", "error", 4500);
      openDriveModal();
    } finally {
      btn.disabled = false;
      setSyncing(false);
      renderAll();
    }
  }

  async function autoRestoreDriveSession() {
    if (!D.isConfigured() || !D.hasValidToken()) return;
    setSyncing(true);
    el.welcomeConnectDriveLabel.textContent = "Loading .xlsx...";
    try {
      const { buffer } = await D.connectAndPull(() => X.buildWorkbookBuffer({
        openingBalances: state.openingBalances,
        transactions: state.transactions,
      }));
      const parsed = await X.parseWorkbookBuffer(buffer);
      state.mode = "drive";
      state.openingBalances = parsed.openingBalances;
      state.transactions = parsed.transactions;
      state.warnings = parsed.warnings;
      state.dirty = false;
      state.conflict = false;
      state.authExpired = false;
      pickInitialMonth();
      toast(`Synced ${parsed.transactions.length} entries from Drive`, "success", 2200);
    } catch (err) {
      if (err.code !== "AUTH_EXPIRED") {
        toast(err.message || "Could not auto-pull from Drive. Sign in to reconnect.", "warning", 4200);
      }
      state.mode = "welcome";
    } finally {
      setSyncing(false);
      renderAll();
    }
  }

  /* ---------------- Local .xlsx Mode ---------------- */
  async function handleLocalFileSelected(e) {
    const file = e.target.files?.[0];
    e.target.value = "";
    if (!file) return;
    try {
      const buffer = await file.arrayBuffer();
      const parsed = await X.parseWorkbookBuffer(buffer);
      state.mode = "local";
      state.localFileName = file.name.endsWith(".xlsx") ? file.name : "SpendVibe.xlsx";
      state.openingBalances = parsed.openingBalances;
      state.transactions = parsed.transactions;
      state.warnings = parsed.warnings;
      state.dirty = false;
      state.conflict = false;
      state.authExpired = false;
      pickInitialMonth();
      renderAll();
      toast(`Loaded ${parsed.transactions.length} entries from ${file.name}`, "success", 3000);
    } catch (err) {
      toast(`Could not read .xlsx: ${err.message}`, "error", 5000);
    }
  }

  function startBlankWorkbook() {
    state.mode = "local";
    state.localFileName = "SpendVibe.xlsx";
    state.openingBalances = { SBI: 0, HDFC: 0, "Janata Sahakari": 0 };
    state.transactions = [];
    state.selectedMonth = C.currentMonthKey();
    state.activeBank = "ALL";
    state.dirty = false;
    state.conflict = false;
    state.authExpired = false;
    state.warnings = [];
    renderAll();
    toast("Started a blank 4-sheet workbook in memory.", "success", 2800);
  }

  /* ---------------- Event Binding ---------------- */
  function bindEvents() {
    el.themeToggleBtn.addEventListener("click", toggleTheme);
    el.driveStatusBtn.addEventListener("click", openDriveModal);
    el.refreshBtn.addEventListener("click", () => pullFromDrive());
    el.importHeaderBtn.addEventListener("click", openImportModal);
    el.ledgerImportBtn.addEventListener("click", openImportModal);
    el.downloadBtn.addEventListener("click", downloadCurrentWorkbook);

    el.welcomeConnectDriveBtn.addEventListener("click", () => {
      if (D.isConfigured()) quickOneTapGoogleSignIn();
      else openDriveModal();
    });
    el.welcomeDriveSettingsBtn.addEventListener("click", openDriveModal);
    el.welcomeOpenLocalBtn.addEventListener("click", () => el.localFileInput.click());
    el.welcomeBlankBtn.addEventListener("click", startBlankWorkbook);
    el.localFileInput.addEventListener("change", handleLocalFileSelected);
    el.statementFileInput.addEventListener("change", handleStatementInputChange);

    // Bank tabs delegation
    el.bankTabs.addEventListener("click", (e) => {
      const btn = e.target.closest("[data-bank]");
      if (!btn) return;
      state.activeBank = btn.dataset.bank;
      renderAll();
    });

    // Bank mini card jump
    el.bankStrip.addEventListener("click", (e) => {
      const card = e.target.closest("[data-jump-bank]");
      if (!card) return;
      state.activeBank = card.dataset.jumpBank;
      renderAll();
    });

    // Month picker
    el.prevMonthBtn.addEventListener("click", () => {
      state.selectedMonth = C.shiftMonth(state.selectedMonth, -1);
      renderAll();
    });
    el.nextMonthBtn.addEventListener("click", () => {
      state.selectedMonth = C.shiftMonth(state.selectedMonth, 1);
      renderAll();
    });
    el.allMonthsBtn.addEventListener("click", () => {
      state.selectedMonth = state.selectedMonth === "all" ? C.currentMonthKey() : "all";
      renderAll();
    });

    // Add Income / Expense CTAs
    el.desktopAddIncomeBtn.addEventListener("click", () => openTxModal("Income"));
    el.desktopAddExpenseBtn.addEventListener("click", () => openTxModal("Expense"));
    el.mobileAddIncomeBtn.addEventListener("click", () => openTxModal("Income"));
    el.mobileAddExpenseBtn.addEventListener("click", () => openTxModal("Expense"));

    // Donut type toggle
    el.donutTypeToggle.addEventListener("click", (e) => {
      const btn = e.target.closest("[data-donut-type]");
      if (!btn) return;
      state.donutType = btn.dataset.donutType;
      renderAll();
    });

    // Filters
    el.searchInput.addEventListener("input", () => {
      state.search = el.searchInput.value;
      renderLedger(computeRunningBalancesMap());
    });
    el.typeFilter.addEventListener("change", () => {
      state.typeFilter = el.typeFilter.value;
      renderLedger(computeRunningBalancesMap());
    });
    el.categoryFilter.addEventListener("change", () => {
      state.categoryFilter = el.categoryFilter.value;
      renderLedger(computeRunningBalancesMap());
    });

    // Edit transaction delegation (desktop + mobile)
    const onEditClick = (e) => {
      const target = e.target.closest("[data-edit-id]");
      if (!target) return;
      const tx = state.transactions.find((t) => t.id === target.dataset.editId);
      if (tx) openTxModal(tx.type, tx);
    };
    el.ledgerTableBody.addEventListener("click", onEditClick);
    el.ledgerMobileList.addEventListener("click", onEditClick);

    // Footer links
    el.footerOpeningBtn.addEventListener("click", openOpeningModal);
    el.footerStatementBtn.addEventListener("click", openImportModal);
    el.footerImportBtn.addEventListener("click", () => el.localFileInput.click());
    el.footerDownloadBtn.addEventListener("click", downloadCurrentWorkbook);
    el.footerDriveBtn.addEventListener("click", openDriveModal);

    // Import statement modal
    el.importDropzone.addEventListener("click", () => el.statementFileInput.click());
    el.importDropzone.addEventListener("keydown", (e) => {
      if (e.key === "Enter" || e.key === " ") {
        e.preventDefault();
        el.statementFileInput.click();
      }
    });
    el.importDropzone.addEventListener("dragover", (e) => {
      e.preventDefault();
      el.importDropzone.classList.add("dragover");
    });
    el.importDropzone.addEventListener("dragleave", () => {
      el.importDropzone.classList.remove("dragover");
    });
    el.importDropzone.addEventListener("drop", async (e) => {
      e.preventDefault();
      el.importDropzone.classList.remove("dragover");
      const file = e.dataTransfer?.files?.[0];
      if (file) await processStatementFile(file);
    });
    el.importChooseAnotherBtn.addEventListener("click", () => {
      el.statementFileInput.click();
    });
    el.importFilterToggle.addEventListener("click", (e) => {
      const btn = e.target.closest("[data-imp-filter]");
      if (!btn) return;
      state.importState.filter = btn.dataset.impFilter;
      renderImportPreview();
    });
    el.importSelectNewBtn.addEventListener("click", () => {
      state.importState.rows.forEach((r) => {
        r.selected = r.dupStatus !== "duplicate";
      });
      renderImportPreview();
    });
    el.importSelectNoneBtn.addEventListener("click", () => {
      state.importState.rows.forEach((r) => {
        r.selected = false;
      });
      renderImportPreview();
    });
    el.importApplyBankBtn.addEventListener("click", () => {
      const bank = el.importBulkBankSelect.value;
      state.importState.rows.forEach((r) => {
        r.bank = bank;
      });
      recheckImportDuplicates();
      renderImportPreview();
    });
    el.importConfirmBtn.addEventListener("click", handleImportConfirm);

    const onImportPreviewChange = (e) => {
      const chk = e.target.closest("[data-imp-check]");
      if (chk) {
        const row = state.importState.rows.find((r) => r.tempId === chk.dataset.impCheck);
        if (row) row.selected = chk.checked;
        renderImportPreview();
        return;
      }
      const bankSel = e.target.closest("[data-imp-bank]");
      if (bankSel) {
        const row = state.importState.rows.find((r) => r.tempId === bankSel.dataset.impBank);
        if (row) {
          row.bank = bankSel.value;
          recheckImportDuplicates();
          renderImportPreview();
        }
        return;
      }
      const catSel = e.target.closest("[data-imp-cat]");
      if (catSel) {
        const row = state.importState.rows.find((r) => r.tempId === catSel.dataset.impCat);
        if (row) row.category = catSel.value;
      }
    };
    el.importTableBody.addEventListener("change", onImportPreviewChange);
    el.importMobileList.addEventListener("change", onImportPreviewChange);

    // Transaction modal
    el.txTypeIncomeBtn.addEventListener("click", () => setModalTxType("Income"));
    el.txTypeExpenseBtn.addEventListener("click", () => setModalTxType("Expense"));
    el.txForm.addEventListener("submit", handleTxSubmit);
    el.txDeleteBtn.addEventListener("click", handleTxDelete);

    // Opening balances modal
    el.openingForm.addEventListener("submit", handleOpeningSubmit);

    // Drive modal
    el.driveConnectSubmitBtn.addEventListener("click", handleDriveConnect);
    el.drivePullBtn.addEventListener("click", () => {
      closeModal("driveModal");
      pullFromDrive();
    });
    el.drivePushBtn.addEventListener("click", async () => {
      closeModal("driveModal");
      await saveToDriveIfConnected({ force: false });
    });
    el.driveDisconnectBtn.addEventListener("click", disconnectDrive);
    el.driveForgetBtn.addEventListener("click", forgetDriveConfig);
    el.copyOriginBtn.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(global.location.origin);
        toast("Copied origin URL!", "success", 1800);
      } catch {
        toast("Copy manually from the box above.", "warning", 2200);
      }
    });

    // Modal close buttons & backdrop click
    document.querySelectorAll("[data-close-modal]").forEach((btn) => {
      btn.addEventListener("click", () => closeModal(btn.dataset.closeModal));
    });
    document.querySelectorAll(".modal-backdrop").forEach((backdrop) => {
      backdrop.addEventListener("click", (e) => {
        if (e.target === backdrop) backdrop.classList.add("hidden");
      });
    });

    // Keyboard Escape closes open modal
    document.addEventListener("keydown", (e) => {
      if (e.key === "Escape") {
        document.querySelectorAll(".modal-backdrop:not(.hidden)").forEach((m) => m.classList.add("hidden"));
      }
    });

    // Warn before closing tab with unsaved changes
    global.addEventListener("beforeunload", (e) => {
      if (state.dirty && state.transactions.length > 0) {
        e.preventDefault();
        e.returnValue = "";
      }
    });
  }

  function init() {
    cacheElements();
    applyTheme();
    bindEvents();
    renderAll();
    autoRestoreDriveSession();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})(window);
