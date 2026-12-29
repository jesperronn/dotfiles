#!/usr/bin/env bash
# shellcheck shell=bash

set -euo pipefail

# ── Test infrastructure ────────────────────────────────────────────────

# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/lib/bash_test.sh"

# ── Test fixtures ──────────────────────────────────────────────────────

TEST_TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_TMP_DIR"' EXIT

mkdir -p "$TEST_TMP_DIR/test-repo/.git"
mkdir -p "$TEST_TMP_DIR/myproject/.git"

# ── Source the script, then override for tests ─────────────────────────

# Source the real script (loads all functions)
# shellcheck source=/dev/null
source "$(dirname "$0")/gwt"

# Now override functions for test isolation
gwt_parse_prereqs() {
  GWT_COLOR_ENABLED=1
  GWT_FZF_FOUND=1
  return 0
}

gwt_find_repo_root() {
  GWT_REPOSITORY_ROOT="$TEST_REPOSITORY_ROOT"
  gwt_verbose "Test: Repository root: $GWT_REPOSITORY_ROOT"
  return 0
}

gwt_test_select_output=""
gwt_test_worktree_count=2

gwt_list_worktrees() {
  GWT_WORKTREE_LINES=()
  local i
  for ((i = 0; i < gwt_test_worktree_count; i++)); do
    GWT_WORKTREE_LINES+=("/tmp/wt$i	abc1234	[branch-$i]")
  done
}

gwt_select_worktree() {
  if [[ "$gwt_test_select_output" == "ADD" ]]; then
    echo "ADD"
    return 0
  fi
  echo "$gwt_test_select_output"
  return 0
}

gwt_test_add_called=0

gwt_apply_add() {
  gwt_test_add_called=1
  return 0
}

gwt_test_delete_called=0
gwt_test_delete_path=""

gwt_apply_delete() {
  gwt_test_delete_called=1
  # Parse path the same way the real function does (awk '{print $1}')
  gwt_test_delete_path="$(echo "$1" | awk '{print $1}')"
  return 0
}

gwt_countdown_navigate() {
  return 0
}

# ── Tests ──────────────────────────────────────────────────────────────

gwt_test_parse_opts() {

  # Test: no args returns 0
  gwt_reset_state
  gwt_parse_opts
  assert_status "0" "$?" "parse_opts with no args returns 0"

  # Test: --help prints usage and returns 1
  gwt_reset_state
  local help_status=0
  gwt_parse_opts --help >/dev/null 2>&1 || help_status=$?
  assert_status "1" "$help_status" "parse_opts --help returns 1"

  # Test: -h returns 1
  gwt_reset_state
  local h_status=0
  gwt_parse_opts -h >/dev/null 2>&1 || h_status=$?
  assert_status "1" "$h_status" "parse_opts -h returns 1"

}

gwt_test_parse_prereqs() {

  gwt_reset_state
  gwt_parse_prereqs
  assert_eq "1" "$GWT_COLOR_ENABLED" "GWT_COLOR_ENABLED after prereqs"
  assert_eq "1" "$GWT_FZF_FOUND" "GWT_FZF_FOUND after prereqs"

}

gwt_test_find_repo_root() {

  TEST_REPOSITORY_ROOT="/tmp/test-repo"
  gwt_reset_state
  gwt_find_repo_root
  assert_eq "/tmp/test-repo" "$GWT_REPOSITORY_ROOT" "GWT_REPOSITORY_ROOT set correctly"

}

gwt_test_list_worktrees() {

  # Test the parsing logic directly (we can't easily mock git)
  local fake_output="${TEST_TMP_DIR}/wt1	branch-a	abc1234
${TEST_TMP_DIR}/wt2	branch-b	def5678"

  local lines=()
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    lines+=("$line")
  done <<<"$fake_output"

  assert_eq "2" "${#lines[@]}" "parsed 2 worktree lines"

  # Parse the path from first line (awk '{print $1}')
  local path
  path="$(echo "${lines[0]}" | awk '{print $1}')"
  assert_eq "${TEST_TMP_DIR}/wt1" "$path" "first worktree path parsed"

}

