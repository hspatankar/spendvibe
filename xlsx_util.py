"""Minimal, zero-dependency .xlsx generator and parser using Python stdlib.

Produces Excel / Google Sheets compatible OOXML workbooks with five sheets:
  1. Summary          - Monthly closing & all-time bank rollups with live formulas
  2. Opening Balances - Monthly opening balances per bank (SBI, HDFC, Janata Sahakari)
  3. SBI              - All Income & Expenses for SBI
  4. HDFC             - All Income & Expenses for HDFC
  5. Janata Sahakari  - All Income & Expenses for Janata Sahakari
"""

from __future__ import annotations

import datetime as dt
import io
import re
import zipfile
from typing import Any, Dict, List, Optional, Tuple
from xml.etree import ElementTree as ET
from xml.sax.saxutils import escape

EXCEL_EPOCH = dt.date(1899, 12, 30)

BANK_ACCOUNTS = ["SBI", "HDFC", "Janata Sahakari"]

EXPENSE_CATEGORIES = [
    "Food & Dining",
    "Groceries",
    "Transport",
    "Shopping",
    "Bills & Utilities",
    "Health",
    "Entertainment",
    "Travel",
    "Subscriptions",
    "Other",
]

INCOME_CATEGORIES = [
    "Salary",
    "Bank Interest",
    "Share Dividend",
    "Freelance / Bonus",
    "Refund / Cashback",
    "Other Income",
]

_INVALID_XML_RE = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x84\x86-\x9f]")
_CELL_REF_RE = re.compile(r"^([A-Z]+)(\d+)$")


def _clean_text(value: Any) -> str:
    return _INVALID_XML_RE.sub("", "" if value is None else str(value))


def _col_letter(index_1based: int) -> str:
    result = []
    n = index_1based
    while n > 0:
        n, rem = divmod(n - 1, 26)
        result.append(chr(65 + rem))
    return "".join(reversed(result))


def _col_index(letters: str) -> int:
    idx = 0
    for ch in letters.upper():
        idx = idx * 26 + (ord(ch) - 64)
    return idx


def _sheet_ref(name: str) -> str:
    safe = name.replace("'", "''")
    return f"'{safe}'" if (" " in safe or "-" in safe) else safe


def _normalize_account(raw: Any) -> str:
    val = str(raw or "").strip().lower()
    if "hdfc" in val:
        return "HDFC"
    if "janata" in val or "sahakari" in val:
        return "Janata Sahakari"
    return "SBI"


def _normalize_type(raw: Any, category: str = "") -> str:
    val = str(raw or "").strip().lower()
    if val in ("income", "credit", "cr", "in"):
        return "income"
    if val in ("expense", "debit", "dr", "out"):
        return "expense"
    if category in INCOME_CATEGORIES:
        return "income"
    return "expense"


def _iso_to_excel_serial(date_str: str) -> Optional[int]:
    if not date_str:
        return None
    try:
        parsed = dt.date.fromisoformat(str(date_str).strip()[:10])
        return (parsed - EXCEL_EPOCH).days
    except ValueError:
        return None


def _excel_serial_to_iso(value: str) -> str:
    try:
        serial = float(value)
        if serial < 1 or serial > 100000:
            return value
        return (EXCEL_EPOCH + dt.timedelta(days=int(serial))).isoformat()
    except ValueError:
        return value


def _parse_float(raw: Any) -> float:
    cleaned = re.sub(r"[^0-9.\-]", "", str(raw or ""))
    try:
        return float(cleaned)
    except ValueError:
        return 0.0


class _SharedStrings:
    def __init__(self) -> None:
        self._items: List[str] = []
        self._index: Dict[str, int] = {}

    def add(self, text: Any) -> int:
        s = _clean_text(text)
        if s not in self._index:
            self._index[s] = len(self._items)
            self._items.append(s)
        return self._index[s]

    def to_xml(self) -> str:
        parts = [
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>',
            f'<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
            f'count="{len(self._items)}" uniqueCount="{len(self._items)}">',
        ]
        for s in self._items:
            escaped = escape(s)
            preserve = (
                ' xml:space="preserve"'
                if (s.startswith(" ") or s.endswith(" ") or "\n" in s)
                else ""
            )
            parts.append(f"<si><t{preserve}>{escaped}</t></si>")
        parts.append("</sst>")
        return "".join(parts)


def _str_cell(ref: str, value: Any, style: int, sst: _SharedStrings) -> str:
    idx = sst.add(value)
    return f'<c r="{ref}" t="s" s="{style}"><v>{idx}</v></c>'


def _num_cell(ref: str, value: float, style: int) -> str:
    return f'<c r="{ref}" s="{style}"><v>{value:.2f}</v></c>'


def _int_cell(ref: str, value: int, style: int) -> str:
    return f'<c r="{ref}" s="{style}"><v>{int(value)}</v></c>'


def _formula_cell(ref: str, formula: str, style: int, cached: Optional[float] = None) -> str:
    f_esc = escape(formula)
    if cached is None:
        return f'<c r="{ref}" s="{style}"><f>{f_esc}</f></c>'
    return f'<c r="{ref}" s="{style}"><f>{f_esc}</f><v>{cached:.2f}</v></c>'


