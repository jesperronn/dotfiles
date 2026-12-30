#!/usr/bin/env bash
# maintainer-workflow-commands.test.sh — test the skill's generator and generated workflows.
set -euo pipefail
ROOT="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd -P)"
export BASH_TEST_LIB="$ROOT/bin/lib/bash_test.sh"
SCRIPTS="$ROOT/link-dir/.agents/skills/maintainer-workflow-commands/scripts"
TEST_TMP_DIR="$(mktemp -d)"
cleanup_test_tmp() { rm -rf "$TEST_TMP_DIR"; }
trap 'cleanup_test_tmp' EXIT

# The two suites share nothing, so run them side by side; bootstrap's output is shown first.
"$SCRIPTS/bootstrap.test.sh" >"$TEST_TMP_DIR/bootstrap.log" 2>&1 &
bootstrap_pid=$!
commands_status=0
"$SCRIPTS/commands.test.sh" "$@" >"$TEST_TMP_DIR/commands.log" 2>&1 || commands_status=$?
bootstrap_status=0
wait "$bootstrap_pid" || bootstrap_status=$?
cat "$TEST_TMP_DIR/bootstrap.log" "$TEST_TMP_DIR/commands.log"
((bootstrap_status == 0 && commands_status == 0))
