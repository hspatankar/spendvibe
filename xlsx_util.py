"""Minimal, zero-dependency .xlsx generator and parser using Python stdlib.

Produces Excel / Google Sheets compatible OOXML workbooks with three sheets:
  1. Expenses         - All transactions with styling, autofilter, freeze panes, and SUM total
  2. Category Summary - Live COUNTIF / SUMIF / % Share formulas
  3. Daily Summary    - Date-level rollups with SUM formulas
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
DEFAULT_CATEGORIES = [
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

_INVALID_XML_RE = re.compile(
    r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x84\x86-\x9f]"
)
_CELL_REF_RE = re.compile(r"^([A-Z]+)(\d+)$")


def _clean_text(value: Any) -> str:
    text = "" if value is None else str(value)
    return _INVALID_XML_RE.sub("", text)


def _xml_text(value: Any) -> str:
    return escape(_clean_text(value), {'"': "&quot;"})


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
        days = int(serial)
        # Excel 1900 leap-year bug is already compensated by EXCEL_EPOCH = 1899-12-30
        return (EXCEL_EPOCH + dt.timedelta(days=days)).isoformat()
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
            preserve = ' xml:space="preserve"' if (s.startswith(" ") or s.endswith(" ") or "\n" in s) else ""
            parts.append(f"<si><t{preserve}>{escaped}</t></si>")
        parts.append("</sst>")
        return "".join(parts)


def _inline_str_cell(ref: str, value: Any, style: int, sst: _SharedStrings) -> str:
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
    return f'<c r="{ref}" s="{style}"><f>{f_esc}</f><v>{cached:.4f}</v></c>'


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
    # 8: Total label (soft slate-green tint, bold)
    # 9: Total currency (soft slate-green tint, bold)
    # 10: Integer right (even)
    # 11: Integer right (odd striped)
    # 12: Percent right (even)
    # 13: Percent right (odd striped)
    # 14: Total integer (bold)
    # 15: Total percent (bold)
    # 16: Sheet Title banner
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<numFmts count="3">'
        f'<numFmt numFmtId="164" formatCode="&quot;{sym}&quot;#,##0.00"/>'
        '<numFmt numFmtId="165" formatCode="yyyy-mm-dd"/>'
        '<numFmt numFmtId="166" formatCode="0.0%"/>'
        '</numFmts>'
        '<fonts count="4">'
        '<font><sz val="10"/><color rgb="FF0F172A"/><name val="Calibri"/></font>'
        '<font><b/><sz val="10"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>'
        '<font><b/><sz val="10"/><color rgb="FF064E3B"/><name val="Calibri"/></font>'
        '<font><b/><sz val="13"/><color rgb="FF0F172A"/><name val="Calibri"/></font>'
        '</fonts>'
        '<fills count="5">'
        '<fill><patternFill patternType="none"/></fill>'
        '<fill><patternFill patternType="gray125"/></fill>'
        '<fill><patternFill patternType="solid"><fgColor rgb="FF0F172A"/><bgColor indexed="64"/></patternFill></fill>'
        '<fill><patternFill patternType="solid"><fgColor rgb="FFF8FAFC"/><bgColor indexed="64"/></patternFill></fill>'
        '<fill><patternFill patternType="solid"><fgColor rgb="FFD1FAE5"/><bgColor indexed="64"/></patternFill></fill>'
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
        '<cellXfs count="17">'
        # 0: default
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
        # 12: percent even
        '<xf numFmtId="166" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 13: percent odd
        '<xf numFmtId="166" fontId="0" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 14: total integer
        '<xf numFmtId="1" fontId="2" fillId="4" borderId="2" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 15: total percent
        '<xf numFmtId="166" fontId="2" fillId="4" borderId="2" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="right" vertical="center"/></xf>'
        # 16: title
        '<xf numFmtId="0" fontId="3" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1">'
        '<alignment horizontal="left" vertical="center"/></xf>'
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


def _build_expenses_sheet(expenses: List[Dict[str, Any]], currency: str, sst: _SharedStrings) -> Tuple[str, int]:
    headers = ["Date", "Title", "Category", "Payment Method", "Amount", "Currency", "Notes", "ID"]
    widths = [13, 30, 19, 17, 15, 10, 32, 22]

    sorted_rows = sorted(
        expenses,
        key=lambda e: (str(e.get("date", "")), str(e.get("createdAt", ""))),
        reverse=True,
    )

    xml_rows: List[str] = []
    # Header row
    header_cells = [
        _inline_str_cell(f"{_col_letter(i)}1", h, 1, sst) for i, h in enumerate(headers, start=1)
    ]
    xml_rows.append(f'<row r="1" ht="24" customHeight="1">{"".join(header_cells)}</row>')

    total_amount = 0.0
    for idx, exp in enumerate(sorted_rows, start=2):
        odd = (idx % 2 == 1)
        s_txt = 3 if odd else 2
        s_date = 5 if odd else 4
        s_cur = 7 if odd else 6
        amount = float(exp.get("amount") or 0.0)
        total_amount += amount

        date_val = str(exp.get("date") or "")
        serial = _iso_to_excel_serial(date_val)
        c_date = (
            _int_cell(f"A{idx}", serial, s_date)
            if serial is not None
            else _inline_str_cell(f"A{idx}", date_val, s_txt, sst)
        )
        cells = [
            c_date,
            _inline_str_cell(f"B{idx}", exp.get("title") or "", s_txt, sst),
            _inline_str_cell(f"C{idx}", exp.get("category") or "Other", s_txt, sst),
            _inline_str_cell(f"D{idx}", exp.get("payment") or "UPI", s_txt, sst),
            _num_cell(f"E{idx}", amount, s_cur),
            _inline_str_cell(f"F{idx}", exp.get("currency") or currency, s_txt, sst),
            _inline_str_cell(f"G{idx}", exp.get("notes") or "", s_txt, sst),
            _inline_str_cell(f"H{idx}", exp.get("id") or "", s_txt, sst),
        ]
        xml_rows.append(f'<row r="{idx}" ht="20" customHeight="1">{"".join(cells)}</row>')

    last_data_row = max(1, len(sorted_rows) + 1)
    total_row = last_data_row + 1
    if sorted_rows:
        sum_formula = f"SUM(E2:E{last_data_row})"
        t_cells = [
            _inline_str_cell(f"A{total_row}", "TOTAL", 8, sst),
            _inline_str_cell(f"B{total_row}", f"{len(sorted_rows)} transactions", 8, sst),
            _inline_str_cell(f"C{total_row}", "", 8, sst),
            _inline_str_cell(f"D{total_row}", "", 8, sst),
            _formula_cell(f"E{total_row}", sum_formula, 9, total_amount),
            _inline_str_cell(f"F{total_row}", currency, 8, sst),
            _inline_str_cell(f"G{total_row}", "", 8, sst),
            _inline_str_cell(f"H{total_row}", "", 8, sst),
        ]
        xml_rows.append(f'<row r="{total_row}" ht="23" customHeight="1">{"".join(t_cells)}</row>')

    filter_ref = f"A1:H{last_data_row}"
    sheet = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetViews><sheetView tabSelected="1" workbookViewId="0">'
        '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
        '</sheetView></sheetViews>'
        '<sheetFormatPr defaultRowHeight="19"/>'
        f"{_cols_xml(widths)}"
        f'<sheetData>{"".join(xml_rows)}</sheetData>'
        f'<autoFilter ref="{filter_ref}"/>'
        '</worksheet>'
    )
    return sheet, last_data_row


def _build_category_sheet(expenses: List[Dict[str, Any]], exp_last_row: int, sst: _SharedStrings) -> str:
    widths = [24, 15, 18, 13]
    categories: List[str] = list(DEFAULT_CATEGORIES)
    totals: Dict[str, Tuple[int, float]] = {}
    grand_total = 0.0
    for exp in expenses:
        cat = str(exp.get("category") or "Other")
        if cat not in categories:
            categories.append(cat)
        cnt, amt = totals.get(cat, (0, 0.0))
        val = float(exp.get("amount") or 0.0)
        totals[cat] = (cnt + 1, amt + val)
        grand_total += val

    xml_rows: List[str] = []
    headers = ["Category", "Transactions", "Total Spent", "% Share"]
    xml_rows.append(
        '<row r="1" ht="24" customHeight="1">'
        + "".join(_inline_str_cell(f"{_col_letter(i)}1", h, 1, sst) for i, h in enumerate(headers, start=1))
        + "</row>"
    )

    last_cat_row = len(categories) + 1
    total_row = last_cat_row + 1
    has_data = len(expenses) > 0 and exp_last_row >= 2

    for i, cat in enumerate(categories, start=2):
        odd = (i % 2 == 1)
        s_txt = 3 if odd else 2
        s_int = 11 if odd else 10
        s_cur = 7 if odd else 6
        s_pct = 13 if odd else 12
        cnt, amt = totals.get(cat, (0, 0.0))
        share = (amt / grand_total) if grand_total > 0 else 0.0

        if has_data:
            c_cnt = _formula_cell(f"B{i}", f"COUNTIF(Expenses!$C$2:$C${exp_last_row},A{i})", s_int, cnt)
            c_amt = _formula_cell(f"C{i}", f"SUMIF(Expenses!$C$2:$C${exp_last_row},A{i},Expenses!$E$2:$E${exp_last_row})", s_cur, amt)
        else:
            c_cnt = _int_cell(f"B{i}", 0, s_int)
            c_amt = _num_cell(f"C{i}", 0.0, s_cur)

        c_pct = _formula_cell(f"D{i}", f"IF($C${total_row}=0,0,C{i}/$C${total_row})", s_pct, share)
        xml_rows.append(
            f'<row r="{i}" ht="20" customHeight="1">'
            f'{_inline_str_cell(f"A{i}", cat, s_txt, sst)}{c_cnt}{c_amt}{c_pct}'
            f"</row>"
        )

    xml_rows.append(
        f'<row r="{total_row}" ht="23" customHeight="1">'
        f'{_inline_str_cell(f"A{total_row}", "TOTAL", 8, sst)}'
        f'{_formula_cell(f"B{total_row}", f"SUM(B2:B{last_cat_row})", 14, len(expenses))}'
        f'{_formula_cell(f"C{total_row}", f"SUM(C2:C{last_cat_row})", 9, grand_total)}'
        f'{_formula_cell(f"D{total_row}", f"SUM(D2:D{last_cat_row})", 15, 1.0 if grand_total > 0 else 0.0)}'
        f"</row>"
    )

    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetViews><sheetView workbookViewId="0">'
        '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
        '</sheetView></sheetViews>'
        '<sheetFormatPr defaultRowHeight="19"/>'
        f"{_cols_xml(widths)}"
        f'<sheetData>{"".join(xml_rows)}</sheetData>'
        '</worksheet>'
    )


def _build_daily_sheet(expenses: List[Dict[str, Any]], sst: _SharedStrings) -> str:
    widths = [15, 15, 18]
    by_day: Dict[str, Tuple[int, float]] = {}
    grand_total = 0.0
    for exp in expenses:
        d = str(exp.get("date") or "")
        cnt, amt = by_day.get(d, (0, 0.0))
        val = float(exp.get("amount") or 0.0)
        by_day[d] = (cnt + 1, amt + val)
        grand_total += val

    days_sorted = sorted(by_day.keys(), reverse=True)
    xml_rows: List[str] = [
        '<row r="1" ht="24" customHeight="1">'
        + _inline_str_cell("A1", "Date", 1, sst)
        + _inline_str_cell("B1", "Transactions", 1, sst)
        + _inline_str_cell("C1", "Total Spent", 1, sst)
        + "</row>"
    ]

    for i, day in enumerate(days_sorted, start=2):
        odd = (i % 2 == 1)
        s_txt = 3 if odd else 2
        s_date = 5 if odd else 4
        s_int = 11 if odd else 10
        s_cur = 7 if odd else 6
        cnt, amt = by_day[day]
        serial = _iso_to_excel_serial(day)
        c_date = (
            _int_cell(f"A{i}", serial, s_date)
            if serial is not None
            else _inline_str_cell(f"A{i}", day, s_txt, sst)
        )
        xml_rows.append(
            f'<row r="{i}" ht="20" customHeight="1">'
            f'{c_date}{_int_cell(f"B{i}", cnt, s_int)}{_num_cell(f"C{i}", amt, s_cur)}'
            f"</row>"
        )

    if days_sorted:
        last_row = len(days_sorted) + 1
        total_row = last_row + 1
        xml_rows.append(
            f'<row r="{total_row}" ht="23" customHeight="1">'
            f'{_inline_str_cell(f"A{total_row}", "TOTAL", 8, sst)}'
            f'{_formula_cell(f"B{total_row}", f"SUM(B2:B{last_row})", 14, len(expenses))}'
            f'{_formula_cell(f"C{total_row}", f"SUM(C2:C{last_row})", 9, grand_total)}'
            f"</row>"
        )

    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetViews><sheetView workbookViewId="0">'
        '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
        '</sheetView></sheetViews>'
        '<sheetFormatPr defaultRowHeight="19"/>'
        f"{_cols_xml(widths)}"
        f'<sheetData>{"".join(xml_rows)}</sheetData>'
        '</worksheet>'
    )


def generate_xlsx(expenses: List[Dict[str, Any]], currency: str = "INR", currency_symbol: str = "₹") -> bytes:
    """Build a styled multi-sheet .xlsx workbook in memory and return its bytes."""
    sst = _SharedStrings()
    sheet1_xml, exp_last_row = _build_expenses_sheet(expenses, currency, sst)
    sheet2_xml = _build_category_sheet(expenses, exp_last_row, sst)
    sheet3_xml = _build_daily_sheet(expenses, sst)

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
        '<sheet name="Expenses" sheetId="1" r:id="rId1"/>'
        '<sheet name="Category Summary" sheetId="2" r:id="rId2"/>'
        '<sheet name="Daily Summary" sheetId="3" r:id="rId3"/>'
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
        '<Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '<Relationship Id="rId5" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>'
        '</Relationships>'
    )

    core_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" '
        'xmlns:dcterms="http://purl.org/dc/terms/" '
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
        '<dc:title>Daily Expenses</dc:title>'
        '<dc:creator>SpendVibe Expense Tracker</dc:creator>'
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
        zf.writestr("xl/worksheets/sheet1.xml", sheet1_xml)
        zf.writestr("xl/worksheets/sheet2.xml", sheet2_xml)
        zf.writestr("xl/worksheets/sheet3.xml", sheet3_xml)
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
        texts = [node.text or "" for node in si.iter() if _strip_ns(node.tag) == "t"]
        items.append("".join(texts))
    return items


def _find_expenses_sheet_path(zf: zipfile.ZipFile) -> str:
    names = set(zf.namelist())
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

        first_target = None
        for elem in wb_root.iter():
            if _strip_ns(elem.tag) == "sheet":
                sheet_name = elem.attrib.get("name", "").strip().lower()
                rid = ""
                for k, v in elem.attrib.items():
                    if _strip_ns(k) == "id":
                        rid = v
                        break
                target = rid_to_target.get(rid)
                if target and target in names:
                    if first_target is None:
                        first_target = target
                    if sheet_name == "expenses":
                        return target
        if first_target:
            return first_target
    return "xl/worksheets/sheet1.xml"


def parse_xlsx(data: bytes) -> List[Dict[str, Any]]:
    """Parse an Expenses .xlsx file (from SpendVibe, Google Sheets, or Excel) into dicts."""
    with zipfile.ZipFile(io.BytesIO(data), mode="r") as zf:
        sst = _load_shared_strings(zf)
        sheet_path = _find_expenses_sheet_path(zf)
        if sheet_path not in zf.namelist():
            raise ValueError("Could not find worksheet inside .xlsx file.")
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

    if not rows:
        return []

    header_row = rows[0]
    header_map: Dict[str, int] = {}
    for col_idx, name in header_row.items():
        key = name.strip().lower()
        header_map[key] = col_idx

    def get_col(row: Dict[int, str], aliases: List[str], default_col: int) -> str:
        for alias in aliases:
            if alias in header_map:
                return row.get(header_map[alias], "")
        return row.get(default_col, "")

    parsed: List[Dict[str, Any]] = []
    today_iso = dt.date.today().isoformat()
    for row_num, row in enumerate(rows[1:], start=2):
        date_raw = get_col(row, ["date", "day", "transaction date"], 1)
        if date_raw.upper() in ("TOTAL", "GRAND TOTAL", "SUMMARY"):
            continue
        title = get_col(row, ["title", "description", "item", "expense", "merchant", "name"], 2)
        amount_raw = get_col(row, ["amount", "cost", "price", "value", "total"], 5)
        if not title and not amount_raw:
            continue
        amount_clean = re.sub(r"[^0-9.\-]", "", str(amount_raw))
        try:
            amount = float(amount_clean)
        except ValueError:
            continue
        if amount <= 0:
            continue

        # Convert Excel serial dates to ISO YYYY-MM-DD
        if re.fullmatch(r"\d+(\.\d+)?", date_raw):
            date_iso = _excel_serial_to_iso(date_raw)
        elif re.match(r"^\d{4}-\d{2}-\d{2}", date_raw):
            date_iso = date_raw[:10]
        else:
            date_iso = today_iso

        category = get_col(row, ["category", "type", "group"], 3) or "Other"
        payment = get_col(row, ["payment method", "payment", "mode", "method", "account"], 4) or "UPI"
        currency = get_col(row, ["currency", "curr"], 6) or "INR"
        notes = get_col(row, ["notes", "note", "memo", "remarks"], 7)
        exp_id = get_col(row, ["id", "uid", "ref"], 8) or f"imp-{date_iso}-{row_num}-{int(round(amount * 100))}"

        parsed.append({
            "id": exp_id,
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
