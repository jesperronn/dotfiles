#!/usr/bin/env bash
set -euo pipefail

LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/bash_test.sh"
# shellcheck source=bin/lib/bash_test.sh
source "$LIB"

TEST_TMP_DIR="$(mktemp -d)"
cleanup_test_tmp() {
  rm -rf "$TEST_TMP_DIR"
}
trap 'cleanup_test_tmp' EXIT

# write_suite <file> <body of test_b>
write_suite() {
  cat >"$1" <<SUITE
source "$LIB"
setup_each_test() { fixture="fixture-\$1"; }
test_a() { sleep "\${SUITE_DELAY:-0}"; assert_eq fixture-test_a "\$fixture" "a has its own fixture"; }
test_b() { $2; }
run_tests_parallel "\$@"
SUITE
}

test_parallel_runs_all_tests_in_order() {
  local output="" status=0
  write_suite "$TEST_TMP_DIR/ok.sh" 'test_pass "b ran"'
  SUITE_DELAY=0.1 BASH_TEST_VERBOSE=0 capture_command output status bash "$TEST_TMP_DIR/ok.sh"
  assert_status "0" "$status" "passing suite exits 0"
  assert_contains "$output" "a has its own fixture"$'\n' "setup_each_test runs per test"
  assert_contains "${output#*own fixture}" "b ran" "output keeps test order"
  assert_contains "$output" "2 test(s), 2 assertion(s)" "summary counts every test"
}

test_parallel_reports_a_failing_test() {
  local output="" status=0
  write_suite "$TEST_TMP_DIR/fail.sh" 'test_fail "b broke"'
  BASH_TEST_VERBOSE=0 capture_command output status bash "$TEST_TMP_DIR/fail.sh"
  assert_status "1" "$status" "failing test fails the suite"
  assert_contains "$output" "b broke" "failure output is shown"
  assert_not_contains "$output" "SUMMARY" "no success summary after a failure"
}

test_parallel_runs_a_named_test_alone() {
  local output="" status=0
  write_suite "$TEST_TMP_DIR/one.sh" 'test_fail "b broke"'
  capture_command output status bash "$TEST_TMP_DIR/one.sh" test_a
  assert_status "0" "$status" "only the named test runs"
  assert_contains "$output" "1 test(s), 1 assertion(s)" "named test is counted"
}

test_git_ignores_developer_config() {
  local output="" status=0
  mkdir -p "$TEST_TMP_DIR/home"
  printf '[commit]\n\tgpgsign = true\n' >"$TEST_TMP_DIR/home/.gitconfig"
  capture_command output status env HOME="$TEST_TMP_DIR/home" git config --get commit.gpgsign
  assert_status "1" "$status" "git does not see the user's gitconfig"
}

run_tests "$@"
