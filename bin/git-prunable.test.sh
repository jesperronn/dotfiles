#!/usr/bin/env bash
# shellcheck shell=bash
# Tests for git-prunable. Hermetic: builds throwaway repos, no network, no global git config.

set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "$DOTFILES_ROOT/bin/lib/bash_test.sh"

TEST_TMP_DIR="$(mktemp -d)"
cleanup_test_tmp() {
  rm -rf "$TEST_TMP_DIR"
}
trap 'cleanup_test_tmp' EXIT

SCRIPT="$(cd "$(dirname "$0")" && pwd)/git-prunable"
# One shared fixture: the script runs against it with every repo-changing git command
# mocked, so no test can alter it and nothing has to be rebuilt or copied.
REPO="$TEST_TMP_DIR/repo"
export GIT_CALLS="$TEST_TMP_DIR/git-calls" GIT_LOG_DIR="$TEST_TMP_DIR"

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

# no background `git maintenance` process after every commit/merge
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false

g() { git -C "$REPO" "$@"; }

commit_file() { # dir file
  echo "$2 $RANDOM" > "$1/$2"
  git -C "$1" add "$2"
  git -C "$1" commit -q -m "add $2"
}

# squash_merged NAME [worktree]: branch with 2 commits, squash-merged to main
squash_merged() {
  local name="$1" wt="${2:-}"
  if [[ -n "$wt" ]]
  then
    g worktree add -q -b "$name" "$wt"
    commit_file "$wt" "$name-1"
    commit_file "$wt" "$name-2"
  else
    g checkout -q -b "$name"
    commit_file "$REPO" "$name-1"
    commit_file "$REPO" "$name-2"
    g checkout -q main
  fi
  g merge -q --squash "$name" >/dev/null
  g commit -q -m "squash $name"
}

build_repo() {
  git init -q --template= -b main "$REPO"
  commit_file "$REPO" base

  # plain merge
  g checkout -q -b merged
  commit_file "$REPO" merged-1
  g checkout -q main
  g merge -q --no-ff merged -m "merge merged"

  # squash merge (SHA differs)
  squash_merged squashed

  # rebase merge via cherry-pick (SHAs differ, patch-ids equal)
  g checkout -q -b rebased
  commit_file "$REPO" rebased-1
  commit_file "$REPO" rebased-2
  g checkout -q main
  g cherry-pick main..rebased > /dev/null

  # never pushed, real unmerged work
  g checkout -q -b unmerged
  commit_file "$REPO" unmerged-1
  g checkout -q main

  # worktree leftovers, all already squash-merged
  squash_merged wt_clean "$TEST_TMP_DIR/wt_clean"
  squash_merged wt_dirty "$TEST_TMP_DIR/wt_dirty"
  echo scratch > "$TEST_TMP_DIR/wt_dirty/untracked.txt"
  squash_merged wt_locked "$TEST_TMP_DIR/wt_locked"
  g worktree lock "$TEST_TMP_DIR/wt_locked"
  squash_merged wt_stale "$TEST_TMP_DIR/wt_stale"
  rm -rf "$TEST_TMP_DIR/wt_stale"

  # detached worktree
  g worktree add -q --detach "$TEST_TMP_DIR/wt_detached"

  # unmerged work whose upstream is gone
  g checkout -q -b gonework
  commit_file "$REPO" gonework-1
  g checkout -q main
  g config remote.origin.url "$TEST_TMP_DIR/nonexistent"
  g config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
  g config branch.gonework.remote origin
  g config branch.gonework.merge refs/heads/gonework

  # origin/HEAD points at origin/master, which does not exist
  g symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master

  # freshly created branch pointing at main (created last so main has not moved past it)
  g branch newbranch

  g gc -q # pack loose objects: fewer files
}

# tests run in parallel on the shared fixture; only what they write is private
setup_each_test() {
  local dir="$TEST_TMP_DIR/$1"
  mkdir "$dir"
  GIT_CALLS="$dir/git-calls" GIT_LOG_DIR="$dir" FZF_STUB="$dir/fzf-stub"
}

# exported into the script under test; everything not listed reaches real git
mock_git() {
  case "$*" in
    "fetch "* | "worktree prune" | "worktree remove "* | "branch -D "*) echo "$*" >> "$GIT_CALLS" ;;
    *--git-common-dir) echo "$GIT_LOG_DIR" ;; # keeps prunable.log out of the fixture
    *) command git "$@" ;;
  esac
}

# run_script ARGS... : run git-prunable with the mock, recording calls from scratch
run_script() {
  : > "$GIT_CALLS"
  (
    cd "$REPO" || exit
    eval "git() $(declare -f mock_git | tail -n +2)"
    export -f git
    "$SCRIPT" "$@" 2>&1
  )
}

run() { run_script --base main "$@"; }

calls() { cat "$GIT_CALLS"; }

