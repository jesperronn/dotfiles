#!/usr/bin/env bash
# shellcheck shell=bash
# bash_test — helper library for bin/*.test.sh: colored output, test_pass/test_fail and assert_* functions.

set -euo pipefail

# Tests never read the developer's git config: it may sign commits with a real key,
# run hooks or apply templates.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TEMPLATE_DIR=''

BASH_TEST_VERBOSE="${BASH_TEST_VERBOSE:-0}"
BASH_TEST_ASSERTIONS=0
BASH_TEST_CASES=0

if [[ -n "${NO_COLOR:-}" ]]; then
  BASH_TEST_C_RESET=""
  BASH_TEST_C_BOLD=""
  BASH_TEST_C_GREEN=""
  BASH_TEST_C_RED=""
  BASH_TEST_C_CYAN=""
else
  BASH_TEST_C_RESET=$'\033[0m'
  BASH_TEST_C_BOLD=$'\033[1m'
  BASH_TEST_C_GREEN=$'\033[32m'
  BASH_TEST_C_RED=$'\033[31m'
  BASH_TEST_C_CYAN=$'\033[36m'
fi

bash_test_color_print() {
  local color="$1"
  shift
  printf '%b%s%b\n' "$color" "$*" "$BASH_TEST_C_RESET"
}

