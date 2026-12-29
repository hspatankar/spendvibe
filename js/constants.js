/**
 * Shared constants, bank definitions, categories, and pure helper functions.
 * Zero browser storage is accessed anywhere in SpendVibe.
 */
(function (global) {
  "use strict";

  const BANKS = [
    {
      id: "SBI",
      name: "SBI",
      fullName: "State Bank of India",
      color: "#2563eb",
      bgSoft: "rgba(37, 99, 235, 0.12)",
      excelHex: "FF2563EB",
      excelLightHex: "FFEFF6FF",
    },
    {
      id: "HDFC",
      name: "HDFC",
      fullName: "HDFC Bank",
      color: "#7c3aed",
      bgSoft: "rgba(124, 58, 237, 0.12)",
      excelHex: "FF7C3AED",
      excelLightHex: "FFF5F3FF",
    },
    {
      id: "Janata Sahakari",
      name: "Janata Sahakari",
      fullName: "Janata Sahakari Bank",
      color: "#0d9488",
      bgSoft: "rgba(13, 148, 136, 0.12)",
      excelHex: "FF0D9488",
      excelLightHex: "FFF0FDFA",
    },
  ];

  const BANK_MAP = Object.fromEntries(BANKS.map((b) => [b.id, b]));
  const BANK_NAMES = BANKS.map((b) => b.id);
  const SUMMARY_SHEET = "Summary";

  const INCOME_CATEGORIES = [
    "Salary",
    "Bank Interest",
    "Dividend",
    "Freelance",
    "Bonus",
    "Refund / Cashback",
    "Rental Income",
    "Transfer In",
    "Other Income",
  ];

  const EXPENSE_CATEGORIES = [
    "Food & Dining",
    "Groceries",
    "Bills & Utilities",
    "Rent",
    "Transport & Fuel",
    "Shopping",
    "Health & Medical",
    "EMI / Loan",
    "Investments",
    "Entertainment",
    "Travel",
    "Education",
    "Transfer Out",
    "Other Expense",
  ];

  const PAYMENT_MODES = [
    "UPI",
    "Net Banking",
    "Debit Card",
    "Credit Card",
    "NEFT / IMPS",
    "Auto-Debit",
    "Cash",
    "Cheque",
    "Other",
  ];

  const CATEGORY_COLORS = {
    Salary: "#059669",
    "Bank Interest": "#0d9488",
    Dividend: "#0284c7",
    Freelance: "#2563eb",
    Bonus: "#10b981",
    "Refund / Cashback": "#14b8a6",
    "Rental Income": "#0891b2",
    "Transfer In": "#64748b",
    "Other Income": "#34d399",

    "Food & Dining": "#f97316",
    Groceries: "#84cc16",
    "Bills & Utilities": "#0ea5e9",
    Rent: "#6366f1",
    "Transport & Fuel": "#eab308",
    Shopping: "#ec4899",
    "Health & Medical": "#ef4444",
    "EMI / Loan": "#8b5cf6",
    Investments: "#14b8a6",
    Entertainment: "#a855f7",
    Travel: "#06b6d4",
    Education: "#3b82f6",
    "Transfer Out": "#64748b",
    "Other Expense": "#f43f5e",
  };

  const inrFormatter = new Intl.NumberFormat("en-IN", {
    style: "currency",
    currency: "INR",
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });

  const inrCompactFormatter = new Intl.NumberFormat("en-IN", {
    style: "currency",
    currency: "INR",
    minimumFractionDigits: 0,
    maximumFractionDigits: 0,
  });

  function formatINR(value, options = {}) {
    const num = Number(value) || 0;
    const abs = Math.abs(num);
    const formatted = options.compact && abs >= 1000 && Math.floor(abs) === abs
      ? inrCompactFormatter.format(abs)
      : (options.compact ? inrCompactFormatter.format(abs) : inrFormatter.format(abs));
    if (num < 0) return `-${formatted}`;
    if (options.sign && num > 0) return `+${formatted}`;
    return formatted;
  }

  function formatShortINR(value) {
    const num = Number(value) || 0;
    const abs = Math.abs(num);
    const sign = num < 0 ? "-" : "";
    if (abs >= 1e7) return `${sign}₹${(abs / 1e7).toFixed(1)}Cr`;
    if (abs >= 1e5) return `${sign}₹${(abs / 1e5).toFixed(1)}L`;
    if (abs >= 1e3) return `${sign}₹${(abs / 1e3).toFixed(1)}k`;
    return `${sign}₹${Math.round(abs)}`;
  }

  function roundMoney(value) {
    const num = Number(value);
    if (!Number.isFinite(num)) return 0;
    return Math.round((num + Number.EPSILON) * 100) / 100;
  }

  function todayISO() {
    const d = new Date();
    const y = d.getFullYear();
    const m = String(d.getMonth() + 1).padStart(2, "0");
    const day = String(d.getDate()).padStart(2, "0");
    return `${y}-${m}-${day}`;
  }

  function currentMonthKey() {
    return todayISO().slice(0, 7);
  }

  function monthLabel(monthKey) {
    if (!monthKey || monthKey === "all") return "All Time";
    const [y, m] = monthKey.split("-").map(Number);
    if (!y || !m) return monthKey;
    const dt = new Date(y, m - 1, 1);
    return dt.toLocaleDateString("en-IN", { month: "long", year: "numeric" });
  }

  function shortMonthLabel(monthKey) {
    const [y, m] = String(monthKey || "").split("-").map(Number);
    if (!y || !m) return monthKey;
    const dt = new Date(y, m - 1, 1);
    return dt.toLocaleDateString("en-IN", { month: "short", year: "2-digit" });
  }

  function shiftMonth(monthKey, delta) {
    const base = monthKey && monthKey !== "all" ? monthKey : currentMonthKey();
    const [y, m] = base.split("-").map(Number);
    const dt = new Date(y, m - 1 + delta, 1);
    return `${dt.getFullYear()}-${String(dt.getMonth() + 1).padStart(2, "0")}`;
  }

  function formatDisplayDate(iso) {
    if (!iso) return "";
    const parts = String(iso).split("-").map(Number);
    if (parts.length !== 3 || parts.some(Number.isNaN)) return String(iso);
    const dt = new Date(parts[0], parts[1] - 1, parts[2]);
    return dt.toLocaleDateString("en-IN", {
      day: "2-digit",
      month: "short",
      year: "numeric",
    });
  }

  function parseFlexibleDate(raw) {
    if (raw == null || raw === "") return "";
    if (raw && typeof raw === "object" && "result" in raw) {
      return parseFlexibleDate(raw.result);
    }
    if (raw instanceof Date && !Number.isNaN(raw.getTime())) {
      // ExcelJS parses Excel dates as UTC midnight; read UTC parts to prevent TZ drift.
      const y = raw.getUTCFullYear();
      const m = String(raw.getUTCMonth() + 1).padStart(2, "0");
      const d = String(raw.getUTCDate()).padStart(2, "0");
      return `${y}-${m}-${d}`;
    }
    if (typeof raw === "number" && Number.isFinite(raw) && raw > 1 && raw < 100000) {
      // Excel 1900 epoch serial number
      const utcMs = Math.round((raw - 25569) * 86400 * 1000);
      const dt = new Date(utcMs);
      const y = dt.getUTCFullYear();
      const m = String(dt.getUTCMonth() + 1).padStart(2, "0");
      const d = String(dt.getUTCDate()).padStart(2, "0");
      return `${y}-${m}-${d}`;
    }
    const str = String(raw).trim();
    if (!str) return "";

    // YYYY-MM-DD or YYYY/MM/DD
    let match = str.match(/^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})/);
    if (match) {
      const y = Number(match[1]);
      const m = Number(match[2]);
      const d = Number(match[3]);
      if (m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return `${y}-${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
      }
    }

    // DD/MM/YYYY or DD-MM-YYYY (Indian format default)
    match = str.match(/^(\d{1,2})[-/.](\d{1,2})[-/.](\d{2,4})$/);
    if (match) {
      let y = Number(match[3]);
      if (y < 100) y += 2000;
      const d = Number(match[1]);
      const m = Number(match[2]);
      if (m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return `${y}-${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
      }
    }

    // Natural fallback (e.g., "29 Dec 2026")
    const parsed = Date.parse(str);
    if (!Number.isNaN(parsed)) {
      const dt = new Date(parsed);
      return `${dt.getFullYear()}-${String(dt.getMonth() + 1).padStart(2, "0")}-${String(dt.getDate()).padStart(2, "0")}`;
    }
    return "";
  }

  function parseFlexibleNumber(raw) {
    if (raw == null || raw === "") return 0;
    if (raw && typeof raw === "object") {
      if ("result" in raw) return parseFlexibleNumber(raw.result);
      if ("text" in raw) return parseFlexibleNumber(raw.text);
      if ("richText" in raw && Array.isArray(raw.richText)) {
        return parseFlexibleNumber(raw.richText.map((r) => r.text || "").join(""));
      }
      return 0;
    }
    if (typeof raw === "number") return Number.isFinite(raw) ? roundMoney(raw) : 0;
    const cleaned = String(raw)
      .replace(/[₹$,\s]/g, "")
      .replace(/INR/gi, "")
      .replace(/^\((.+)\)$/, "-$1")
      .trim();
    const num = Number(cleaned);
    return Number.isFinite(num) ? roundMoney(num) : 0;
  }

  function cellText(raw) {
    if (raw == null) return "";
    if (typeof raw === "object") {
      if ("result" in raw) return cellText(raw.result);
      if ("text" in raw) return String(raw.text || "").trim();
      if ("richText" in raw && Array.isArray(raw.richText)) {
        return raw.richText.map((r) => r.text || "").join("").trim();
      }
      if (raw instanceof Date) return parseFlexibleDate(raw);
    }
    return String(raw).trim();
  }

  function generateId() {
    if (global.crypto && typeof global.crypto.randomUUID === "function") {
      return `tx_${global.crypto.randomUUID().slice(0, 8)}`;
    }
    return `tx_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 6)}`;
  }

  function escapeHtml(str) {
    return String(str == null ? "" : str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function colorForCategory(category, type) {
    if (CATEGORY_COLORS[category]) return CATEGORY_COLORS[category];
    return type === "Income" ? "#10b981" : "#f43f5e";
  }

  function matchBankName(sheetName) {
    const clean = String(sheetName || "").trim().toLowerCase();
    for (const bank of BANKS) {
      if (bank.id.toLowerCase() === clean) return bank.id;
    }
    if (clean.includes("sbi") || clean.includes("state bank")) return "SBI";
    if (clean.includes("hdfc")) return "HDFC";
    if (clean.includes("janata") || clean.includes("jsb") || clean.includes("sahakari")) {
      return "Janata Sahakari";
    }
    return null;
  }

  function sortTransactions(list) {
    return [...list].sort((a, b) => {
      if (a.date !== b.date) return a.date.localeCompare(b.date);
      if ((a.createdAt || "") !== (b.createdAt || "")) {
        return (a.createdAt || "").localeCompare(b.createdAt || "");
      }
      return (a.id || "").localeCompare(b.id || "");
    });
  }

  function extractDriveFileId(input) {
    const raw = String(input || "").trim();
    if (!raw) return "";
    const dMatch = raw.match(/\/d\/([a-zA-Z0-9_-]{15,})/);
    if (dMatch) return dMatch[1];
    const idMatch = raw.match(/[?&]id=([a-zA-Z0-9_-]{15,})/);
    if (idMatch) return idMatch[1];
    if (/^[a-zA-Z0-9_-]{15,}$/.test(raw)) return raw;
    return "";
  }

  global.SpendVibeConstants = {
    BANKS,
    BANK_MAP,
    BANK_NAMES,
    SUMMARY_SHEET,
    INCOME_CATEGORIES,
    EXPENSE_CATEGORIES,
    PAYMENT_MODES,
    formatINR,
    formatShortINR,
    roundMoney,
    todayISO,
    currentMonthKey,
    monthLabel,
    shortMonthLabel,
    shiftMonth,
    formatDisplayDate,
    parseFlexibleDate,
    parseFlexibleNumber,
    cellText,
    generateId,
    escapeHtml,
    colorForCategory,
    matchBankName,
    sortTransactions,
    extractDriveFileId,
  };
})(window);
