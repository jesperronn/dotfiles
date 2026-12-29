#!/usr/bin/env bash
# bootstrap.test.sh — verify generated workflows in isolated projects.
set -euo pipefail
cd "${BASH_SOURCE[0]%/*}"
log="$(python3 bootstrap_test.py 2>&1)" || { printf '%s\n' "$log" >&2; exit 1; }
printf '[PASS] bootstrap_test.py\n'
