# SpendVibe — Daily Expense Flow

A zero-dependency, modern daily expense tracker that exports and syncs a real styled **`.xlsx` workbook** directly to **Google Drive**.

## Features
- **Quick-Add Natural Input** (`⌘K` / `Ctrl+K`): Type phrases like `240 coffee upi`, `1250 uber airport card`, or `890 groceries yesterday` with live parsed preview chips.
- **Interactive Bento Dashboard**: Daily & monthly budget progress bars, rolling daily average, top category insight, clickable 14d/30d SVG spend trend chart, and interactive category donut chart.
- **Real Styled Multi-Sheet `.xlsx`** (generated locally with zero external dependencies):
  1. `Expenses` — styled header, frozen pane, auto-filter, currency formatting, and `=SUM()` total row
  2. `Category Summary` — live `=COUNTIF()`, `=SUMIF()`, and `% Share` formulas
  3. `Daily Summary` — daily transaction count & spend rollups
- **Google Drive Sync (OAuth 2.0)**: Auto-syncs `Daily_Expenses.xlsx` straight to your Google Drive using the minimal `drive.file` scope (plus manual **Push**, **Pull**, and **Open in Drive**).
- **Offline-Safe Local Backup**: Auto-saves to `data/state.json` and browser `localStorage`. Includes Dark/Light mode toggle, Undo delete toast, and one-click `.xlsx` export/import.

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
