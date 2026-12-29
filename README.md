# SpendVibe — Full-Fledged Local Rails 8.1 + PostgreSQL Finance Tracker

A local-first **personal income & expense tracker** built with **Ruby 4.0.10**, **Rails 8.1.4.1**, and **PostgreSQL 15**, with **on-demand `.xlsx` sync to Google Drive** (every bank account gets its own styled sheet tab!).

## Database Schema (PostgreSQL)
- **`banks`** — Bank directory (`SBI`, `HDFC`, `Janata Sahakari`, plus any custom banks you add)
- **`bank_accounts`** — Unlimited bank accounts (`Savings`, `Current`, `FD`, `Credit Card`, `Cash`, `Wallet`, `Investment`), opening balance, last 4 digits, color, and Excel sheet tab name (≤31 chars)
- **`income_types`** — Income categories (`Salary`, `Bank Interest`, `Dividend`, custom types)
- **`expense_types`** — Expense categories (`Food & Dining`, `Groceries`, `Bills & Utilities`, custom types) with optional **monthly budgets**
- **`payment_modes`** — Payment methods (`UPI`, `NEFT / IMPS`, `Credit Card`, `Auto-Debit`, custom modes)
- **`transactions`** — Income & expense entries with foreign keys, `external_uid`, `reference_no`, `notes`, and `synced_at` (tracks pending changes!)
- **`sync_logs`** — Complete audit log of every `PUSH`, `PULL`, `IMPORT`, and `EXPORT`
- **`drive_sessions`** — Encrypted server-side Google OAuth 2.0 connection + refresh token (`AES-256-GCM`)

## Key Features
- **Add / Manage Unlimited Banks & Bank Accounts** (`/bank_accounts`) — every active account automatically gets its own styled Excel sheet tab in the synced `.xlsx` workbook.
- **Income Types, Expense Types, Monthly Budgets & Payment Modes** (`/categories`) — full CRUD with live monthly budget progress bars on the dashboard.
- **Explicit Sync to Google Drive (`.xlsx`)** (`/sync`) — work fast & offline in PostgreSQL; top bar shows a pending changes badge (`Sync (3)`). Click **Sync to Drive** whenever you want to push a fresh styled `.xlsx` (`Summary` + every active bank account + `Categories`) with real Excel `<f>` formulas and running balances. Click **Pull from Drive** to merge edits made externally in Excel/Sheets back into PostgreSQL.
- **Bank Statement & `.xlsx` Upload** (`/imports/new`) — upload `.xlsx` or `.csv` statements with auto-detection of headers, accounts, categories, payment modes, and **1-to-1 duplicate detection** before merging into PostgreSQL.
- **Zero Financial Data in Cookies / Browser Storage** — browser cookie holds only a random HttpOnly session UUID.
- **Desktop & Phone Responsive UI** — crisp SVG charts (Monthly Cashflow + Category Donut), desktop ledger table, mobile cards, sticky bottom `+ Income` / `− Expense` bar, light/dark toggle.

## Quick Start (Local)
```bash
# Ensure PostgreSQL 15 is running:
brew services start postgresql@15

# Setup & run:
bundle install
bin/rails db:prepare db:seed
bin/rails server
```
Open **http://localhost:3000**.

## Connecting Google Drive (Persistent Server-Side OAuth)
1. Copy `.env.example` to `.env` (gitignored).
2. In [Google Cloud Console](https://console.cloud.google.com/), enable **Google Drive API**.
3. Create an **OAuth 2.0 Client ID** → **Web application** with Authorized Redirect URI:
   - `http://localhost:3000/auth/google/callback`
4. Set `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET` in `.env` (or enter them on `/drive/settings`).
5. Sign in once — Rails refreshes tokens automatically via the encrypted refresh token in PostgreSQL.

## Running Tests
```bash
bin/rails test
```