def _styles_xml(currency_symbol: str) -> str:
    sym = escape(currency_symbol or "₹")
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<numFmts count="2">'
        f'<numFmt numFmtId="164" formatCode="&quot;{sym}&quot;#,##0.00"/>'
        '<numFmt numFmtId="165" formatCode="yyyy-mm-dd"/>'
        '</numFmts>'
        '<fonts count="6">'
        '<font><sz val="10"/><color rgb="FF0F172A"/><name val="Calibri"/></font>'
        '<font><b/><sz val="10"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>'
        '<font><b/><sz val="10"/><color rgb="FF064E3B"/><name val="Calibri"/></font>'
        '<font><b/><sz val="10"/><color rgb="FF047857"/><name val="Calibri"/></font>'
        '<font><b/><sz val="10"/><color rgb="FFBE123C"/><name val="Calibri"/></font>'
        '<font><b/><sz val="12"/><color rgb="FF0F172A"/><name val="Calibri"/></font>'
        '</fonts>'
        '<fills count="6">'
        '<fill><patternFill patternType="none"/></fill>'
        '<fill><patternFill patternType="gray125"/></fill>'
        '<fill><patternFill patternType="solid"><fgColor rgb="FF0F172A"/><bgColor indexed="64"/></patternFill></fill>'
        '<fill><patternFill patternType="solid"><fgColor rgb="FFF8FAFC"/><bgColor indexed="64"/></patternFill></fill>'
        '<fill><patternFill patternType="solid"><fgColor rgb="FFD1FAE5"/><bgColor indexed="64"/></patternFill></fill>'
        '<fill><patternFill patternType="solid"><fgColor rgb="FFEEF2FF"/><bgColor indexed="64"/></patternFill></fill>'
        '</fills>'
        '<borders count="3">'
        '<border><left/><right/><top/><bottom/><diagonal/></border>'
        '<border>'
        '<left style="thin"><color rgb="FFE2E8F0"/></left>'
        '<right style="thin"><color rgb="FFE2E8F0"/></right>'
        '<top style="thin"><color rgb="FFE2E8F0"/></top>'
        '<bottom style="thin"><color rgb="FFE2E8F0"/></bottom>'
        '<diagonal/></border>'
        '<border>'
        '<left style="thin"><color rgb="FF10B981"/></left>'
        '<right style="thin"><color rgb="FF10B981"/></right>'
        '<top style="medium"><color rgb="FF059669"/></top>'
        '<bottom style="double"><color rgb="FF059669"/></bottom>'
        '<diagonal/></border>'
        '</borders>'
        '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
        '<cellXfs count="19">'
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
        '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="left" vertical="center" wrapText="1"/></xf>'
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment horizontal="left" vertical="center"/></xf>'
        '<xf numFmtId="0" fontId="0" fillId="3" borderId="1" xfId="0" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="left" vertical="center"/></xf>'
        '<xf numFmtId="165" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>'
        '<xf numFmtId="165" fontId="0" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>'
        '<xf numFmtId="164" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
        '<xf numFmtId="164" fontId="0" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
        '<xf numFmtId="0" fontId="2" fillId="4" borderId="2" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="left" vertical="center"/></xf>'
        '<xf numFmtId="164" fontId="2" fillId="4" borderId="2" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
        '<xf numFmtId="1" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
        '<xf numFmtId="1" fontId="0" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
        '<xf numFmtId="164" fontId="3" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
        '<xf numFmtId="164" fontId="3" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
        '<xf numFmtId="1" fontId="2" fillId="4" borderId="2" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
        '<xf numFmtId="164" fontId="4" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
        '<xf numFmtId="0" fontId="5" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="left" vertical="center"/></xf>'
        '<xf numFmtId="164" fontId="4" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
        '<xf numFmtId="164" fontId="2" fillId="5" borderId="2" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
        '</cellXfs>'
        '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
        '</styleSheet>'
    )


def _cols_xml(widths: List[float]) -> str:
    cols = [
        f'<col min="{i}" max="{i}" width="{w:.1f}" customWidth="1"/>'
        for i, w in enumerate(widths, start=1)
    ]
    return f"<cols>{''.join(cols)}</cols>"


def _normalize_opening_balances(raw: Any) -> Dict[str, Dict[str, float]]:
    result: Dict[str, Dict[str, float]] = {}
    if not isinstance(raw, dict):
        return result
    for month_key, bank_map in raw.items():
        mk = str(month_key).strip()[:7]
        if not re.fullmatch(r"\d{4}-\d{2}", mk):
            continue
        if not isinstance(bank_map, dict):
            continue
        normalized_banks: Dict[str, float] = {}
        for acc in BANK_ACCOUNTS:
            normalized_banks[acc] = round(_parse_float(bank_map.get(acc, 0.0)), 2)
        result[mk] = normalized_banks
    return result


