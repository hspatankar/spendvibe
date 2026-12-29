/**
 * Smart .xlsx & .csv bank statement importer for SpendVibe.
 * Supports:
 *  - SpendVibe multi-sheet .xlsx workbooks (SBI, HDFC, Janata Sahakari)
 *  - Real Indian bank statements (.xlsx / .csv) from SBI, HDFC, Janata Sahakari & generic banks
 *  - Automatic header row detection, narration-based category & payment mode guessing
 *  - 1-to-1 duplicate detection against existing in-memory transactions
 *
 * Zero browser storage is used — uploaded files are parsed strictly in RAM.
 */
(function (global) {
  "use strict";

  const C = global.SpendVibeConstants;

  const MODE_RULES = [
    { re: /\bUPI\b|@OK|@YBL|@IBL|@AXL|@PAYTM|GOOGLEPAY|GPAY|PHONEPE|BHIM/i, mode: "UPI" },
    { re: /\b(NEFT|IMPS|RTGS|IFT)\b/i, mode: "NEFT / IMPS" },
    { re: /\b(NACH|ACH|ECS|AUTODEBIT|AUTO[\s-]*DEBIT|MANDATE|SI\b)/i, mode: "Auto-Debit" },
    { re: /\b(ATM|CASH\s*WDL|CASH\s*DEPOSIT|CDM|CR\s*CASH|SELF)\b/i, mode: "Cash" },
    { re: /\b(CHQ|CHEQUE|CLG|CLEARING)\b/i, mode: "Cheque" },
    { re: /\b(CREDIT\s*CARD|CC\s*PMT|CRED\b)\b/i, mode: "Credit Card" },
    { re: /\b(POS|DEBIT\s*CARD|ECOM|CARD\s*TXN)\b/i, mode: "Debit Card" },
    { re: /\b(NET\s*BANK|INB|MBK|MOBILE\s*BANK)\b/i, mode: "Net Banking" },
  ];

  const INCOME_CAT_RULES = [
    { re: /\b(SALARY|SAL\b|PAYROLL|STIPEND)\b/i, cat: "Salary" },
    { re: /\b(INT\.?\s*PD|INTEREST|SB\s*INT|FD\s*INT|INT\s*CR)\b/i, cat: "Bank Interest" },
    { re: /\b(DIVIDEND|\bDIV\b|IDCW)\b/i, cat: "Dividend" },
    { re: /\b(REFUND|CASHBACK|REVERSAL|REV\b|CHARGEBACK)\b/i, cat: "Refund / Cashback" },
    { re: /\b(RENT|LEASE)\b/i, cat: "Rental Income" },
    { re: /\b(BONUS|INCENTIVE|REWARD)\b/i, cat: "Bonus" },
    { re: /\b(FREELANCE|CONSULT|INVOICE)\b/i, cat: "Freelance" },
  ];

  const EXPENSE_CAT_RULES = [
    { re: /\b(SWIGGY|ZOMATO|DOMINOS|MCDONALD|KFC|BURGER|CAFE|STARBUCKS|RESTAURANT|HOTEL|FOOD|PIZZA|BAKERY|TEA\b|COFFEE)\b/i, cat: "Food & Dining" },
    { re: /\b(DMART|D-MART|BIGBASKET|BLINKIT|ZEPTO|INSTAMART|GROFER|GROCER|SUPERMARKET|VEGETABLE|MILK|DAIRY|RELIANCE\s*FRESH|MORE\s*RETAIL|SPENCER)\b/i, cat: "Groceries" },
    { re: /\b(MSEDCL|BESCOM|MAHADISCOM|ELECTRIC|TATA\s*POWER|ADANI\s*ELEC|GAS\b|MAHANAGAR|IGL|WATER|BROADBAND|ACT\s*FIBER|AIRTEL|JIO|VODAFONE|\bVI\b|RECHARGE|POSTPAID|PREPAID|DTH|TATA\s*PLAY|BILLPAY|BBPS|UTILITY)\b/i, cat: "Bills & Utilities" },
    { re: /\b(RENT\b|NOBROKER|HOUSE\s*RENT|LANDLORD)\b/i, cat: "Rent" },
    { re: /\b(UBER|OLA\b|RAPIDO|IRCTC|RAILWAY|METRO|PETROL|DIESEL|FUEL|HPCL|BPCL|IOCL|INDIAN\s*OIL|SHELL|FASTAG|TOLL|PARKING)\b/i, cat: "Transport & Fuel" },
    { re: /\b(AMAZON|FLIPKART|MYNTRA|AJIO|MEESHO|NYKAA|TATA\s*CLIQ|ZUDIO|WESTSIDE|DECATHLON|IKEA|CROMA|RELIANCE\s*DIGITAL)\b/i, cat: "Shopping" },
    { re: /\b(APOLLO|PHARMACY|PHARMEASY|1MG|NETMEDS|HOSPITAL|CLINIC|DOCTOR|MEDICAL|PATHOLOGY|LAB|DIAGNOSTIC|DENTAL|HEALTH)\b/i, cat: "Health & Medical" },
    { re: /\b(EMI\b|LOAN|HOME\s*LOAN|CAR\s*LOAN|BAJAJ\s*FIN|HDFC\s*LTD|CREDIT\s*CARD\s*BILL|CRED\b)\b/i, cat: "EMI / Loan" },
    { re: /\b(SIP\b|MUTUAL\s*FUND|ZERODHA|GROWW|UPSTOX|INDMONEY|KUVERA|COIN\b|PPF\b|NPS\b|EPF\b|BSE|NSE|CDSL|NSDL|DEMAT|ICCL|CLEARING\s*CORP)\b/i, cat: "Investments" },
    { re: /\b(NETFLIX|SPOTIFY|AMAZON\s*PRIME|HOTSTAR|DISNEY|YOUTUBE|BOOKMYSHOW|PVR|INOX|MOVIE|SONYLIV|ZEE5|APPLE\.COM)\b/i, cat: "Entertainment" },
    { re: /\b(MAKEMYTRIP|MMT|GOIBIBO|CLEARTRIP|EASEMYTRIP|INDIGO|AIR\s*INDIA|VISTARA|AKASA|AGODA|AIRBNB|OYO|FLIGHT|HOTEL\s*BOOK)\b/i, cat: "Travel" },
    { re: /\b(SCHOOL|COLLEGE|TUITION|COURSE|UDEMY|COURSERA|FEES\b|BOOKS|EDUCATION)\b/i, cat: "Education" },
  ];

  function detectMode(narration, explicitMode) {
    if (explicitMode && C.PAYMENT_MODES.includes(explicitMode)) return explicitMode;
    const text = String(narration || "");
    for (const rule of MODE_RULES) {
      if (rule.re.test(text)) return rule.mode;
    }
    if (explicitMode) return explicitMode;
    return "UPI";
  }

  function detectCategory(narration, type, explicitCategory) {
    const cleanExp = String(explicitCategory || "").trim();
    if (cleanExp) return cleanExp;
    const text = String(narration || "");
    const rules = type === "Income" ? INCOME_CAT_RULES : EXPENSE_CAT_RULES;
    for (const rule of rules) {
      if (rule.re.test(text)) return rule.cat;
    }
    return type === "Income" ? "Other Income" : "Other Expense";
  }

  function cleanDescription(desc, fallbackCat) {
    const cleaned = String(desc || "")
      .replace(/\s+/g, " ")
      .replace(/^[\s\-/:|]+|[\s\-/:|]+$/g, "")
      .trim();
    if (!cleaned) return fallbackCat || "Statement Entry";
    return cleaned.slice(0, 140);
  }

  function normalizeHeader(val) {
    return C.cellText(val)
      .toLowerCase()
      .replace(/[_\-./\\():]+/g, " ")
      .replace(/\s+/g, " ")
      .trim();
  }

  function detectBankFromHint(text) {
    const s = String(text || "").toLowerCase();
    if (!s) return null;
    if (s.includes("janata") || s.includes("sahakari") || s.includes("jsb")) return "Janata Sahakari";
    if (s.includes("hdfc")) return "HDFC";
    if (s.includes("sbi") || s.includes("state bank")) return "SBI";
    return null;
  }

  function detectStatementHeader(matrix) {
    const maxScan = Math.min(35, matrix.length);
    let best = null;

    for (let r = 0; r < maxScan; r++) {
      const row = matrix[r] || [];
      const cols = {};
      let score = 0;

      for (let c = 0; c < Math.min(25, row.length); c++) {
        const h = normalizeHeader(row[c]);
        if (!h) continue;

        if (!cols.id && (h === "id" || h === "tx id" || h === "transaction id")) {
          cols.id = c; score += 1;
        } else if (
          cols.date === undefined &&
          (h === "date" || h === "txn date" || h === "transaction date" || h === "tran date" || h === "posting date" || h.startsWith("txn date") || h.startsWith("transaction date"))
        ) {
          cols.date = c; score += 4;
        } else if (
          cols.valueDate === undefined &&
          (h === "value date" || h === "val date" || h === "value dt")
        ) {
          cols.valueDate = c; score += 1;
        } else if (
          cols.description === undefined &&
          (h.includes("narration") || h.includes("description") || h.includes("particular") || h === "details" || h.includes("transaction detail") || h === "merchant")
        ) {
          cols.description = c; score += 3;
        } else if (
          cols.notes === undefined &&
          (h.includes("ref no") || h.includes("chq") || h.includes("cheque") || h.includes("utr") || h.includes("note") || h.includes("remark") || h === "memo")
        ) {
          cols.notes = c; score += 1;
        } else if (
          cols.category === undefined &&
          h.includes("category")
        ) {
          cols.category = c; score += 2;
        } else if (
          cols.mode === undefined &&
          (h.includes("payment mode") || h === "mode" || h.includes("payment method") || h === "channel")
        ) {
          cols.mode = c; score += 1;
        } else if (
          cols.type === undefined &&
          (h === "type" || h === "tx type" || h === "dr cr" || h === "cr dr" || h === "debit credit" || h === "indicator")
        ) {
          cols.type = c; score += 2;
        } else if (
          cols.debit === undefined &&
          (h.includes("debit") || h.includes("withdrawal") || h.includes("expense") || h === "dr" || h === "dr amt" || h === "dr amount" || h === "paid out" || h === "spent")
        ) {
          cols.debit = c; score += 3;
        } else if (
          cols.credit === undefined &&
          (h.includes("credit") || h.includes("deposit") || h.includes("income") || h === "cr" || h === "cr amt" || h === "cr amount" || h === "paid in" || h === "received")
        ) {
          cols.credit = c; score += 3;
        } else if (
          cols.amount === undefined &&
          (h === "amount" || h.startsWith("amount ") || h === "txn amount" || h === "transaction amount")
        ) {
          cols.amount = c; score += 3;
        } else if (
          cols.balance === undefined &&
          (h.includes("balance") || h === "bal")
        ) {
          cols.balance = c; score += 1;
        }
      }

      if (cols.date === undefined && cols.valueDate !== undefined) {
        cols.date = cols.valueDate;
        score += 3;
      }

      const hasMoney = cols.debit !== undefined || cols.credit !== undefined || cols.amount !== undefined;
      if (cols.date !== undefined && hasMoney && score >= 6) {
        if (!best || score > best.score) {
          best = { headerRow: r, cols, score };
        }
      }
    }

    return best;
  }

  function parseMatrixToRows(matrix, bankId, sourceLabel) {
    const detected = detectStatementHeader(matrix);
    if (!detected) return { rows: [], detectedHeader: false };

    const { headerRow, cols } = detected;
    const rows = [];

    for (let r = headerRow + 1; r < matrix.length; r++) {
      const line = matrix[r] || [];
      if (line.length === 0) continue;

      const rawDate = cols.date !== undefined ? line[cols.date] : "";
      const rawDesc = cols.description !== undefined ? C.cellText(line[cols.description]) : "";
      const rawCat = cols.category !== undefined ? C.cellText(line[cols.category]) : "";
      const rawType = cols.type !== undefined ? C.cellText(line[cols.type]) : "";
      const rawMode = cols.mode !== undefined ? C.cellText(line[cols.mode]) : "";
      const rawNotes = cols.notes !== undefined ? C.cellText(line[cols.notes]) : "";
      const rawId = cols.id !== undefined ? C.cellText(line[cols.id]) : "";

      const upperDesc = rawDesc.toUpperCase();
      const upperCat = rawCat.toUpperCase();
      if (
        upperDesc === "TOTAL" ||
        upperDesc === "GRAND TOTAL" ||
        upperDesc.startsWith("OPENING BALANCE") ||
        upperDesc.startsWith("CLOSING BALANCE") ||
        upperDesc.startsWith("BROUGHT FORWARD") ||
        upperDesc.startsWith("CARRIED FORWARD") ||
        upperDesc.includes("STATEMENT SUMMARY") ||
        upperDesc.startsWith("END OF STATEMENT") ||
        upperCat === "TOTAL" ||
        rawType.toUpperCase() === "TOTAL"
      ) {
        continue;
      }

      const date = C.parseFlexibleDate(rawDate);
      if (!date) continue;

      let debit = cols.debit !== undefined ? C.parseFlexibleNumber(line[cols.debit]) : 0;
      let credit = cols.credit !== undefined ? C.parseFlexibleNumber(line[cols.credit]) : 0;
      let genericAmt = cols.amount !== undefined ? C.parseFlexibleNumber(line[cols.amount]) : 0;

      // Some bank statements show negative values in debit column
      debit = Math.abs(debit);
      credit = Math.abs(credit);

      let type = "Expense";
      let amount = 0;

      if (credit > 0 && debit === 0) {
        type = "Income";
        amount = credit;
      } else if (debit > 0 && credit === 0) {
        type = "Expense";
        amount = debit;
      } else if (credit > 0 && debit > 0) {
        const tl = rawType.toLowerCase();
        if (tl.includes("inc") || tl.includes("cr") || tl.includes("dep")) {
          type = "Income";
          amount = credit;
        } else {
          type = debit >= credit ? "Expense" : "Income";
          amount = Math.max(debit, credit);
        }
      } else if (genericAmt !== 0) {
        const tl = rawType.toLowerCase().trim();
        const rawAmtStr = String(line[cols.amount] ?? "").toLowerCase();
        if (tl === "cr" || tl.includes("credit") || tl.includes("inc") || tl.includes("dep") || /\bcr\b/.test(rawAmtStr)) {
          type = "Income";
          amount = Math.abs(genericAmt);
        } else if (tl === "dr" || tl.includes("debit") || tl.includes("exp") || tl.includes("wdl") || /\bdr\b/.test(rawAmtStr)) {
          type = "Expense";
          amount = Math.abs(genericAmt);
        } else if (genericAmt < 0) {
          type = "Expense";
          amount = Math.abs(genericAmt);
        } else {
          // Unsigned positive amount without Dr/Cr column
          type = "Expense";
          amount = Math.abs(genericAmt);
        }
      }

      amount = C.roundMoney(amount);
      if (amount <= 0) continue;

      const combinedText = `${rawDesc} ${rawNotes}`;
      const category = detectCategory(combinedText, type, rawCat);
      const mode = detectMode(combinedText, rawMode);
      const description = cleanDescription(rawDesc, category);
      const notes = rawNotes && rawNotes !== "0" && rawNotes !== "-" ? rawNotes.slice(0, 300) : "";

      rows.push({
        tempId: `imp_${rows.length}_${Math.random().toString(36).slice(2, 6)}`,
        sourceId: rawId,
        bank: bankId,
        date,
        type,
        category,
        mode,
        description,
        notes,
        amount,
        sourceSheet: sourceLabel,
        dupStatus: "new", // "new" | "duplicate" | "similar"
        selected: true,
      });
    }

    return { rows, detectedHeader: true };
  }

  /**
   * RFC-4180 compliant CSV / TSV parser (auto-detects delimiter).
   */
  function parseCsvToMatrix(text) {
    const clean = String(text || "").replace(/^\uFEFF/, "");
    const firstLines = clean.split(/\r?\n/).slice(0, 10).join("\n");
    const commaCount = (firstLines.match(/,/g) || []).length;
    const tabCount = (firstLines.match(/\t/g) || []).length;
    const semiCount = (firstLines.match(/;/g) || []).length;
    let delim = ",";
    if (tabCount > commaCount && tabCount > semiCount) delim = "\t";
    else if (semiCount > commaCount && semiCount > tabCount) delim = ";";

    const rows = [];
    let row = [];
    let cell = "";
    let inQuotes = false;

    for (let i = 0; i < clean.length; i++) {
      const ch = clean[i];
      const next = clean[i + 1];
      if (inQuotes) {
        if (ch === '"' && next === '"') {
          cell += '"';
          i++;
        } else if (ch === '"') {
          inQuotes = false;
        } else {
          cell += ch;
        }
      } else {
        if (ch === '"') {
          inQuotes = true;
        } else if (ch === delim) {
          row.push(cell.trim());
          cell = "";
        } else if (ch === "\r" && next === "\n") {
          row.push(cell.trim());
          rows.push(row);
          row = [];
          cell = "";
          i++;
        } else if (ch === "\n" || ch === "\r") {
          row.push(cell.trim());
          rows.push(row);
          row = [];
          cell = "";
        } else {
          cell += ch;
        }
      }
    }
    if (cell.length > 0 || row.length > 0) {
      row.push(cell.trim());
      rows.push(row);
    }
    return rows;
  }

  function worksheetToMatrix(ws) {
    const matrix = [];
    const maxRow = ws.rowCount;
    for (let r = 1; r <= maxRow; r++) {
      const row = ws.getRow(r);
      const arr = [];
      const colLimit = Math.min(25, Math.max(row.cellCount, 12));
      for (let c = 1; c <= colLimit; c++) {
        arr.push(row.getCell(c).value);
      }
      matrix.push(arr);
    }
    return matrix;
  }

  function dateDiffDays(a, b) {
    const da = Date.parse(a);
    const db = Date.parse(b);
    if (Number.isNaN(da) || Number.isNaN(db)) return 999;
    return Math.abs(Math.round((da - db) / 86400000));
  }

  /**
   * 1-to-1 duplicate tagging against existing transactions in state.
   */
  function tagDuplicates(importedRows, existingTransactions) {
    const availableById = new Set(existingTransactions.map((t) => t.id).filter(Boolean));
    const pool = existingTransactions.map((t) => ({
      bank: t.bank,
      date: t.date,
      type: t.type,
      amount: C.roundMoney(t.amount),
      used: false,
    }));

    return importedRows.map((row) => {
      // Exact ID match (from re-uploading a SpendVibe .xlsx)
      if (row.sourceId && availableById.has(row.sourceId)) {
        return { ...row, dupStatus: "duplicate", selected: false };
      }

      // Exact Bank + Date + Type + Amount match (1-to-1 consumption)
      const exactMatch = pool.find(
        (p) =>
          !p.used &&
          p.bank === row.bank &&
          p.date === row.date &&
          p.type === row.type &&
          Math.abs(p.amount - row.amount) < 0.01
      );
      if (exactMatch) {
        exactMatch.used = true;
        return { ...row, dupStatus: "duplicate", selected: false };
      }

      // Similar match within ±2 days (still selected by default, flagged amber)
      const similar = pool.find(
        (p) =>
          !p.used &&
          p.bank === row.bank &&
          p.type === row.type &&
          Math.abs(p.amount - row.amount) < 0.01 &&
          dateDiffDays(p.date, row.date) <= 2
      );
      if (similar) {
        return { ...row, dupStatus: "similar", selected: true };
      }

      return { ...row, dupStatus: "new", selected: true };
    });
  }

  /**
   * Parse an uploaded .xlsx or .csv File into previewable import rows.
   */
  async function parseUploadedFile(file, { defaultBank = "SBI", existingTransactions = [] } = {}) {
    const name = String(file?.name || "");
    const lower = name.toLowerCase();

    if (lower.endsWith(".xls") && !lower.endsWith(".xlsx")) {
      throw new Error(
        "Legacy .xls format is not supported in browser. Please open the file in Excel / Google Sheets and save it as .xlsx or .csv, then upload again."
      );
    }

    const fileBankHint = detectBankFromHint(name);
    let parsedRows = [];
    let sheetsScanned = [];
    let detectedBank = fileBankHint || defaultBank || "SBI";

    if (lower.endsWith(".csv") || lower.endsWith(".txt") || file.type === "text/csv") {
      const text = await file.text();
      const matrix = parseCsvToMatrix(text);
      const preambleText = matrix.slice(0, 15).map((r) => r.join(" ")).join(" ");
      detectedBank = fileBankHint || detectBankFromHint(preambleText) || defaultBank || "SBI";
      const res = parseMatrixToRows(matrix, detectedBank, name);
      if (!res.detectedHeader) {
        throw new Error("Could not detect Date and Amount/Debit/Credit columns in this CSV file.");
      }
      parsedRows = res.rows;
      sheetsScanned.push(name);
    } else if (lower.endsWith(".xlsx") || file.type.includes("spreadsheetml")) {
      if (!global.ExcelJS) {
        throw new Error("ExcelJS library failed to load. Check your internet connection and reload.");
      }
      const buffer = await file.arrayBuffer();
      const wb = new global.ExcelJS.Workbook();
      await wb.xlsx.load(buffer);

      let firstDetectedBank = null;
      for (const ws of wb.worksheets) {
        const sheetName = String(ws.name || "").trim();
        if (sheetName.toLowerCase() === "summary" || sheetName.toLowerCase() === "dashboard") {
          continue;
        }
        const matrix = worksheetToMatrix(ws);
        const preambleText = matrix.slice(0, 15).map((r) => r.map(C.cellText).join(" ")).join(" ");
        const sheetBank =
          C.matchBankName(sheetName) ||
          fileBankHint ||
          detectBankFromHint(preambleText) ||
          defaultBank ||
          "SBI";

        const res = parseMatrixToRows(matrix, sheetBank, sheetName);
        if (res.detectedHeader && res.rows.length > 0) {
          if (!firstDetectedBank) firstDetectedBank = sheetBank;
          sheetsScanned.push(sheetName);
          parsedRows.push(...res.rows);
        }
      }
      if (firstDetectedBank) detectedBank = firstDetectedBank;

      if (parsedRows.length === 0) {
        throw new Error(
          "No valid transaction rows found in this .xlsx file. Make sure it has Date and Income/Expense (or Debit/Credit/Amount) columns."
        );
      }
    } else {
      throw new Error("Unsupported file type. Upload an .xlsx or .csv bank statement.");
    }

    const tagged = tagDuplicates(parsedRows, existingTransactions);
    return {
      fileName: name,
      detectedBank,
      sheetsScanned,
      rows: tagged,
    };
  }

  global.SpendVibeImporter = {
    parseUploadedFile,
    tagDuplicates,
    detectMode,
    detectCategory,
    parseCsvToMatrix,
    detectStatementHeader,
    parseMatrixToRows,
  };
})(window);
