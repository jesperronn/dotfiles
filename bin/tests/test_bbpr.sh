#!/usr/bin/env bash
# Bash integration tests for the bbpr CLI.
#
# Offline smoke tests only: help output, subcommand dispatch, flag parsing, and
# PR-spec argument parsing. Does NOT hit the network or require a 1Password
# token. PR-spec parsing is exercised by pointing bbpr at a dead local URL
# (127.0.0.1:1) so a parse failure ("Invalid PR specification") is clearly
# distinguishable from an expected network failure.
#
# Run with: bash bin/tests/test_bbpr.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../" && pwd)"
BBPR="${SCRIPT_DIR}/bin/bbpr"
DEAD_URL="http://127.0.0.1:1/" # nothing listens here -> instant connection refused
export BITBUCKET_TOKEN=test-token  # keeps bbpr from asking 1Password

# shellcheck disable=SC1091
source "${SCRIPT_DIR}/bin/lib/bash_test.sh"

test_help() {
  local out status sub
  capture_command out status "$BBPR" --help
  assert_status 0 "$status" "bbpr --help exits 0"
  for sub in ping mine review open show comments; do
    assert_contains "$out" "$sub" "help lists $sub subcommand"
  done
}

test_unknown_subcommand() {
  local out status
  capture_command out status "$BBPR" bogus_subcommand
  assert_status 1 "$status" "unknown subcommand returns exit code 1"
  assert_contains "$out" "Unknown subcommand" "unknown subcommand error message"
}

test_show_without_argument() {
  local out status
  capture_command out status "$BBPR" show
  assert_status 1 "$status" "show with no argument returns exit code 1"
  assert_contains "$out" "Usage:" "show with no argument shows usage"
}

# With no subcommand, a consumed flag falls through to help and exits 0; an
# unparsed one would be reported as an unknown subcommand (exit 1).
test_flags_are_parsed() {
  local out status
  capture_command out status "$BBPR" --json
  assert_status 0 "$status" "bbpr --json is accepted (no subcommand -> help)"
  capture_command out status "$BBPR" --me someone.slug
  assert_status 0 "$status" "bbpr --me is accepted (no subcommand -> help)"
}

# bbpr parses the PR spec before any network call, so against a dead URL a
# parsed spec gets as far as a network failure.
test_pr_spec_forms() {
  local out status spec
  for spec in "SKOLELOGIN/changelog#52" "SKOLELOGIN/changelog/52" \
    "https://stash.stil.dk/projects/SKOLELOGIN/repos/changelog/pull-requests/52"; do
    capture_command out status "$BBPR" --base-url "$DEAD_URL" show "$spec"
    assert_not_contains "$out" "Invalid PR specification" "$spec parsed"
  done
  capture_command out status "$BBPR" --base-url "$DEAD_URL" show "not-a-valid-spec"
  assert_contains "$out" "Invalid PR specification" "malformed spec rejected at parse time"
}

run_tests "$@"
