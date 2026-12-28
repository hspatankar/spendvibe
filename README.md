# SpendVibe — Income & Expense Flow

A zero-dependency, modern daily tracker for **income & expenses** across **SBI**, **HDFC**, and **Janata Sahakari**, syncing a real styled **4-sheet `.xlsx` workbook** directly to **Google Drive**.

## Features
- **3 Bank Account Tabs**: `All Banks` | `SBI` | `HDFC` | `Janata Sahakari`, each with live net cashflow, income/expense totals, and its own `.xlsx` sheet tab.
- **Income & Expense Tracking**: Track **Salary**, **Bank Interest**, **Share Dividend**, **Freelance / Bonus**, and **Refund / Cashback** alongside all expense categories.
- **Smart Quick-Add Bar** (`⌘K` / `Ctrl+K`): Type phrases like `65000 salary sbi`, `420 interest hdfc`, `1850 dividend`, or `240 coffee janata upi` — auto-detects type, bank, category, and date.
- **Interactive Dashboard**: Total Income, Expenses vs Budget, Net Cashflow + savings %, grouped **Income vs Expense trend** chart, and **Expense / Income** category donut chart.
- **Real Styled 4-Sheet `.xlsx`** (local Python engine + SheetJS client-side fallback for GitHub Pages / mobile):
  1. `Summary` — bank-wise Income, Expense, Net Balance with live formulas + category breakdown
  2. `SBI` — separate Income & Expense columns, frozen header, auto-filter, `=SUM()` totals
  3. `HDFC` — same layout for HDFC
  4. `Janata Sahakari` — same layout for Janata Sahakari
- **Google Drive Sync (OAuth 2.0)**: Auto-syncs directly to Google Drive using the minimal `drive.file` scope (plus **Push**, **Pull**, and **Open in Drive**).
- **Mobile PWA Ready**: Add to Home Screen on iPhone or Android from GitHub Pages.

## Quick Start
```bash
cd ~/Projects/expense_tracker
./start.sh
```
Then open **http://localhost:8080** in your browser.

## Connect Google Drive (Optional, ~3 minutes)
1. Click **Drive: Setup** in the top bar.
2. Follow the in-app **3-minute setup guide** to enable the Google Drive API and create a Web Application OAuth 2.0 Client ID with authorized origin `http://localhost:8080`.
3. Paste your Client ID and click **Connect Google Drive**. SpendVibe creates `SpendVibe Expenses/Daily_Expenses.xlsx` and updates it automatically whenever you add, edit, or delete an expense.

No OAuth setup needed if you prefer **Download `.xlsx` / Import `.xlsx`** with Google Drive for Desktop.