def _build_opening_balances_sheet(
    opening_balances: Dict[str, Dict[str, float]],
    months: List[str],
    sst: _SharedStrings,
) -> Tuple[str, int]:
    headers = ["Month", "SBI", "HDFC", "Janata Sahakari", "Total Opening"]
    widths = [14, 17, 17, 19, 18]

    xml_rows: List[str] = [
        '<row r="1" ht="24" customHeight="1">'
        + "".join(_str_cell(f"{_col_letter(i)}1", h, 1, sst) for i, h in enumerate(headers, start=1))
        + "</row>"
    ]

    for idx, month in enumerate(months, start=2):
        odd = idx % 2 == 1
        s_txt = 3 if odd else 2
        s_cur = 7 if odd else 6
        bmap = opening_balances.get(month, {})
        sbi = float(bmap.get("SBI", 0.0))
        hdfc = float(bmap.get("HDFC", 0.0))
        jsb = float(bmap.get("Janata Sahakari", 0.0))
        tot = sbi + hdfc + jsb
        xml_rows.append(
            f'<row r="{idx}" ht="20" customHeight="1">'
            f'{_str_cell(f"A{idx}", month, s_txt, sst)}'
            f'{_num_cell(f"B{idx}", sbi, s_cur)}'
            f'{_num_cell(f"C{idx}", hdfc, s_cur)}'
            f'{_num_cell(f"D{idx}", jsb, s_cur)}'
            f'{_formula_cell(f"E{idx}", f"SUM(B{idx}:D{idx})", 9 if tot else s_cur, tot)}'
            "</row>"
        )

    last_row = max(1, len(months) + 1)
    sheet_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetViews><sheetView workbookViewId="0">'
        '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
        '</sheetView></sheetViews>'
        '<sheetFormatPr defaultRowHeight="19"/>'
        f"{_cols_xml(widths)}"
        f'<sheetData>{"".join(xml_rows)}</sheetData>'
        f'<autoFilter ref="A1:E{last_row}"/>'
        '</worksheet>'
    )
    return sheet_xml, last_row


def _build_bank_sheet(
    account_name: str,
    entries: List[Dict[str, Any]],
    opening_balances: Dict[str, Dict[str, float]],
    currency: str,
    sst: _SharedStrings,
) -> Tuple[str, Dict[str, Any]]:
    headers = [
        "Date",
        "Type",
        "Title",
        "Category",
        "Payment Method",
        "Income",
        "Expense",
        "Balance",
        "Currency",
        "Notes",
        "ID",
    ]
    widths = [13, 11, 28, 19, 17, 15, 15, 16, 10, 30, 22]

    # Chronological order (oldest -> newest) so running balance reads like a bank passbook.
    sorted_rows = sorted(
        entries,
        key=lambda e: (str(e.get("date", "")), str(e.get("createdAt", "")), str(e.get("id", ""))),
    )

    # Gather months that belong in this bank sheet (transactions + explicit non-zero opening balances)
    month_tx: Dict[str, List[Dict[str, Any]]] = {}
    for entry in sorted_rows:
        d = str(entry.get("date") or "")
        mk = d[:7] if re.match(r"^\d{4}-\d{2}", d) else dt.date.today().strftime("%Y-%m")
        month_tx.setdefault(mk, []).append(entry)

    ob_months = {
        m
        for m, bmap in opening_balances.items()
        if abs(float(bmap.get(account_name, 0.0))) > 1e-9
    }
    all_months = sorted(set(month_tx.keys()) | ob_months)

    xml_rows: List[str] = [
        '<row r="1" ht="24" customHeight="1">'
        + "".join(_str_cell(f"{_col_letter(i)}1", h, 1, sst) for i, h in enumerate(headers, start=1))
        + "</row>"
    ]

    total_income = 0.0
    total_expense = 0.0
    running_balance = 0.0
    excel_row = 2
    tx_count = 0

    for month in all_months:
        month_open = float(opening_balances.get(month, {}).get(account_name, 0.0))
        if month in ob_months:
            running_balance = month_open
            open_date = f"{month}-01"
            serial = _iso_to_excel_serial(open_date)
            c_date = (
                _int_cell(f"A{excel_row}", serial, 4)
                if serial is not None
                else _str_cell(f"A{excel_row}", open_date, 2, sst)
            )
            cells = [
                c_date,
                _str_cell(f"B{excel_row}", "Opening", 8, sst),
                _str_cell(f"C{excel_row}", f"Opening Balance ({month})", 8, sst),
                _str_cell(f"D{excel_row}", "Opening Balance", 8, sst),
                _str_cell(f"E{excel_row}", "", 8, sst),
                _str_cell(f"F{excel_row}", "", 8, sst),
                _str_cell(f"G{excel_row}", "", 8, sst),
                _num_cell(f"H{excel_row}", running_balance, 9),
                _str_cell(f"I{excel_row}", currency, 8, sst),
                _str_cell(f"J{excel_row}", f"Starting balance for {month}", 8, sst),
                _str_cell(f"K{excel_row}", "", 8, sst),
            ]
            xml_rows.append(f'<row r="{excel_row}" ht="21" customHeight="1">{"".join(cells)}</row>')
            excel_row += 1

        for entry in month_tx.get(month, []):
            odd = excel_row % 2 == 1
            s_txt = 3 if odd else 2
            s_date = 5 if odd else 4
            s_inc = 13 if odd else 12
            s_exp = 17 if odd else 15
            s_bal = 7 if odd else 6

            tx_type = _normalize_type(entry.get("type"), str(entry.get("category") or ""))
            amount = float(entry.get("amount") or 0.0)
            inc_val = amount if tx_type == "income" else 0.0
            exp_val = amount if tx_type == "expense" else 0.0
            total_income += inc_val
            total_expense += exp_val
            running_balance = round(running_balance + inc_val - exp_val, 2)
            tx_count += 1

            date_val = str(entry.get("date") or "")
            serial = _iso_to_excel_serial(date_val)
            c_date = (
                _int_cell(f"A{excel_row}", serial, s_date)
                if serial is not None
                else _str_cell(f"A{excel_row}", date_val, s_txt, sst)
            )
            c_inc = _num_cell(f"F{excel_row}", inc_val, s_inc) if inc_val > 0 else _str_cell(f"F{excel_row}", "", s_txt, sst)
            c_exp = _num_cell(f"G{excel_row}", exp_val, s_exp) if exp_val > 0 else _str_cell(f"G{excel_row}", "", s_txt, sst)
            bal_formula = f"F{excel_row}-G{excel_row}" if excel_row == 2 else f"H{excel_row - 1}+F{excel_row}-G{excel_row}"
            c_bal = _formula_cell(f"H{excel_row}", bal_formula, s_bal, running_balance)

            cells = [
                c_date,
                _str_cell(f"B{excel_row}", "Income" if tx_type == "income" else "Expense", s_txt, sst),
                _str_cell(f"C{excel_row}", entry.get("title") or "", s_txt, sst),
                _str_cell(f"D{excel_row}", entry.get("category") or ("Other Income" if tx_type == "income" else "Other"), s_txt, sst),
                _str_cell(f"E{excel_row}", entry.get("payment") or "UPI", s_txt, sst),
                c_inc,
                c_exp,
                c_bal,
                _str_cell(f"I{excel_row}", entry.get("currency") or currency, s_txt, sst),
                _str_cell(f"J{excel_row}", entry.get("notes") or "", s_txt, sst),
                _str_cell(f"K{excel_row}", entry.get("id") or "", s_txt, sst),
            ]
            xml_rows.append(f'<row r="{excel_row}" ht="20" customHeight="1">{"".join(cells)}</row>')
            excel_row += 1

    last_data_row = max(1, excel_row - 1)
    if last_data_row >= 2:
        total_row = last_data_row + 1
        t_cells = [
            _str_cell(f"A{total_row}", "TOTAL", 8, sst),
            _str_cell(f"B{total_row}", account_name, 8, sst),
            _str_cell(f"C{total_row}", f"{tx_count} transactions", 8, sst),
            _str_cell(f"D{total_row}", "", 8, sst),
            _str_cell(f"E{total_row}", "", 8, sst),
            _formula_cell(f"F{total_row}", f"SUM(F2:F{last_data_row})", 9, total_income),
            _formula_cell(f"G{total_row}", f"SUM(G2:G{last_data_row})", 9, total_expense),
            _formula_cell(f"H{total_row}", f"H{last_data_row}", 18, running_balance),
            _str_cell(f"I{total_row}", currency, 8, sst),
            _str_cell(f"J{total_row}", f"Current Balance: {running_balance:,.2f}", 8, sst),
            _str_cell(f"K{total_row}", "", 8, sst),
        ]
        xml_rows.append(f'<row r="{total_row}" ht="23" customHeight="1">{"".join(t_cells)}</row>')

    sheet_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetViews><sheetView workbookViewId="0">'
        '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
        '</sheetView></sheetViews>'
        '<sheetFormatPr defaultRowHeight="19"/>'
        f"{_cols_xml(widths)}"
        f'<sheetData>{"".join(xml_rows)}</sheetData>'
        f'<autoFilter ref="A1:K{last_data_row}"/>'
        '</worksheet>'
    )
    return sheet_xml, {
        "last_row": last_data_row,
        "count": tx_count,
        "income": total_income,
        "expense": total_expense,
        "current_balance": running_balance,
    }