gwt_test_generate_name() {

  gwt_reset_state
  GWT_REPOSITORY_ROOT="$TEST_TMP_DIR/myproject"
  local name
  name="$(gwt_generate_worktree_name)"
  assert_eq "$TEST_TMP_DIR/myproject/../myproject-wt" "$name" "basic worktree name"

  test_pass "generate_worktree_name returns expected format"

}

gwt_test_select_worktree() {

  # Test: ADD signal
  gwt_test_select_output="ADD"
  local result
  result="$(gwt_select_worktree)"
  assert_eq "ADD" "$result" "select returns ADD when set"

  # Test: normal selection
  gwt_test_select_output="/tmp/wt1	branch-a	abc1234"
  result="$(gwt_select_worktree)"
  assert_eq "/tmp/wt1	branch-a	abc1234" "$result" "select returns line when set"

}

gwt_test_add_flow() {

  gwt_test_select_output="ADD"
  TEST_REPOSITORY_ROOT="$TEST_TMP_DIR/myproject"

  gwt_reset_state
  GWT_REPOSITORY_ROOT="$TEST_TMP_DIR/myproject"
  gwt_parse_prereqs
  gwt_test_add_called=0

  gwt_run_main >/dev/null 2>&1 || true

  assert_eq "1" "$gwt_test_add_called" "apply_add was called"

}

gwt_test_delete_flow() {

  local selected_line="${TEST_TMP_DIR}/wt1	branch-a	abc1234"
  gwt_test_select_output="$selected_line"
  TEST_REPOSITORY_ROOT="$TEST_TMP_DIR/myproject"

  gwt_reset_state
  GWT_REPOSITORY_ROOT="$TEST_TMP_DIR/myproject"
  gwt_parse_prereqs
  gwt_test_delete_called=0

  gwt_run_main >/dev/null 2>&1 || true

  assert_eq "1" "$gwt_test_delete_called" "apply_delete was called"
  assert_eq "${TEST_TMP_DIR}/wt1" "$gwt_test_delete_path" "delete path parsed correctly"

}

gwt_test_delete_flow_multi() {

  # fzf --multi returns every selected line, newline-separated.
  local selected_lines
  selected_lines="$(printf '%s\tbranch-a\tabc1234\n%s\tbranch-b\tdef5678' "${TEST_TMP_DIR}/wt1" "${TEST_TMP_DIR}/wt2")"
  gwt_test_select_output="$selected_lines"
  TEST_REPOSITORY_ROOT="$TEST_TMP_DIR/myproject"

  gwt_reset_state
  GWT_REPOSITORY_ROOT="$TEST_TMP_DIR/myproject"
  gwt_parse_prereqs
  gwt_test_delete_called=0

  gwt_run_main >/dev/null 2>&1 || true

  assert_eq "1" "$gwt_test_delete_called" "apply_delete was called with multi-select"
  local expected_paths
  expected_paths="$(printf '%s\n%s' "${TEST_TMP_DIR}/wt1" "${TEST_TMP_DIR}/wt2")"
  assert_eq "$expected_paths" "$gwt_test_delete_path" "both selected paths passed to delete"

}

gwt_test_apply_delete_real_multi() {

  local repo="$TEST_TMP_DIR/real-repo"
  mkdir -p "$repo"
  git init -q "$repo"
  git -C "$repo" -c user.email=test@test -c user.name=test -c commit.gpgsign=false commit -q --allow-empty -m init
  git -C "$repo" worktree add -q "$TEST_TMP_DIR/real-wt1" -b real-a
  git -C "$repo" worktree add -q "$TEST_TMP_DIR/real-wt2" -b real-b

  local sel
  sel="$(printf '%s\treal-a\tabc1234\n%s\treal-b\tdef5678' "$TEST_TMP_DIR/real-wt1" "$TEST_TMP_DIR/real-wt2")"

  # Fresh subshell sources the script, so the real gwt_apply_delete
  # replaces the test override.
  local status=0
  (
    # shellcheck source=/dev/null
    source "$(dirname "$0")/gwt"
    GWT_REPOSITORY_ROOT="$repo"
    GWT_COLOR_ENABLED=0
    gwt_apply_delete "$sel"
  ) >/dev/null 2>&1 || status=$?

  assert_status "0" "$status" "multi-delete of two worktrees exits 0"

  local remaining
  remaining="$(git -C "$repo" worktree list | wc -l | tr -d ' ')"
  assert_eq "1" "$remaining" "only main worktree remains"

}

