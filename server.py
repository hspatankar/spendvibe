#!/usr/bin/env python3
"""Zero-dependency local HTTP server for SpendVibe Daily Expense Tracker."""

from __future__ import annotations

import base64
import json
import mimetypes
import os
import sys
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Dict

from xlsx_util import generate_xlsx, parse_xlsx_full

BASE_DIR = Path(__file__).resolve().parent
DATA_DIR = BASE_DIR / "data"
DATA_FILE = DATA_DIR / "state.json"

CURRENCY_SYMBOLS = {
    "INR": "₹",
    "USD": "$",
    "EUR": "€",
    "GBP": "£",
    "JPY": "¥",
}


def load_state() -> Dict[str, Any]:
    if DATA_FILE.exists():
        try:
            return json.loads(DATA_FILE.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, OSError):
            pass
    return {
        "expenses": [],
        "openingBalances": {},
        "settings": {
            "currency": "INR",
            "dailyBudget": 1500,
            "monthlyBudget": 40000,
            "theme": "dark",
            "driveFileName": "Daily_Expenses.xlsx",
            "driveFolderName": "SpendVibe Expenses",
            "autoSync": True,
        },
    }


def save_state(state: Dict[str, Any]) -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    tmp = DATA_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(DATA_FILE)


class SpendVibeHandler(BaseHTTPRequestHandler):
    server_version = "SpendVibe/1.0"

    def log_message(self, fmt: str, *args: Any) -> None:
        if os.environ.get("SPENDVIBE_QUIET") != "1":
            super().log_message(fmt, *args)

    def _send_json(self, code: int, payload: Any) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _read_body(self, max_bytes: int = 25 * 1024 * 1024) -> bytes:
        length = int(self.headers.get("Content-Length", "0") or 0)
        if length < 0 or length > max_bytes:
            raise ValueError("Payload too large")
        return self.rfile.read(length)

    def do_GET(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path == "/api/health":
            self._send_json(200, {"ok": True, "app": "SpendVibe"})
            return

        if path == "/api/state":
            self._send_json(200, load_state())
            return

        if path == "/api/xlsx":
            state = load_state()
            settings = state.get("settings") or {}
            currency = str(settings.get("currency") or "INR")
            symbol = CURRENCY_SYMBOLS.get(currency, currency)
            data = generate_xlsx(
                state.get("expenses") or [],
                currency=currency,
                currency_symbol=symbol,
                opening_balances=state.get("openingBalances") or {},
            )
            file_name = str(settings.get("driveFileName") or "Daily_Expenses.xlsx")
            if not file_name.lower().endswith(".xlsx"):
                file_name += ".xlsx"
            self.send_response(200)
            self.send_header(
                "Content-Type",
                "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            )
            self.send_header("Content-Disposition", f'attachment; filename="{file_name}"')
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)
            return

        self._serve_static(path)

    def do_POST(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path == "/api/state":
            try:
                raw = self._read_body()
                payload = json.loads(raw.decode("utf-8"))
                if not isinstance(payload, dict) or not isinstance(payload.get("expenses"), list):
                    self._send_json(400, {"error": "Invalid state payload"})
                    return
                save_state(payload)
                self._send_json(200, {"ok": True, "count": len(payload["expenses"])})
            except (ValueError, json.JSONDecodeError) as exc:
                self._send_json(400, {"error": str(exc)})
            return

        if path == "/api/xlsx":
            try:
                raw = self._read_body()
                payload = json.loads(raw.decode("utf-8"))
                expenses = payload.get("expenses") or []
                currency = str(payload.get("currency") or "INR")
                symbol = CURRENCY_SYMBOLS.get(currency, currency)
                file_name = str(payload.get("fileName") or "Daily_Expenses.xlsx")
                if not file_name.lower().endswith(".xlsx"):
                    file_name += ".xlsx"
                data = generate_xlsx(
                    expenses,
                    currency=currency,
                    currency_symbol=symbol,
                    opening_balances=payload.get("openingBalances") or {},
                )
                self.send_response(200)
                self.send_header(
                    "Content-Type",
                    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                )
                self.send_header("Content-Disposition", f'attachment; filename="{file_name}"')
                self.send_header("Content-Length", str(len(data)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(data)
            except (ValueError, json.JSONDecodeError) as exc:
                self._send_json(400, {"error": str(exc)})
            return

        if path == "/api/import-xlsx":
            try:
                content_type = self.headers.get("Content-Type", "")
                raw = self._read_body()
                if "application/json" in content_type:
                    payload = json.loads(raw.decode("utf-8"))
                    data = base64.b64decode(payload.get("dataBase64", ""))
                else:
                    data = raw
                expenses, opening_balances = parse_xlsx_full(data)
                self._send_json(
                    200,
                    {
                        "ok": True,
                        "expenses": expenses,
                        "openingBalances": opening_balances,
                        "count": len(expenses),
                    },
                )
            except Exception as exc:
                self._send_json(400, {"error": f"Failed to parse .xlsx file: {exc}"})
            return

        self._send_json(404, {"error": "Not found"})

    def _serve_static(self, req_path: str) -> None:
        if req_path in ("", "/"):
            rel = "index.html"
        else:
            rel = req_path.lstrip("/")
        if rel.startswith("data/") or ".." in Path(rel).parts:
            self._send_json(403, {"error": "Forbidden"})
            return
        file_path = (BASE_DIR / rel).resolve()
        if not str(file_path).startswith(str(BASE_DIR)) or not file_path.is_file():
            self._send_json(404, {"error": "Not found"})
            return
        mime, _ = mimetypes.guess_type(str(file_path))
        data = file_path.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", f"{mime or 'application/octet-stream'}")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)


def main() -> None:
    host = os.environ.get("HOST", "127.0.0.1")
    port = int(os.environ.get("PORT", sys.argv[1] if len(sys.argv) > 1 else "8080"))
    server = ThreadingHTTPServer((host, port), SpendVibeHandler)
    url = f"http://localhost:{port}"
    print(f"✨ SpendVibe is running at {url}")
    print(f"   Local backup file: {DATA_FILE}")
    print("   Press Ctrl+C to stop.")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down SpendVibe.")
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
