# SpendVibe

A clean, zero-browser-storage personal **income & expense tracker** for **desktop and phone** that uses a styled 4-sheet **`.xlsx` workbook on Google Drive** as the single source of truth.

## Why SpendVibe?
- **`.xlsx` is the Source of Truth**: Directly reads and writes a real styled Excel workbook (`SpendVibe.xlsx`) in Google Drive using [ExcelJS](https://github.com/exceljs/exceljs).
- **Security & Privacy Model**:
  - **Zero Financial Data in Browser**: `0 cookies`, and no transactions, opening balances, or categories are ever stored in `localStorage`, `sessionStorage`, or `IndexedDB` — every load pulls fresh from Google Drive.
  - **Public-Repo Safe**: Keep `config.js` blank on public repos. Your Google OAuth Client ID and Drive file ID are saved only in your browser's `localStorage` (not in GitHub).
  - **Tab-Only OAuth Token**: Your short-lived (~1 hr) Google access token lives strictly in `sessionStorage` — refreshing the page auto-pulls your `.xlsx` without reconnecting, and closing the tab wipes the token automatically.
  - Use **Disconnect** to revoke the token immediately, or **Forget Saved Config** on shared devices.
- **3 Bank Accounts on Separate Sheets**:
  1. `Summary` — Bank-wise balances (`Opening`, `Income`, `Expense`, `Net Flow`, `Closing`) using live Excel formulas, plus monthly cashflow and category breakdowns.
  2. `SBI` — State Bank of India ledger with editable opening balance (`A4`), separate Income/Expense columns, running balance formula on every row, frozen header, and auto-filter.
  3. `HDFC` — Same layout for HDFC Bank.
  4. `Janata Sahakari` — Same layout for Janata Sahakari Bank.
- **Income & Expense Tracking**: Track salaries, interest, dividends, freelance income, refunds, and all expense categories in INR (`₹`).
- **Bank Statement & `.xlsx` Upload**: Forgot to log expenses or income? Tap **Import Statement** to upload an `.xlsx` or `.csv` statement (SBI, HDFC, Janata Sahakari, or a previous SpendVibe workbook). Auto-detects headers, guesses category & payment mode from Indian narration strings, flags **duplicates 1-to-1**, lets you preview/edit on desktop or phone, and merges selected entries straight back into your Google Drive `.xlsx`.
- **Desktop & Phone Friendly**: Installable PWA layout with a responsive desktop ledger table, mobile transaction cards, sticky bottom `+ Income` / `− Expense` bar, crisp SVG charts, and light/dark theme toggle.
- **Safe Conflict Detection**: Checks Google Drive `md5Checksum` / `modifiedTime` before overwriting so edits made on Excel/Sheets elsewhere are never silently clobbered.

## Project Structure
```
├── index.html          # App shell, views & responsive modals
├── styles.css          # Light/dark design system (mobile-first)
├── config.js           # Optional public OAuth Client ID & Drive file defaults
├── manifest.json       # PWA manifest for Add to Home Screen
├── icon.svg            # App icon
└── js/
    ├── constants.js    # Banks, categories, INR & flexible date/number helpers
    ├── xlsx-engine.js        # Styled 4-sheet ExcelJS builder & flexible parser
    ├── statement-importer.js # .xlsx/.csv statement parser, auto-categorizer & duplicate detector
    ├── drive-client.js       # Pure in-memory Google Drive v3 OAuth 2.0 client
    ├── charts.js       # Zero-dependency responsive SVG charts
    └── app.js          # In-memory state, rendering & event wiring
```

## Quick Start (Local)
No build tools or package installation required:
```bash
python3 -m http.server 8080
```
Open **http://localhost:8080**.

## Hosting on GitHub Pages (Desktop + Phone)
1. Push this repo to GitHub (`main` branch).
2. Enable **Settings → Pages → Deploy from branch (`main`, `/root`)**.
3. Open `https://<username>.github.io/spendvibe/` on desktop or phone.
4. On iPhone (Safari → Share → **Add to Home Screen**) or Android (Chrome → **Install app**).

## Connecting Google Drive (3-Minute Setup)
1. In [Google Cloud Console](https://console.cloud.google.com/), create/select a project and enable **Google Drive API**.
2. Configure the **OAuth consent screen** (External) and add your Gmail as a **Test User**.
3. Create an **OAuth 2.0 Client ID** → **Web application**.
4. Add your app origin under **Authorized JavaScript origins**:
   - Local: `http://localhost:8080`
   - GitHub Pages: `https://<username>.github.io`
5. Paste the public Client ID into SpendVibe's **Connect Google Drive** modal — or save it in [`config.js`](./config.js) so you only need one tap when opening the app on desktop or phone.

> **Tip**: Leave the Drive File Link blank to auto-create `SpendVibe/SpendVibe.xlsx` using minimal `drive.file` scope. To open an existing `.xlsx` created outside SpendVibe, paste its Drive URL and enable the broader `drive` access checkbox.

## Local `.xlsx` Mode
You can also click **Open .xlsx** or **Start Blank** without configuring Google OAuth. Data stays strictly in memory until you click **Download .xlsx**.
