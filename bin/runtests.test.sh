#!/usr/bin/env bash
# runtests.test.sh — the runner blocks real 1Password calls.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT_DIR/bin/lib/bash_test.sh"
TEST_TMP="$(mktemp -d)"
cleanup_test_tmp() { rm -rf "$TEST_TMP"; }
trap 'cleanup_test_tmp' EXIT

# A test that swallows the op failure must still be reported.
printf '#!/bin/sh\nop item get X || true\n' >"$TEST_TMP/leaky.test.sh"
printf '#!/bin/sh\ntrue\n' >"$TEST_TMP/clean.test.sh"
chmod +x "$TEST_TMP"/*.test.sh

status=0
output="$("$ROOT_DIR/bin/runtests" --no-color "$TEST_TMP/leaky.test.sh" "$TEST_TMP/clean.test.sh" 2>&1)" || status=$?
assert_eq "2" "$status" "run fails when a test calls op"
assert_contains "$output" "op item get X" "names the blocked call"
assert_contains "$output" "1 test file(s) failed" "later clean test is not blamed"