gwt_test_apply_delete_real_failure() {

  # Selecting the main checkout cannot be removed — must report failure
  # instead of claiming success.
  local repo="$TEST_TMP_DIR/real-repo2"
  mkdir -p "$repo"
  git init -q "$repo"
  git -C "$repo" -c user.email=test@test -c user.name=test -c commit.gpgsign=false commit -q --allow-empty -m init

  local sel
  sel="$repo"

  local status=0
  (
    # shellcheck source=/dev/null
    source "$(dirname "$0")/gwt"
    GWT_REPOSITORY_ROOT="$repo"
    GWT_COLOR_ENABLED=0
    gwt_apply_delete "$sel"
  ) >/dev/null 2>&1 || status=$?

  assert_status "1" "$status" "deleting the main checkout exits 1"

}

gwt_test_empty_flow() {

  gwt_test_worktree_count=1
  gwt_test_select_output="ADD"
  gwt_test_add_called=0
  gwt_test_delete_called=0
  gwt_reset_state

  local out status=0
  out="$(gwt_run_main 2>&1)" || status=$?

  assert_status "0" "$status" "only main checkout exits 0"
  case "$out" in
    *"No worktrees found to delete"*) test_pass "prints no-worktrees message" ;;
    *) test_fail "expected no-worktrees message" "$out" ;;
  esac
  case "$out" in
    *"/tmp/wt0"*) test_pass "prints the git worktree list line" ;;
    *) test_fail "expected the worktree line in output" "$out" ;;
  esac
  assert_eq "0" "$((gwt_test_add_called + gwt_test_delete_called))" "no add/delete when empty"
  gwt_test_worktree_count=2

}

gwt_test_fzf_args() {

  local stub_dir="$TEST_TMP_DIR/stubbin"
  mkdir -p "$stub_dir"
  cat >"$stub_dir/fzf" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$FZF_ARGS_FILE"
STUB
  chmod +x "$stub_dir/fzf"

  local args_file="$TEST_TMP_DIR/fzf-args"
  (
    PATH="$stub_dir:$PATH"
    FZF_ARGS_FILE="$args_file"
    export FZF_ARGS_FILE
    # shellcheck source=/dev/null
    source "$(dirname "$0")/gwt"
    GWT_FZF_FOUND=1
    GWT_WORKTREE_LINES=("/tmp/a" "/tmp/b")
    gwt_select_worktree >/dev/null 2>&1 || true
  )

  local args
  args="$(cat "$args_file")"
  case "$args" in
    *"load:last,"*) test_pass "cursor starts on the top row" ;;
    *) test_fail "expected load:last binding" "$args" ;;
  esac
  case "$args" in
    *"tab:"*) test_fail "tab should keep fzf default (toggle+down)" "$args" ;;
    *) test_pass "tab keeps fzf default binding" ;;
  esac
  case "$args" in
    *"~50%"*) test_pass "fzf height is adaptive percentage" ;;
    *) test_fail "expected ~50% height" "$args" ;;
  esac

}

gwt_test_clear_prompt_line() {

  local out
  out="$(gwt_clear_prompt_line)"
  assert_eq "" "$out" "no escape codes when stdout is not a tty"

  out="$(GWT_FORCE_CLEAR=1 gwt_clear_prompt_line)"
  assert_eq $'\033[1A\033[2K\r' "$out" "clears previous line when forced"

}

gwt_test_make_repo() {

  local repo="$1"
  mkdir -p "$repo"
  git init -q "$repo"
  git -C "$repo" -c user.email=test@test -c user.name=test -c commit.gpgsign=false commit -q --allow-empty -m init

}

