# SpendVibe (Rails 8.1)

A personal **income & expense tracker** for **desktop and phone**, built with **Ruby 4.0.10** and **Rails 8.1.4.1**, using a styled 4-sheet **`.xlsx` workbook on Google Drive** as the single source of truth.

## Key Features
- **Real `.xlsx` Source of Truth (4 Styled Sheets via `caxlsx` & `roo`)**:
  1. `Summary` — bank-wise `Opening Balance`, `Total Income`, `Total Expense`, `Net Flow`, `Closing Balance`, and entry count using live Excel formulas, plus monthly cashflow and category breakdowns.
  2. `SBI`, `HDFC`, `Janata Sahakari` — separate sheet per bank with editable Opening Balance (`A4`), separate Income/Expense columns, chronological running balance formulas, frozen header, auto-filter, totals row, and INR (`₹`) formatting.
- **Persistent Server-Side Google OAuth 2.0**:
  - Uses the **Authorization Code Flow** with `access_type=offline` and an **AES-256-GCM encrypted refresh token** stored server-side in SQLite (`drive_sessions`).
  - **Refresh the page, close the tab, or reopen tomorrow** — Rails refreshes your Google token automatically and pulls fresh `.xlsx` bytes directly from Drive.
  - **Zero expense data in SQLite, cookies, `localStorage`, or `sessionStorage`**. The browser cookie holds only a random HttpOnly session ID UUID.
- **Bank Statement & `.xlsx` Upload**:
  - Upload `.xlsx` or `.csv` statements from **SBI**, **HDFC**, **Janata Sahakari**, or a previous SpendVibe workbook.
  - Auto-detects headers past preamble rows, guesses **Bank**, **Payment Mode** (`UPI`, `NEFT / IMPS`, `Auto-Debit`, etc.), and **Category** from Indian narration strings.
  - **1-to-1 Duplicate Detection** flags exact matches (`Duplicate`, unchecked) and ±2-day matches (`Similar`, checked) in an interactive preview screen before merging straight into Drive.
- **Local `.xlsx` Mode**: Start a blank 4-sheet workbook or open an existing `.xlsx` without Google OAuth; download anytime.
- **Desktop + Phone PWA**: Responsive ledger table on desktop, tap-to-edit cards & sticky `+ Income` / `− Expense` bar on phone, crisp SVG charts, light/dark toggle, and installable PWA manifest.

## Quick Start (Local)
```bash
# Requires Ruby 4.0.10 (rbenv)
bundle install
bin/rails db:prepare
bin/rails server
```
Open **http://localhost:3000**.

## Google OAuth Setup (Web Application)
1. Copy `.env.example` to `.env` (gitignored — never commit real secrets!).
2. In [Google Cloud Console](https://console.cloud.google.com/), create/select a project and enable **Google Drive API**.
3. Configure **OAuth consent screen** → External → add your Gmail as a Test User.
4. Create an **OAuth 2.0 Client ID** → **Web application** with Authorized Redirect URI:
   - Local: `http://localhost:3000/auth/google/callback`
   - Production: `https://<your-app-domain>/auth/google/callback`
5. Put `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET` in `.env` (or enter them in the **Connect Drive** page — encrypted server-side).
6. Sign in once with Google. SpendVibe creates/opens `SpendVibe/SpendVibe.xlsx` using minimal `drive.file` scope (check the optional broader `drive` scope box only to open an existing `.xlsx` created outside SpendVibe).

## Running Tests
```bash
bin/rails test
```
Tests exercise real binary `.xlsx` generation (`caxlsx`) + parsing (`roo`), SBI/HDFC statement importing, 1-to-1 duplicate detection, and full Rails controller integration flows (including verifying zero financial data in cookies).