def _build_summary_sheet(
    all_entries: List[Dict[str, Any]],
    opening_balances: Dict[str, Dict[str, float]],
    months: List[str],
    ob_last_row: int,
    bank_stats: Dict[str, Dict[str, Any]],
    sst: _SharedStrings,
) -> str:
    widths = [24, 17, 17, 17, 18]
    xml_rows: List[str] = []
    latest_month = months[-1] if months else dt.date.today().strftime("%Y-%m")
    ob_ref = _sheet_ref("Opening Balances")

    # Section 1: Latest Month Closing Balance per bank
    xml_rows.append(
        '<row r="1" ht="26" customHeight="1">'
        + _str_cell("A1", f"Monthly Balance Summary ({latest_month})", 16, sst)
        + "</row>"
    )
    m_headers = ["Bank Account", "Opening Balance", "Month Income", "Month Expense", "Closing Balance"]
    xml_rows.append(
        '<row r="3" ht="24" customHeight="1">'
        + "".join(_str_cell(f"{_col_letter(i)}3", h, 1, sst) for i, h in enumerate(m_headers, start=1))
        + "</row>"
    )

    m_open_tot = 0.0
    m_inc_tot = 0.0
    m_exp_tot = 0.0
    for i, acc in enumerate(BANK_ACCOUNTS):
        r = 4 + i
        odd = r % 2 == 1
        s_txt = 3 if odd else 2
        s_cur = 7 if odd else 6
        s_inc = 13 if odd else 12
        s_exp = 17 if odd else 15

        open_val = float(opening_balances.get(latest_month, {}).get(acc, 0.0))
        m_inc = sum(
            float(e.get("amount") or 0.0)
            for e in all_entries
            if _normalize_account(e.get("account")) == acc
            and str(e.get("date") or "").startswith(latest_month)
            and _normalize_type(e.get("type"), str(e.get("category") or "")) == "income"
        )
        m_exp = sum(
            float(e.get("amount") or 0.0)
            for e in all_entries
            if _normalize_account(e.get("account")) == acc
            and str(e.get("date") or "").startswith(latest_month)
            and _normalize_type(e.get("type"), str(e.get("category") or "")) == "expense"
        )
        m_open_tot += open_val
        m_inc_tot += m_inc
        m_exp_tot += m_exp
        ob_col = _col_letter(2 + i)  # B=SBI, C=HDFC, D=Janata Sahakari
        c_open = _formula_cell(
            f"B{r}",
            f'SUMIF({ob_ref}!$A$2:$A${ob_last_row},"{latest_month}",{ob_ref}!${ob_col}$2:${ob_col}${ob_last_row})',
            s_cur,
            open_val,
        )
        xml_rows.append(
            f'<row r="{r}" ht="21" customHeight="1">'
            f'{_str_cell(f"A{r}", acc, s_txt, sst)}'
            f"{c_open}"
            f'{_num_cell(f"C{r}", m_inc, s_inc)}'
            f'{_num_cell(f"D{r}", m_exp, s_exp)}'
            f'{_formula_cell(f"E{r}", f"B{r}+C{r}-D{r}", s_cur, open_val + m_inc - m_exp)}'
            "</row>"
        )

    m_tot_row = 4 + len(BANK_ACCOUNTS)
    xml_rows.append(
        f'<row r="{m_tot_row}" ht="24" customHeight="1">'
        f'{_str_cell(f"A{m_tot_row}", "TOTAL (" + latest_month + ")", 8, sst)}'
        f'{_formula_cell(f"B{m_tot_row}", f"SUM(B4:B{m_tot_row - 1})", 9, m_open_tot)}'
        f'{_formula_cell(f"C{m_tot_row}", f"SUM(C4:C{m_tot_row - 1})", 9, m_inc_tot)}'
        f'{_formula_cell(f"D{m_tot_row}", f"SUM(D4:D{m_tot_row - 1})", 9, m_exp_tot)}'
        f'{_formula_cell(f"E{m_tot_row}", f"B{m_tot_row}+C{m_tot_row}-D{m_tot_row}", 18, m_open_tot + m_inc_tot - m_exp_tot)}'
        "</row>"
    )

    # Section 2: All-Time Bank Sheet Totals
    all_title_row = m_tot_row + 2
    xml_rows.append(
        f'<row r="{all_title_row}" ht="24" customHeight="1">'
        + _str_cell(f"A{all_title_row}", "All-Time Bank Totals", 16, sst)
        + "</row>"
    )
    all_hdr_row = all_title_row + 1
    a_headers = ["Bank Account", "Transactions", "Total Income", "Total Expense", "Net Cashflow"]
    xml_rows.append(
        f'<row r="{all_hdr_row}" ht="23" customHeight="1">'
        + "".join(_str_cell(f"{_col_letter(i)}{all_hdr_row}", h, 1, sst) for i, h in enumerate(a_headers, start=1))
        + "</row>"
    )

    grand_count = 0
    grand_inc = 0.0
    grand_exp = 0.0
    for i, acc in enumerate(BANK_ACCOUNTS):
        r = all_hdr_row + 1 + i
        odd = r % 2 == 1
        s_txt = 3 if odd else 2
        s_int = 11 if odd else 10
        s_inc = 13 if odd else 12
        s_exp = 17 if odd else 15
        s_net = 7 if odd else 6
        st = bank_stats[acc]
        grand_count += st["count"]
        grand_inc += st["income"]
        grand_exp += st["expense"]
        net = st["income"] - st["expense"]
        ref = _sheet_ref(acc)
        if st["count"] > 0:
            lr = st["last_row"]
            c_cnt = _formula_cell(f"B{r}", f'COUNTIF({ref}!B2:B{lr},"Income")+COUNTIF({ref}!B2:B{lr},"Expense")', s_int, st["count"])
            c_inc = _formula_cell(f"C{r}", f"SUM({ref}!F2:F{lr})", s_inc, st["income"])
            c_exp = _formula_cell(f"D{r}", f"SUM({ref}!G2:G{lr})", s_exp, st["expense"])
        else:
            c_cnt = _int_cell(f"B{r}", 0, s_int)
            c_inc = _num_cell(f"C{r}", 0.0, s_inc)
            c_exp = _num_cell(f"D{r}", 0.0, s_exp)
        xml_rows.append(
            f'<row r="{r}" ht="21" customHeight="1">'
            f'{_str_cell(f"A{r}", acc, s_txt, sst)}{c_cnt}{c_inc}{c_exp}'
            f'{_formula_cell(f"E{r}", f"C{r}-D{r}", s_net, net)}'
            "</row>"
        )

    a_tot_row = all_hdr_row + 1 + len(BANK_ACCOUNTS)
    xml_rows.append(
        f'<row r="{a_tot_row}" ht="24" customHeight="1">'
        f'{_str_cell(f"A{a_tot_row}", "ALL BANKS TOTAL", 8, sst)}'
        f'{_formula_cell(f"B{a_tot_row}", f"SUM(B{all_hdr_row + 1}:B{a_tot_row - 1})", 14, grand_count)}'
        f'{_formula_cell(f"C{a_tot_row}", f"SUM(C{all_hdr_row + 1}:C{a_tot_row - 1})", 9, grand_inc)}'
        f'{_formula_cell(f"D{a_tot_row}", f"SUM(D{all_hdr_row + 1}:D{a_tot_row - 1})", 9, grand_exp)}'
        f'{_formula_cell(f"E{a_tot_row}", f"C{a_tot_row}-D{a_tot_row}", 18, grand_inc - grand_exp)}'
        "</row>"
    )

    # Section 3: Category Breakdown
    cat_title_row = a_tot_row + 2
    xml_rows.append(
        f'<row r="{cat_title_row}" ht="24" customHeight="1">'
        + _str_cell(f"A{cat_title_row}", "Category Breakdown (All Banks)", 16, sst)
        + "</row>"
    )
    cat_hdr_row = cat_title_row + 1
    cat_headers = ["Category", "Type", "Transactions", "Total Amount"]
    xml_rows.append(
        f'<row r="{cat_hdr_row}" ht="23" customHeight="1">'
        + "".join(_str_cell(f"{_col_letter(i)}{cat_hdr_row}", h, 1, sst) for i, h in enumerate(cat_headers, start=1))
        + "</row>"
    )

    cat_totals: Dict[Tuple[str, str], Tuple[int, float]] = {}
    for entry in all_entries:
        t = _normalize_type(entry.get("type"), str(entry.get("category") or ""))
        c = str(entry.get("category") or ("Other Income" if t == "income" else "Other"))
        cnt, amt = cat_totals.get((c, t), (0, 0.0))
        cat_totals[(c, t)] = (cnt + 1, amt + float(entry.get("amount") or 0.0))

    r_cur = cat_hdr_row + 1
    ordered_keys = sorted(cat_totals.keys(), key=lambda k: (0 if k[1] == "income" else 1, -cat_totals[k][1]))
    for cat_name, tx_type in ordered_keys:
        odd = r_cur % 2 == 1
        s_txt = 3 if odd else 2
        s_int = 11 if odd else 10
        s_amt = (13 if odd else 12) if tx_type == "income" else (17 if odd else 15)
        cnt, amt = cat_totals[(cat_name, tx_type)]
        xml_rows.append(
            f'<row r="{r_cur}" ht="20" customHeight="1">'
            f'{_str_cell(f"A{r_cur}", cat_name, s_txt, sst)}'
            f'{_str_cell(f"B{r_cur}", "Income" if tx_type == "income" else "Expense", s_txt, sst)}'
            f'{_int_cell(f"C{r_cur}", cnt, s_int)}'
            f'{_num_cell(f"D{r_cur}", amt, s_amt)}'
            "</row>"
        )
        r_cur += 1

    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetViews><sheetView tabSelected="1" workbookViewId="0"/></sheetViews>'
        '<sheetFormatPr defaultRowHeight="19"/>'
        f"{_cols_xml(widths)}"
        f'<sheetData>{"".join(xml_rows)}</sheetData>'
        '</worksheet>'
    )