repo_state() { g for-each-ref; g worktree list --porcelain; }

test_dry_run() {
  local out
  out=$(run)
  assert_contains "$out" "WOULD merged  [merged]" "dry run: plain merge detected"
  assert_contains "$out" "WOULD squashed  [content-in-base]" "dry run: squash merge detected"
  assert_contains "$out" "WOULD rebased" "dry run: rebase/cherry-pick detected"
  assert_not_contains "$out" "unmerged" "dry run: unmerged branch not listed"
  assert_contains "$out" "SKIP  newbranch" "dry run: new branch at base skipped"
  assert_contains "$out" "WOULD wt_clean" "dry run: clean worktree branch listed"
  assert_contains "$out" "SKIP  wt_dirty  dirty worktree" "dry run: dirty worktree skipped"
  assert_contains "$out" "SKIP  wt_locked  locked worktree" "dry run: locked worktree skipped"
  assert_contains "$out" "WOULD wt_stale" "dry run: stale worktree metadata pruned, branch listed"
  assert_contains "$out" "NOTE  detached worktree" "dry run: detached worktree reported"
  assert_not_contains "$out" "WOULD main" "dry run: base branch itself not mentioned"
  assert_not_contains "$(calls)" "branch -D" "dry run: no branch deletion"
  assert_not_contains "$(calls)" "worktree remove" "dry run: no worktree removal"
  assert_contains "$(calls)" "worktree prune" "dry run: stale metadata prune requested"
}

make_fzf_stub() {
  FZF_STUB="${FZF_STUB:-$TEST_TMP_DIR/fzf-stub}"
  cat > "$FZF_STUB" <<'EOS'
#!/usr/bin/env bash
# fake fzf: print stdin lines whose first field matches $FZF_STUB_PICK
[[ -n "${FZF_STUB_PICK:-}" ]] || exit 1
grep -E "^($FZF_STUB_PICK)"$'\t' || true
EOS
  chmod +x "$FZF_STUB"
}

test_interactive() {
  local out status=0
  GIT_PRUNABLE_FZF=nonexistent-fzf run -i > /dev/null || status=$?
  assert_not_status 0 "$status" "interactive without fzf fails"
  assert_eq "" "$(calls)" "interactive without fzf: nothing changed"

  make_fzf_stub
  out=$(GIT_PRUNABLE_FZF="$FZF_STUB" FZF_STUB_PICK='' run -i)
  assert_contains "$out" "nothing selected" "interactive: empty selection reported"
  assert_not_contains "$(calls)" "branch -D" "interactive: empty selection deletes nothing"

  out=$(GIT_PRUNABLE_FZF="$FZF_STUB" FZF_STUB_PICK='squashed|wt_clean' run -i)
  assert_contains "$out" "DEL   squashed" "interactive: selected branch reported"
  assert_contains "$(calls)" "branch -D squashed" "interactive: squashed deleted"
  assert_contains "$(calls)" "branch -D wt_clean" "interactive: multi-select deletes second branch"
  assert_not_contains "$(calls)" "branch -D merged" "interactive: unselected branch kept"
}

test_apply() {
  local out made br
  out=$(run --yes)
  made=$(calls)
  assert_contains "$out" "DEL   merged" "apply: deletion reported"
  for br in merged squashed rebased wt_clean wt_stale
  do
    assert_contains "$made" "branch -D $br" "apply: $br deleted"
  done
  for br in unmerged gonework newbranch wt_dirty wt_locked
  do
    assert_not_contains "$made" "branch -D $br" "apply: $br kept"
  done
  assert_contains "$made" "worktree remove $(cd "$TEST_TMP_DIR" && pwd -P)/wt_clean" "apply: clean worktree removed"
  assert_not_contains "$made" "wt_dirty" "apply: dirty worktree untouched"
  assert_contains "$(cat "$GIT_LOG_DIR/prunable.log")" " squashed " "apply: recovery log records branch"
}

test_gone_unmerged() {
  assert_contains "$(run)" "KEEP  gonework" "gone but unmerged: flagged KEEP"
}

test_dangling_origin_head() {
  assert_contains "$(run_script)" "base: main" "dangling origin/HEAD falls back to main"
}

test_bad_base() {
  local status=0
  run_script --base nope > /dev/null || status=$?
  assert_not_status 0 "$status" "unknown base exits non-zero"
}

test_fetch_is_opt_in() {
  run > /dev/null
  assert_not_contains "$(calls)" "fetch" "default run does not fetch"
  run --fetch > /dev/null
  assert_contains "$(calls)" "fetch -q --prune" "--fetch fetches and prunes"
}

build_repo
FIXTURE_STATE=$(repo_state)
run_tests_parallel "$@"
# after every test has finished, so not a test_ function
assert_eq "$FIXTURE_STATE" "$(repo_state)" "fixture unchanged after all runs"