bash_test_status_print() {
  local color="$1"
  local marker="$2"
  shift 2

  printf '%b%s%b' "$color" "$marker" "$BASH_TEST_C_RESET"
  if [[ $# -gt 0 ]]; then
    printf ' %s' "$*"
  fi
  printf '\n'
}

test_run() {
  if [[ "${BASH_TEST_VERBOSE}" == "1" ]]; then
    bash_test_color_print "${BASH_TEST_C_BOLD}${BASH_TEST_C_CYAN}" "[RUN] $*"
  fi
}

test_pass() {
  BASH_TEST_ASSERTIONS=$((BASH_TEST_ASSERTIONS + 1))
  bash_test_status_print "$BASH_TEST_C_GREEN" "[PASS]" "$*"
}

test_fail() {
  local label="$1"
  shift || true
  bash_test_status_print "$BASH_TEST_C_RED" "[FAIL]" "$label" >&2
  if [[ $# -gt 0 ]]; then
    printf '%s\n' "$@" >&2
  fi
  exit 1
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local label="$3"

  if [[ "$expected" != "$actual" ]]; then
    test_fail "$label" "Expected: [$expected]" "Actual:   [$actual]"
  fi

  test_pass "$label"
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"

  if [[ "$haystack" != *"$needle"* ]]; then
    test_fail "$label" "Expected substring: [$needle]" "Actual output:      [$haystack]"
  fi

  test_pass "$label"
}

assert_not_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"

  if [[ "$haystack" == *"$needle"* ]]; then
    test_fail "$label" "Unexpected substring: [$needle]" "Actual output:       [$haystack]"
  fi

  test_pass "$label"
}

assert_status() {
  local expected="$1"
  local actual="$2"
  local label="$3"

  if [[ "$expected" != "$actual" ]]; then
    test_fail "$label" "Expected status: [$expected]" "Actual status:   [$actual]"
  fi

  test_pass "$label"
}

assert_not_status() {
  local unexpected="$1"
  local actual="$2"
  local label="$3"

  if [[ "$unexpected" == "$actual" ]]; then
    test_fail "$label" "Unexpected status: [$actual]"
  fi

  test_pass "$label"
}

capture_command() {
  local output_var="$1"
  local status_var="$2"
  shift 2

  local output_file
  local captured_output=""
  local captured_status=0

  output_file="$(mktemp)"

  set +e
  "$@" >"$output_file" 2>&1
  captured_status=$?
  set -e

  captured_output="$(cat "$output_file")"
  rm -f "$output_file"

  printf -v "$output_var" '%s' "$captured_output"
  printf -v "$status_var" '%s' "$captured_status"
}

run_test_function() {
  local test_name="$1"
  local start_time="" end_time="" elapsed=""

  test_run "$test_name"
  if declare -F setup_each_test >/dev/null; then
    setup_each_test "$test_name"
  fi
  start_time="${EPOCHREALTIME/,/.}"
  "$test_name"
  end_time="${EPOCHREALTIME/,/.}"
  BASH_TEST_CASES=$((BASH_TEST_CASES + 1))

  if [[ "${BASH_TEST_VERBOSE}" == "1" ]]; then
    elapsed="$(awk -v s="$start_time" -v e="$end_time" 'BEGIN { printf "%.2f", e - s }')"
    bash_test_color_print "${BASH_TEST_C_CYAN}" "[TIME] $test_name: ${elapsed}s"
  fi
}

bash_test_names() {
  declare -F | awk '$3 ~ /^test_/ && $3 !~ /^test_(run|pass|fail)$/ {print $3}' | sort
}

# Like run_tests, but runs the test functions concurrently and prints their output
# in order. Tests must not share writable state: if the file defines setup_each_test,
# it is called with the test name before each test to create a private fixture.
# Named tests and --verbose run serially, so per-test timings stay meaningful.
run_tests_parallel() {
  local results="" name="" i=0 failed=0 assertions=0 count=0 start="${EPOCHREALTIME/,/.}"
  local -a names=() pids=()

  if [[ $# -gt 0 || "${BASH_TEST_VERBOSE}" == "1" ]]; then
    run_tests "$@"
    return
  fi

  mapfile -t names < <(bash_test_names)
  if [[ ${#names[@]} -eq 0 ]]; then
    printf 'No test functions found.\n' >&2
    return 1
  fi

  results="$(mktemp -d)"
  for name in "${names[@]}"; do
    (
      if declare -F setup_each_test >/dev/null; then
        setup_each_test "$name"
      fi
      "$name"
      printf '%s' "$BASH_TEST_ASSERTIONS" >"$results/$name.count"
    ) >"$results/$name.log" 2>&1 &
    pids+=("$!")
  done

  for i in "${!names[@]}"; do
    wait "${pids[i]}" || failed=1
    cat "$results/${names[i]}.log"
    if [[ -e "$results/${names[i]}.count" ]]; then
      count="$(<"$results/${names[i]}.count")"
      assertions=$((assertions + count))
    else
      failed=1
    fi
  done
  rm -rf "$results"
  [[ "$failed" == "0" ]] || return 1

  bash_test_color_print "${BASH_TEST_C_BOLD}${BASH_TEST_C_GREEN}" \
    "SUMMARY: ${#names[@]} test(s), ${assertions} assertion(s), $(
      awk -v s="$start" -v e="${EPOCHREALTIME/,/.}" 'BEGIN { printf "%.2f", e - s }'
    )s"
}

run_tests() {
  local -a requested_tests=()
  local -a test_names=()
  local test_name=""
  local arg=""
  local suite_start="" suite_end="" suite_elapsed=""

  for arg in "$@"; do
    case "$arg" in
      --verbose|-v)
        BASH_TEST_VERBOSE=1
        ;;
      *)
        requested_tests+=("$arg")
        ;;
    esac
  done

  if [[ ${#requested_tests[@]} -gt 0 ]]; then
    test_names=("${requested_tests[@]}")
  else
    mapfile -t test_names < <(bash_test_names)
  fi

  if [[ ${#test_names[@]} -eq 0 ]]; then
    printf 'No test functions found.\n' >&2
    return 1
  fi

  suite_start="${EPOCHREALTIME/,/.}"
  for test_name in "${test_names[@]}"; do
    if ! declare -F "$test_name" >/dev/null 2>&1; then
      test_fail "missing test function" "Unknown test: [$test_name]"
    fi
    run_test_function "$test_name"
  done
  suite_end="${EPOCHREALTIME/,/.}"

  suite_elapsed="$(awk -v s="$suite_start" -v e="$suite_end" 'BEGIN { printf "%.2f", e - s }')"
  bash_test_color_print "${BASH_TEST_C_BOLD}${BASH_TEST_C_GREEN}" \
    "SUMMARY: ${BASH_TEST_CASES} test(s), ${BASH_TEST_ASSERTIONS} assertion(s), ${suite_elapsed}s"
}
