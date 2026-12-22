#!/bin/bash
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
BASE="$(cd "$(dirname "$0")" && pwd)"
HELPER="$BASE/usage_refresh.py"
if [ ! -f "$HELPER" ]; then HELPER="$BASE/scripts/usage_refresh.py"; fi
exec python3 "$HELPER" "$@"