def generate_xlsx(
    expenses: List[Dict[str, Any]],
    currency: str = "INR",
    currency_symbol: str = "₹",
    opening_balances: Optional[Dict[str, Dict[str, float]]] = None,
) -> bytes:
    """Build a styled 5-sheet workbook (Summary, Opening Balances, SBI, HDFC, Janata Sahakari)."""
    sst = _SharedStrings()
    ob = _normalize_opening_balances(opening_balances or {})

    grouped: Dict[str, List[Dict[str, Any]]] = {acc: [] for acc in BANK_ACCOUNTS}
    month_set = set(ob.keys())
    for entry in expenses:
        acc = _normalize_account(entry.get("account"))
        grouped[acc].append(entry)
        d = str(entry.get("date") or "")
        if re.match(r"^\d{4}-\d{2}", d):
            month_set.add(d[:7])
    if not month_set:
        month_set.add(dt.date.today().strftime("%Y-%m"))
    months = sorted(month_set)

    ob_xml, ob_last_row = _build_opening_balances_sheet(ob, months, sst)

    bank_sheets: Dict[str, str] = {}
    bank_stats: Dict[str, Dict[str, Any]] = {}
    for acc in BANK_ACCOUNTS:
        xml, stats = _build_bank_sheet(acc, grouped[acc], ob, currency, sst)
        bank_sheets[acc] = xml
        bank_stats[acc] = stats

    summary_xml = _build_summary_sheet(expenses, ob, months, ob_last_row, bank_stats, sst)
    now_iso = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    content_types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '<Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '<Override PartName="/xl/worksheets/sheet3.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '<Override PartName="/xl/worksheets/sheet4.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '<Override PartName="/xl/worksheets/sheet5.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
        '<Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>'
        '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
        '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>'
        '</Types>'
    )

    root_rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
        '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>'
        '</Relationships>'
    )

    workbook_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheets>'
        '<sheet name="Summary" sheetId="1" r:id="rId1"/>'
        '<sheet name="Opening Balances" sheetId="2" r:id="rId2"/>'
        '<sheet name="SBI" sheetId="3" r:id="rId3"/>'
        '<sheet name="HDFC" sheetId="4" r:id="rId4"/>'
        '<sheet name="Janata Sahakari" sheetId="5" r:id="rId5"/>'
        '</sheets>'
        '<calcPr calcId="191029" fullCalcOnLoad="1"/>'
        '</workbook>'
    )

    workbook_rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/>'
        '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet3.xml"/>'
        '<Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet4.xml"/>'
        '<Relationship Id="rId5" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet5.xml"/>'
        '<Relationship Id="rId6" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '<Relationship Id="rId7" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>'
        '</Relationships>'
    )

    core_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" '
        'xmlns:dcterms="http://purl.org/dc/terms/" '
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
        '<dc:title>SpendVibe — Income, Expenses &amp; Opening Balances</dc:title>'
        '<dc:creator>SpendVibe</dc:creator>'
        f'<dcterms:created xsi:type="dcterms:W3CDTF">{now_iso}</dcterms:created>'
        f'<dcterms:modified xsi:type="dcterms:W3CDTF">{now_iso}</dcterms:modified>'
        '</cp:coreProperties>'
    )

    app_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">'
        '<Application>SpendVibe</Application>'
        '</Properties>'
    )

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, mode="w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("[Content_Types].xml", content_types)
        zf.writestr("_rels/.rels", root_rels)
        zf.writestr("docProps/core.xml", core_xml)
        zf.writestr("docProps/app.xml", app_xml)
        zf.writestr("xl/workbook.xml", workbook_xml)
        zf.writestr("xl/_rels/workbook.xml.rels", workbook_rels)
        zf.writestr("xl/styles.xml", _styles_xml(currency_symbol))
        zf.writestr("xl/sharedStrings.xml", sst.to_xml())
        zf.writestr("xl/worksheets/sheet1.xml", summary_xml)
        zf.writestr("xl/worksheets/sheet2.xml", ob_xml)
        zf.writestr("xl/worksheets/sheet3.xml", bank_sheets["SBI"])
        zf.writestr("xl/worksheets/sheet4.xml", bank_sheets["HDFC"])
        zf.writestr("xl/worksheets/sheet5.xml", bank_sheets["Janata Sahakari"])
    return buf.getvalue()


