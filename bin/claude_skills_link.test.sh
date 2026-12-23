#!/usr/bin/env bash
# Tests init/60_claude_agents.sh against a throwaway HOME.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_TMP="$(mktemp -d)"

cleanup_test_tmp() { rm -rf "$TEST_TMP"; }
trap 'cleanup_test_tmp' EXIT

test_pass() { printf '[PASS] %s\n' "$1"; }
test_fail() { printf '[FAIL] %s\n' "$1" >&2; exit 1; }
assert_true() {
  local message="$1"
  shift
  "$@" || test_fail "$message"
  test_pass "$message"
}

new_home() {
  TEST_HOME="$TEST_TMP/$1"
  mkdir -p "$TEST_HOME/.agents/skills" "$TEST_HOME/.claude"
}

run_init() {
  HOME="$TEST_HOME" bash -c '
    e_success() { printf "ok %s\n" "$*"; }
    e_error() { printf "error %s\n" "$*"; }
    source "$1"
  ' _ "$ROOT_DIR/init/60_claude_agents.sh"
}

linked() { [[ "$(readlink "$TEST_HOME/.claude/skills")" == "$TEST_HOME/.agents/skills" ]]; }

new_home fresh
run_init >/dev/null
assert_true "links when nothing exists" linked
run_init >/dev/null
assert_true "second run keeps the link" linked
assert_true "second run adds no nested link" test ! -e "$TEST_HOME/.agents/skills/skills"

new_home synced
mkdir -p "$TEST_HOME/.claude/skills/synced"
touch "$TEST_HOME/.claude/skills/synced/marker"
run_init >/dev/null
assert_true "replaces a directory holding only synced/" linked
assert_true "keeps the synced/ content" test -f "$TEST_HOME/.agents/skills/synced/marker"

new_home occupied
mkdir -p "$TEST_HOME/.claude/skills/synced" "$TEST_HOME/.claude/skills/mine"
output="$(run_init)"
assert_true "reports a directory with other content" test "${output%% *}" = error
assert_true "leaves that directory alone" test -d "$TEST_HOME/.claude/skills/mine"
assert_true "does not move synced/ out of it" test -d "$TEST_HOME/.claude/skills/synced"

new_home collision
mkdir -p "$TEST_HOME/.claude/skills/synced" "$TEST_HOME/.agents/skills/synced"
output="$(run_init)"
assert_true "does not overwrite an existing shared synced/" test "${output%% *}" = error

instructions_linked() { [[ "$(readlink "$TEST_HOME/.claude/CLAUDE.md")" == "$TEST_HOME/.agents/AGENTS.md" ]]; }

new_home instructions
touch "$TEST_HOME/.claude/CLAUDE.md"
run_init >/dev/null
assert_true "replaces an empty CLAUDE.md with the link" instructions_linked
run_init >/dev/null
assert_true "second run keeps the CLAUDE.md link" instructions_linked

new_home own_instructions
printf 'local rule\n' >"$TEST_HOME/.claude/CLAUDE.md"
output="$(run_init)"
assert_true "reports a CLAUDE.md with content" grep -q '^error .*CLAUDE.md' <<<"$output"
assert_true "keeps its content" grep -qx 'local rule' "$TEST_HOME/.claude/CLAUDE.md"
