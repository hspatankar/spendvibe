"""Minimal, zero-dependency .xlsx generator and parser using Python stdlib.

Produces Excel / Google Sheets compatible OOXML workbooks with four sheets:
  1. Summary         - Bank-wise Income / Expense / Net rollup with live formulas
  2. SBI             - All Income & Expenses for SBI
  3. HDFC            - All Income & Expenses for HDFC
  4. Janata Sahakari - All Income & Expenses for Janata Sahakari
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
    text = "" if value is None else str(value)
    return _INVALID_XML_RE.sub("", text)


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
    if "sbi" in val:
        return "SBI"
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
    # Styles index map:
    # 0: Default
    # 1: Header (dark slate bg, white bold)
    # 2: Text left (even)
    # 3: Text left (odd striped)
    # 4: Date center (even)
    # 5: Date center (odd striped)
    # 6: Currency right (even)
    # 7: Currency right (odd striped)
    # 8: Total label (emerald tint, bold)
    # 9: Total currency (emerald tint, bold)
    # 10: Integer right (even)
    # 11: Integer right (odd striped)
    # 12: Income currency green (even)
    # 13: Income currency green (odd striped)
    # 14: Total integer (bold)
    # 15: Expense currency rose/dark (even)
    # 16: Section Title bold
    # 17: Expense currency rose/dark (odd striped)
    # 18: Net label/banner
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
        # 1: header
        '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="left" vertical="center" wrapText="1"/></xf>'
        # 2: text even
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="left" vertical="center"/></xf>'
        # 3: text odd
        '<xf numFmtId="0" fontId="0" fillId="3" borderId="1" xfId="0" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="left" vertical="center"/></xf>'
        # 4: date even
        '<xf numFmtId="165" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="center" vertical="center"/></xf>'
        # 5: date odd
        '<xf numFmtId="165" fontId="0" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="center" vertical="center"/></xf>'
        # 6: currency even
        '<xf numFmtId="164" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 7: currency odd
        '<xf numFmtId="164" fontId="0" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 8: total label
        '<xf numFmtId="0" fontId="2" fillId="4" borderId="2" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="left" vertical="center"/></xf>'
        # 9: total currency
        '<xf numFmtId="164" fontId="2" fillId="4" borderId="2" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 10: integer even
        '<xf numFmtId="1" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 11: integer odd
        '<xf numFmtId="1" fontId="0" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 12: income currency even
        '<xf numFmtId="164" fontId="3" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 13: income currency odd
        '<xf numFmtId="164" fontId="3" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 14: total integer
        '<xf numFmtId="1" fontId="2" fillId="4" borderId="2" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 15: expense currency even
        '<xf numFmtId="164" fontId="4" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 16: section title
        '<xf numFmtId="0" fontId="5" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1">'
        '<alignment horizontal="left" vertical="center"/></xf>'
        # 17: expense currency odd
        '<xf numFmtId="164" fontId="4" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 18: net indigo banner
        '<xf numFmtId="164" fontId="2" fillId="5" borderId="2" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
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


def _build_bank_sheet(
    account_name: str,
    entries: List[Dict[str, Any]],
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
        "Currency",
        "Notes",
        "ID",
    ]
    widths = [13, 11, 28, 19, 17, 15, 15, 10, 30, 22]

    sorted_rows = sorted(
        entries,
        key=lambda e: (str(e.get("date", "")), str(e.get("createdAt", ""))),
        reverse=True,
    )

    xml_rows: List[str] = [
        '<row r="1" ht="24" customHeight="1">'
        + "".join(_str_cell(f"{_col_letter(i)}1", h, 1, sst) for i, h in enumerate(headers, start=1))
        + "</row>"
    ]

    total_income = 0.0
    total_expense = 0.0

    for idx, entry in enumerate(sorted_rows, start=2):
        odd = idx % 2 == 1
        s_txt = 3 if odd else 2
        s_date = 5 if odd else 4
        s_inc = 13 if odd else 12
        s_exp = 17 if odd else 15

        tx_type = _normalize_type(entry.get("type"), str(entry.get("category") or ""))
        amount = float(entry.get("amount") or 0.0)
        inc_val = amount if tx_type == "income" else 0.0
        exp_val = amount if tx_type == "expense" else 0.0
        total_income += inc_val
        total_expense += exp_val

        date_val = str(entry.get("date") or "")
        serial = _iso_to_excel_serial(date_val)
        c_date = (
            _int_cell(f"A{idx}", serial, s_date)
            if serial is not None
            else _str_cell(f"A{idx}", date_val, s_txt, sst)
        )
        c_inc = _num_cell(f"F{idx}", inc_val, s_inc) if inc_val > 0 else _str_cell(f"F{idx}", "", s_txt, sst)
        c_exp = _num_cell(f"G{idx}", exp_val, s_exp) if exp_val > 0 else _str_cell(f"G{idx}", "", s_txt, sst)

        cells = [
            c_date,
            _str_cell(f"B{idx}", "Income" if tx_type == "income" else "Expense", s_txt, sst),
            _str_cell(f"C{idx}", entry.get("title") or "", s_txt, sst),
            _str_cell(f"D{idx}", entry.get("category") or ("Other Income" if tx_type == "income" else "Other"), s_txt, sst),
            _str_cell(f"E{idx}", entry.get("payment") or "UPI", s_txt, sst),
            c_inc,
            c_exp,
            _str_cell(f"H{idx}", entry.get("currency") or currency, s_txt, sst),
            _str_cell(f"I{idx}", entry.get("notes") or "", s_txt, sst),
            _str_cell(f"J{idx}", entry.get("id") or "", s_txt, sst),
        ]
        xml_rows.append(f'<row r="{idx}" ht="20" customHeight="1">{"".join(cells)}</row>')

    last_data_row = max(1, len(sorted_rows) + 1)
    if sorted_rows:
        total_row = last_data_row + 1
        net_val = total_income - total_expense
        t_cells = [
            _str_cell(f"A{total_row}", "TOTAL", 8, sst),
            _str_cell(f"B{total_row}", account_name, 8, sst),
            _str_cell(f"C{total_row}", f"{len(sorted_rows)} transactions", 8, sst),
            _str_cell(f"D{total_row}", "", 8, sst),
            _str_cell(f"E{total_row}", "", 8, sst),
            _formula_cell(f"F{total_row}", f"SUM(F2:F{last_data_row})", 9, total_income),
            _formula_cell(f"G{total_row}", f"SUM(G2:G{last_data_row})", 9, total_expense),
            _str_cell(f"H{total_row}", currency, 8, sst),
            _str_cell(f"I{total_row}", f"Net: {net_val:,.2f}", 8, sst),
            _str_cell(f"J{total_row}", "", 8, sst),
        ]
        xml_rows.append(f'<row r="{total_row}" ht="23" customHeight="1">{"".join(t_cells)}</row>')

    filter_ref = f"A1:J{last_data_row}"
    sheet_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetViews><sheetView workbookViewId="0">'
        '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
        '</sheetView></sheetViews>'
        '<sheetFormatPr defaultRowHeight="19"/>'
        f"{_cols_xml(widths)}"
        f'<sheetData>{"".join(xml_rows)}</sheetData>'
        f'<autoFilter ref="{filter_ref}"/>'
        '</worksheet>'
    )
    stats = {
        "last_row": last_data_row,
        "count": len(sorted_rows),
        "income": total_income,
        "expense": total_expense,
    }
    return sheet_xml, stats


def _build_summary_sheet(
    all_entries: List[Dict[str, Any]],
    bank_stats: Dict[str, Dict[str, Any]],
    sst: _SharedStrings,
) -> str:
    widths = [24, 15, 18, 18, 18]
    xml_rows: List[str] = []

    xml_rows.append(
        '<row r="1" ht="26" customHeight="1">'
        + _str_cell("A1", "SpendVibe — Bank Account Summary", 16, sst)
        + "</row>"
    )

    headers = ["Bank Account", "Transactions", "Total Income", "Total Expense", "Net Balance"]
    xml_rows.append(
        '<row r="3" ht="24" customHeight="1">'
        + "".join(_str_cell(f"{_col_letter(i)}3", h, 1, sst) for i, h in enumerate(headers, start=1))
        + "</row>"
    )

    grand_count = 0
    grand_inc = 0.0
    grand_exp = 0.0
    for idx, acc in enumerate(BANK_ACCOUNTS, start=4):
        odd = idx % 2 == 1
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
            c_cnt = _formula_cell(f"B{idx}", f"COUNTA({ref}!C2:C{lr})", s_int, st["count"])
            c_inc = _formula_cell(f"C{idx}", f"SUM({ref}!F2:F{lr})", s_inc, st["income"])
            c_exp = _formula_cell(f"D{idx}", f"SUM({ref}!G2:G{lr})", s_exp, st["expense"])
        else:
            c_cnt = _int_cell(f"B{idx}", 0, s_int)
            c_inc = _num_cell(f"C{idx}", 0.0, s_inc)
            c_exp = _num_cell(f"D{idx}", 0.0, s_exp)
        c_net = _formula_cell(f"E{idx}", f"C{idx}-D{idx}", s_net, net)
        xml_rows.append(
            f'<row r="{idx}" ht="21" customHeight="1">'
            f'{_str_cell(f"A{idx}", acc, s_txt, sst)}{c_cnt}{c_inc}{c_exp}{c_net}'
            "</row>"
        )

    tot_row = 4 + len(BANK_ACCOUNTS)
    xml_rows.append(
        f'<row r="{tot_row}" ht="24" customHeight="1">'
        f'{_str_cell(f"A{tot_row}", "ALL BANKS TOTAL", 8, sst)}'
        f'{_formula_cell(f"B{tot_row}", f"SUM(B4:B{tot_row - 1})", 14, grand_count)}'
        f'{_formula_cell(f"C{tot_row}", f"SUM(C4:C{tot_row - 1})", 9, grand_inc)}'
        f'{_formula_cell(f"D{tot_row}", f"SUM(D4:D{tot_row - 1})", 9, grand_exp)}'
        f'{_formula_cell(f"E{tot_row}", f"C{tot_row}-D{tot_row}", 18, grand_inc - grand_exp)}'
        "</row>"
    )

    # Category Breakdown table (Expenses & Income combined)
    cat_title_row = tot_row + 2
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
    if not ordered_keys:
        ordered_keys = [(c, "income") for c in INCOME_CATEGORIES[:3]] + [(c, "expense") for c in EXPENSE_CATEGORIES[:3]]

    for cat_name, tx_type in ordered_keys:
        odd = r_cur % 2 == 1
        s_txt = 3 if odd else 2
        s_int = 11 if odd else 10
        s_amt = (13 if odd else 12) if tx_type == "income" else (17 if odd else 15)
        cnt, amt = cat_totals.get((cat_name, tx_type), (0, 0.0))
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
) -> bytes:
    """Build a styled 4-sheet workbook (Summary, SBI, HDFC, Janata Sahakari)."""
    sst = _SharedStrings()

    grouped: Dict[str, List[Dict[str, Any]]] = {acc: [] for acc in BANK_ACCOUNTS}
    for entry in expenses:
        acc = _normalize_account(entry.get("account"))
        grouped[acc].append(entry)

    bank_sheets: Dict[str, str] = {}
    bank_stats: Dict[str, Dict[str, Any]] = {}
    for acc in BANK_ACCOUNTS:
        xml, stats = _build_bank_sheet(acc, grouped[acc], currency, sst)
        bank_sheets[acc] = xml
        bank_stats[acc] = stats

    summary_xml = _build_summary_sheet(expenses, bank_stats, sst)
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
        '<sheet name="SBI" sheetId="2" r:id="rId2"/>'
        '<sheet name="HDFC" sheetId="3" r:id="rId3"/>'
        '<sheet name="Janata Sahakari" sheetId="4" r:id="rId4"/>'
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
        '<Relationship Id="rId5" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '<Relationship Id="rId6" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>'
        '</Relationships>'
    )

    core_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" '
        'xmlns:dcterms="http://purl.org/dc/terms/" '
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
        '<dc:title>SpendVibe — Income &amp; Expenses (SBI, HDFC, Janata Sahakari)</dc:title>'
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
        zf.writestr("xl/worksheets/sheet2.xml", bank_sheets["SBI"])
        zf.writestr("xl/worksheets/sheet3.xml", bank_sheets["HDFC"])
        zf.writestr("xl/worksheets/sheet4.xml", bank_sheets["Janata Sahakari"])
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
    """Return list of (sheet_name, target_zip_path) pairs."""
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


def _parse_float(raw: str) -> float:
    cleaned = re.sub(r"[^0-9.\-]", "", str(raw or ""))
    try:
        return float(cleaned)
    except ValueError:
        return 0.0


def parse_xlsx(data: bytes) -> List[Dict[str, Any]]:
    """Parse multi-bank SpendVibe workbooks (SBI, HDFC, Janata Sahakari) or legacy Expenses sheets."""
    with zipfile.ZipFile(io.BytesIO(data), mode="r") as zf:
        sst = _load_shared_strings(zf)
        sheets = _list_sheets(zf)

        bank_sheets = [(name, path) for name, path in sheets if name.lower() in ("sbi", "hdfc", "janata sahakari")]
        target_sheets = bank_sheets if bank_sheets else [
            (name, path) for name, path in sheets if "summary" not in name.lower()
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

        return parsed