def _strip_ns(tag: str) -> str:
    return tag.rsplit("}", 1)[-1] if "}" in tag else tag


def _load_shared_strings(zf: zipfile.ZipFile) -> List[str]:
    if "xl/sharedStrings.xml" not in zf.namelist():
        return []
    root = ET.fromstring(zf.read("xl/sharedStrings.xml"))
    items: List[str] = []
    for si in root:
        if _strip_ns(si.tag) != "si":
            continue
        items.append("".join(node.text or "" for node in si.iter() if _strip_ns(node.tag) == "t"))
    return items


def _list_sheets(zf: zipfile.ZipFile) -> List[Tuple[str, str]]:
    names = set(zf.namelist())
    result: List[Tuple[str, str]] = []
    if "xl/workbook.xml" in names and "xl/_rels/workbook.xml.rels" in names:
        wb_root = ET.fromstring(zf.read("xl/workbook.xml"))
        rels_root = ET.fromstring(zf.read("xl/_rels/workbook.xml.rels"))
        rid_to_target: Dict[str, str] = {}
        for rel in rels_root:
            if _strip_ns(rel.tag) == "Relationship":
                rid = rel.attrib.get("Id", "")
                target = rel.attrib.get("Target", "").lstrip("/")
                if not target.startswith("xl/"):
                    target = f"xl/{target}"
                rid_to_target[rid] = target
        for elem in wb_root.iter():
            if _strip_ns(elem.tag) == "sheet":
                sheet_name = elem.attrib.get("name", "").strip()
                rid = next((v for k, v in elem.attrib.items() if _strip_ns(k) == "id"), "")
                target = rid_to_target.get(rid)
                if target and target in names:
                    result.append((sheet_name, target))
    if not result and "xl/worksheets/sheet1.xml" in names:
        result.append(("Expenses", "xl/worksheets/sheet1.xml"))
    return result


