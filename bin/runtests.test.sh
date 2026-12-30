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

# The first file finishes only after the second has started, so this passes only
# when files run side by side; output must still follow argument order.
# shellcheck disable=SC2016 # expands in the generated script
printf '#!/bin/sh\nfor _ in $(seq 500); do [ -e "%s/started" ] && echo first-done && exit 0; sleep 0.01; done\nexit 1\n' \
  "$TEST_TMP" >"$TEST_TMP/first.test.sh"
printf '#!/bin/sh\ntouch "%s/started"\necho second-done\n' "$TEST_TMP" >"$TEST_TMP/second.test.sh"
chmod +x "$TEST_TMP/first.test.sh" "$TEST_TMP/second.test.sh"

status=0
output="$("$ROOT_DIR/bin/runtests" --no-color --jobs 2 "$TEST_TMP/first.test.sh" "$TEST_TMP/second.test.sh" 2>&1)" || status=$?
assert_eq "0" "$status" "files run concurrently"
assert_contains "${output%%second-done*}" "first-done" "output keeps file order"

status=0
output="$("$ROOT_DIR/bin/runtests" --jobs none "$TEST_TMP/clean.test.sh" 2>&1)" || status=$?
assert_eq "2" "$status" "rejects a non-numeric job count"
assert_contains "$output" "--jobs needs a positive number" "explains the bad job count"

# Background jobs would otherwise start with SIGINT ignored.
# shellcheck disable=SC2016 # expands in the generated script
printf '#!/bin/sh\nkill -INT $$\necho survived\n' >"$TEST_TMP/interrupt.test.sh"
chmod +x "$TEST_TMP/interrupt.test.sh"
status=0
output="$("$ROOT_DIR/bin/runtests" --jobs 2 "$TEST_TMP/interrupt.test.sh" "$TEST_TMP/clean.test.sh" 2>&1)" || status=$?
assert_not_contains "$output" "survived" "parallel test files can be interrupted"
