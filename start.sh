#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
PORT="${1:-8080}"
echo "Starting SpendVibe Daily Expense Tracker on http://localhost:${PORT} ..."
exec python3 server.py "$PORT"