def _parse_sheet_rows(zf: zipfile.ZipFile, sheet_path: str, sst: List[str]) -> List[Dict[int, str]]:
    root = ET.fromstring(zf.read(sheet_path))
    rows: List[Dict[int, str]] = []
    for elem in root.iter():
        if _strip_ns(elem.tag) != "row":
            continue
        row_map: Dict[int, str] = {}
        for cell in elem:
            if _strip_ns(cell.tag) != "c":
                continue
            ref = cell.attrib.get("r", "")
            match = _CELL_REF_RE.match(ref)
            if not match:
                continue
            col_idx = _col_index(match.group(1))
            cell_type = cell.attrib.get("t", "")
            raw_val = ""
            if cell_type == "inlineStr":
                raw_val = "".join(n.text or "" for n in cell.iter() if _strip_ns(n.tag) == "t")
            else:
                v_node = next((c for c in cell if _strip_ns(c.tag) == "v"), None)
                if v_node is not None and v_node.text is not None:
                    raw_val = v_node.text
                    if cell_type == "s":
                        idx = int(raw_val)
                        raw_val = sst[idx] if 0 <= idx < len(sst) else ""
            row_map[col_idx] = raw_val.strip()
        if row_map:
            rows.append(row_map)
    return rows


def parse_xlsx_full(data: bytes) -> Tuple[List[Dict[str, Any]], Dict[str, Dict[str, float]]]:
    """Parse both transactions (SBI, HDFC, Janata Sahakari) and Opening Balances sheet."""
    opening_balances: Dict[str, Dict[str, float]] = {}
    with zipfile.ZipFile(io.BytesIO(data), mode="r") as zf:
        sst = _load_shared_strings(zf)
        sheets = _list_sheets(zf)

        # Parse Opening Balances sheet if present
        for name, path in sheets:
            if name.strip().lower() == "opening balances":
                rows = _parse_sheet_rows(zf, path, sst)
                if rows:
                    hmap = {v.strip().lower(): k for k, v in rows[0].items()}
                    c_month = hmap.get("month", 1)
                    c_sbi = hmap.get("sbi", 2)
                    c_hdfc = hmap.get("hdfc", 3)
                    c_jsb = hmap.get("janata sahakari", 4)
                    for row in rows[1:]:
                        m = row.get(c_month, "").strip()[:7]
                        if re.fullmatch(r"\d{4}-\d{2}", m):
                            opening_balances[m] = {
                                "SBI": round(_parse_float(row.get(c_sbi, 0)), 2),
                                "HDFC": round(_parse_float(row.get(c_hdfc, 0)), 2),
                                "Janata Sahakari": round(_parse_float(row.get(c_jsb, 0)), 2),
                            }

        bank_sheets = [(name, path) for name, path in sheets if name.lower() in ("sbi", "hdfc", "janata sahakari")]
        target_sheets = bank_sheets if bank_sheets else [
            (name, path)
            for name, path in sheets
            if "summary" not in name.lower() and name.strip().lower() != "opening balances"
        ]
        if not target_sheets and sheets:
            target_sheets = [sheets[0]]

        parsed: List[Dict[str, Any]] = []
        today_iso = dt.date.today().isoformat()

        for sheet_name, sheet_path in target_sheets:
            rows = _parse_sheet_rows(zf, sheet_path, sst)
            if not rows:
                continue
            header_map = {name.strip().lower(): col for col, name in rows[0].items()}
            has_split_cols = ("income" in header_map) or ("expense" in header_map)
            default_account = _normalize_account(sheet_name)

            def get_col(row: Dict[int, str], aliases: List[str]) -> str:
                for a in aliases:
                    if a in header_map:
                        return row.get(header_map[a], "")
                return ""

            for row_num, row in enumerate(rows[1:], start=2):
                date_raw = get_col(row, ["date", "day", "transaction date"]) or row.get(1, "")
                if date_raw.strip().upper() in ("TOTAL", "GRAND TOTAL", "SUMMARY"):
                    continue

                category = get_col(row, ["category", "group"]) or ""
                type_raw = get_col(row, ["type", "txn type", "dr/cr"])
                if type_raw.strip().lower() == "opening":
                    continue

                if has_split_cols:
                    inc_val = _parse_float(get_col(row, ["income", "credit", "deposit"]))
                    exp_val = _parse_float(get_col(row, ["expense", "debit", "withdrawal"]))
                    if inc_val > 0 and exp_val <= 0:
                        tx_type = "income"
                        amount = inc_val
                    elif exp_val > 0:
                        tx_type = "expense"
                        amount = exp_val
                    else:
                        continue
                else:
                    amount = _parse_float(get_col(row, ["amount", "cost", "price", "value", "total"]) or row.get(5, ""))
                    if amount <= 0:
                        continue
                    tx_type = _normalize_type(type_raw, category)

                title = get_col(row, ["title", "description", "item", "expense", "merchant", "name"])
                if not title and not has_split_cols:
                    title = row.get(2, "")
                if re.fullmatch(r"\d+(\.\d+)?", date_raw):
                    date_iso = _excel_serial_to_iso(date_raw)
                elif re.match(r"^\d{4}-\d{2}-\d{2}", date_raw):
                    date_iso = date_raw[:10]
                else:
                    date_iso = today_iso

                if not category:
                    category = "Other Income" if tx_type == "income" else "Other"
                account_raw = get_col(row, ["account", "bank", "bank account"]) or sheet_name
                account = _normalize_account(account_raw) if account_raw else default_account
                payment = get_col(row, ["payment method", "payment", "mode", "method"]) or "UPI"
                currency = get_col(row, ["currency", "curr"]) or "INR"
                notes = get_col(row, ["notes", "note", "memo", "remarks"])
                exp_id = get_col(row, ["id", "uid", "ref"]) or f"imp-{account[:3].lower()}-{date_iso}-{row_num}-{int(round(amount * 100))}"

                parsed.append({
                    "id": exp_id,
                    "type": tx_type,
                    "account": account,
                    "date": date_iso,
                    "title": title or category,
                    "category": category,
                    "payment": payment,
                    "amount": round(amount, 2),
                    "currency": currency,
                    "notes": notes,
                    "createdAt": f"{date_iso}T12:00:00.000Z",
                })

        return parsed, opening_balances


def parse_xlsx(data: bytes) -> List[Dict[str, Any]]:
    """Backwards-compatible helper returning only transaction rows."""
    expenses, _ = parse_xlsx_full(data)
    return expenses
