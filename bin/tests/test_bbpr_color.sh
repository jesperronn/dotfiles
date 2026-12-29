#!/usr/bin/env bash
# Offline color tests for `bbpr open` dense output.
#
# Sources bin/bbpr (safe: the file's EOF sourcing guard prevents main() from
# running when sourced), stubs bbpr_fetch to return a fake PRs JSON array with
# mixed states, then asserts that the dense open output colors the PR number by
# state (OPEN=green, MERGED=dim, CLOSED=red) only when BBPR_COLOR_ENABLED=1,
# and stays plain otherwise. No network, no 1Password token required.
#
# Run with: bash bin/tests/test_bbpr_color.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../" && pwd)"
BBPR="${SCRIPT_DIR}/bin/bbpr"

# shellcheck disable=SC1090
source "$BBPR"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/bin/lib/bash_test.sh"

# ANSI escape substrings we assert on.
ESC_GREEN=$'\033[32m' # OPEN
ESC_RED=$'\033[31m'   # CLOSED
ESC_DIM=$'\033[2m'    # MERGED / otherwise
# (header always emits bold ESC[1m + reset ESC[0m regardless of color mode;
#  that pre-existing behavior is intentionally left untouched.)

# Fake paginated response shape expected by bbpr_paginate (isLastPage + values),
# with one PR of each state to exercise the color mapping.
FAKE_PRS='{"isLastPage":true,"values":[
  {"id":1,"state":"OPEN","title":"Fix login bug","fromRef":{"repository":{"slug":"web","name":"Web Service"}},"author":{"user":{"slug":"alice"}},"createdDate":"2026-08-29T10:00:00+0000"},
  {"id":2,"state":"MERGED","title":"Add feature X","fromRef":{"repository":{"slug":"api","name":"API Service"}},"author":{"user":{"slug":"bob"}},"createdDate":"2026-08-28T10:00:00+0000"},
  {"id":3,"state":"CLOSED","title":"Drop legacy flag","fromRef":{"repository":{"slug":"old","name":"Old Service"}},"author":{"user":{"slug":"carol"}},"createdDate":"2026-08-27T10:00:00+0000"}
]}'

# Stub the network layer: return the fake paginated response verbatim.
# shellcheck disable=SC2329 # overrides the sourced bbpr_fetch, called indirectly
bbpr_fetch() { printf '%s' "$FAKE_PRS"; }

# Run bbpr open in dense mode with all long/short/json variants disabled.
run_open() {
  # shellcheck disable=SC2034 # read by sourced bbpr_cmd_open
  BBPR_LONG=0
  # shellcheck disable=SC2034 # read by sourced bbpr_cmd_open
  BBPR_JSON=0
  # shellcheck disable=SC2034 # read by sourced bbpr_cmd_open
  BBPR_SHORT=0
  bbpr_cmd_open
}

test_color_enabled() {
  local out
  # shellcheck disable=SC2034 # read by sourced bbpr
  BBPR_COLOR_ENABLED=1
  out="$(run_open)"
  assert_contains "$out" "$ESC_GREEN" "OPEN PR number is green"
  assert_contains "$out" "$ESC_RED" "CLOSED PR number is red"
  assert_contains "$out" "$ESC_DIM" "MERGED PR number is dim"
}

test_color_disabled() {
  local out esc
  # shellcheck disable=SC2034 # read by sourced bbpr
  BBPR_COLOR_ENABLED=0
  out="$(run_open)"
  for esc in "$ESC_GREEN" "$ESC_RED" "$ESC_DIM"; do
    assert_not_contains "$out" "$esc" "no state color ${esc@Q} when color disabled"
  done
}

run_tests "$@"