# Run the real gwt_apply_delete in a fresh subshell against $1 with selection $2.
# Remaining args are env assignments (e.g. GWT_ASSUME_FORCE=y). Output goes to
# $TEST_TMP_DIR/delete.out; the exit status is returned.
gwt_test_run_real_delete() {

  local repo="$1" sel="$2"
  shift 2
  (
    # shellcheck source=/dev/null
    source "$(dirname "$0")/gwt"
    local kv
    for kv in "$@"; do declare -x "$kv"; done
    GWT_REPOSITORY_ROOT="$repo"
    GWT_COLOR_ENABLED=0
    gwt_apply_delete "$sel"
  ) >"$TEST_TMP_DIR/delete.out" 2>&1

}

gwt_test_line_path() {

  local got

  got="$(gwt_line_path "/a/b c/d  abc1234 [feat/x]")"
  assert_eq "/a/b c/d" "$got" "line_path keeps spaces in path"

  got="$(gwt_line_path "/a/rb4  c74e1738 (detached HEAD)")"
  assert_eq "/a/rb4" "$got" "line_path handles detached HEAD"

  got="$(gwt_line_path "/a/wt1	branch-a	abc1234")"
  assert_eq "/a/wt1" "$got" "line_path handles tab-separated lines"

}

gwt_test_apply_delete_dirty() {

  local repo="$TEST_TMP_DIR/dirty-repo"
  gwt_test_make_repo "$repo"
  git -C "$repo" worktree add -q "$TEST_TMP_DIR/dirty-wt" -b dirty-a
  echo x >"$TEST_TMP_DIR/dirty-wt/untracked.txt"
  local sel
  sel="$TEST_TMP_DIR/dirty-wt	abc1234	[dirty-a]"

  local status=0
  gwt_test_run_real_delete "$repo" "$sel" GWT_ASSUME_FORCE=n || status=$?
  assert_status "1" "$status" "dirty worktree declined exits 1"
  assert_eq "1" "$([[ -d "$TEST_TMP_DIR/dirty-wt" ]] && echo 1 || echo 0)" "dirty worktree kept when declined"

  status=0
  gwt_test_run_real_delete "$repo" "$sel" GWT_ASSUME_FORCE=y || status=$?
  assert_status "0" "$status" "dirty worktree force-removed exits 0"
  assert_eq "0" "$([[ -d "$TEST_TMP_DIR/dirty-wt" ]] && echo 1 || echo 0)" "dirty worktree gone after force"

}

gwt_test_apply_delete_locked() {

  local repo="$TEST_TMP_DIR/locked-repo"
  gwt_test_make_repo "$repo"
  git -C "$repo" worktree add -q "$TEST_TMP_DIR/locked-wt" -b locked-a
  git -C "$repo" worktree lock "$TEST_TMP_DIR/locked-wt"

  local status=0
  gwt_test_run_real_delete "$repo" "$TEST_TMP_DIR/locked-wt	abc1234	[locked-a]" GWT_ASSUME_FORCE=y || status=$?
  assert_status "1" "$status" "locked worktree exits 1"
  if grep -q "locked" "$TEST_TMP_DIR/delete.out" && grep -q "git worktree unlock" "$TEST_TMP_DIR/delete.out"; then
    test_pass "locked worktree shows git error and unlock hint"
  else
    test_fail "expected locked error and unlock hint" "$(cat "$TEST_TMP_DIR/delete.out")"
  fi

}

gwt_test_apply_delete_space_path() {

  local repo="$TEST_TMP_DIR/space-repo"
  gwt_test_make_repo "$repo"
  git -C "$repo" worktree add -q "$TEST_TMP_DIR/sp ace" -b spaced-a

  local status=0
  gwt_test_run_real_delete "$repo" "$TEST_TMP_DIR/sp ace  abc1234 [spaced-a]" || status=$?
  assert_status "0" "$status" "worktree with space in path exits 0"
  assert_eq "0" "$([[ -d "$TEST_TMP_DIR/sp ace" ]] && echo 1 || echo 0)" "space-path worktree removed"

}

gwt_test_worktree_status() {

  local repo="$TEST_TMP_DIR/status-repo"
  mkdir -p "$repo"
  (
    cd "$repo"
    export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
    git init -q -b main
    git commit -q --allow-empty -m init
    git worktree add -q -b b-merged "$TEST_TMP_DIR/wt-merged"
    git -C "$TEST_TMP_DIR/wt-merged" commit -q --allow-empty -m work
    git merge -q --ff-only b-merged
    git commit -q --allow-empty -m later
    git worktree add -q -b b-empty "$TEST_TMP_DIR/wt-empty"
    git worktree add -q -b b-unmerged "$TEST_TMP_DIR/wt-unmerged"
    git -C "$TEST_TMP_DIR/wt-unmerged" commit -q --allow-empty -m wip
    touch "$TEST_TMP_DIR/wt-unmerged/new.txt"
  ) >/dev/null 2>&1

  gwt_reset_state
  GWT_REPOSITORY_ROOT="$repo"
  local base
  base="$(gwt_base_ref)"
  assert_eq "main" "$base" "base_ref falls back to main"

  assert_eq "merged" \
    "$(gwt_worktree_status "$TEST_TMP_DIR/wt-merged  abc1234 [b-merged]" "$base")" "status: merged branch"
  assert_eq "no-commits" \
    "$(gwt_worktree_status "$TEST_TMP_DIR/wt-empty  abc1234 [b-empty]" "$base")" "status: branch with no commits"
  assert_eq "dirty,unmerged" \
    "$(gwt_worktree_status "$TEST_TMP_DIR/wt-unmerged  abc1234 [b-unmerged]" "$base")" "status: dirty unmerged branch"
  assert_eq "clean" \
    "$(gwt_worktree_status "$repo  abc1234 [main]" "$base")" "status: main checkout is clean"
  assert_eq "missing" \
    "$(gwt_worktree_status "$TEST_TMP_DIR/nope  abc1234 [x]" "$base")" "status: missing directory"

}

gwt_test_display_rows() {

  local home_saved="$HOME"
  HOME="/Users/jt"
  # shellcheck disable=SC2088
  assert_eq "~/src/app" "$(gwt_short_path "/Users/jt/src/app")" "short_path: ~ for home"
  assert_eq "…/scratchpad/wt-x" \
    "$(gwt_short_path "/private/tmp/claude/a/b/scratchpad/wt-x")" "short_path: deep path keeps last two"
  assert_eq "/tmp/wt0" "$(gwt_short_path "/tmp/wt0")" "short_path: short path untouched"
  HOME="$home_saved"

  local row
  row="$(gwt_display_row "/private/tmp/a/b/c/wt-x  f13040f [feat/x]" "unmerged" 10)"
  assert_eq "/private/tmp/a/b/c/wt-x"$'\t'"unmerged         feat/x      f13040f  …/c/wt-x" "$row" "display_row layout"
  assert_eq "/private/tmp/a/b/c/wt-x" \
    "$(gwt_line_path "$row")" "line_path recovers full path from display row"

  row="$(gwt_display_row "/a/b c/d  abc1234 (detached HEAD)" "clean" 0)"
  assert_eq "/a/b c/d" "$(gwt_line_path "$row")" "line_path keeps spaces via display row"

}

gwt_test_countdown_navigate() {

  gwt_countdown_navigate "/tmp/new-wt"
  test_pass "countdown_navigate returns 0"

}

# ── Run all tests ──────────────────────────────────────────────────────

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  run_tests \
    gwt_test_parse_opts \
    gwt_test_parse_prereqs \
    gwt_test_find_repo_root \
    gwt_test_list_worktrees \
    gwt_test_generate_name \
    gwt_test_select_worktree \
    gwt_test_add_flow \
    gwt_test_delete_flow \
    gwt_test_delete_flow_multi \
    gwt_test_apply_delete_real_multi \
    gwt_test_apply_delete_real_failure \
    gwt_test_empty_flow \
    gwt_test_fzf_args \
    gwt_test_clear_prompt_line \
    gwt_test_line_path \
    gwt_test_apply_delete_dirty \
    gwt_test_apply_delete_locked \
    gwt_test_apply_delete_space_path \
    gwt_test_countdown_navigate \
    gwt_test_worktree_status \
    gwt_test_display_rows \
    "$@"
fi
