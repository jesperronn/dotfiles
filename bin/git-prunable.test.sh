#!/usr/bin/env bash
# shellcheck shell=bash
# Tests for git-prunable. Hermetic: builds throwaway repos, no network, no global git config.

set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "$DOTFILES_ROOT/bin/lib/bash_test.sh"

assert_branch_exists() {
  local status=0
  git -C "$REPO" rev-parse --verify --quiet "refs/heads/$1" >/dev/null || status=$?
  assert_status 0 "$status" "$2"
}

assert_branch_missing() {
  local status=0
  git -C "$REPO" rev-parse --verify --quiet "refs/heads/$1" >/dev/null || status=$?
  assert_not_status 0 "$status" "$2"
}

TEST_TMP_DIR="$(mktemp -d)"
cleanup_test_tmp() {
  rm -rf "$TEST_TMP_DIR"
}
trap 'cleanup_test_tmp' EXIT

SCRIPT="$(cd "$(dirname "$0")" && pwd)/git-prunable"
REPO="$TEST_TMP_DIR/repo"

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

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
  git init -q -b main "$REPO"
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

  # freshly created branch pointing at main (created last so main has not moved past it)
  g branch newbranch
}

run() { (cd "$REPO" && "$SCRIPT" --base main "$@" 2>&1); }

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
  assert_branch_exists squashed "dry run: nothing deleted"
}

make_fzf_stub() {
  FZF_STUB="$TEST_TMP_DIR/fzf-stub"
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
  (cd "$REPO" && GIT_PRUNABLE_FZF=nonexistent-fzf "$SCRIPT" --base main -i > /dev/null 2>&1) || status=$?
  assert_not_status 0 "$status" "interactive without fzf fails"
  assert_branch_exists squashed "interactive without fzf: nothing deleted"

  make_fzf_stub
  out=$(cd "$REPO" && GIT_PRUNABLE_FZF="$FZF_STUB" FZF_STUB_PICK='' "$SCRIPT" --base main -i 2>&1)
  assert_contains "$out" "nothing selected" "interactive: empty selection reported"
  assert_branch_exists squashed "interactive: empty selection deletes nothing"

  out=$(cd "$REPO" && GIT_PRUNABLE_FZF="$FZF_STUB" FZF_STUB_PICK='squashed|wt_clean' "$SCRIPT" --base main -i 2>&1)
  assert_contains "$out" "DEL   squashed" "interactive: selected branch deleted"
  assert_branch_missing squashed "interactive: squashed gone"
  assert_branch_missing wt_clean "interactive: multi-select deletes second branch and its worktree"
  assert_branch_exists merged "interactive: unselected branch kept"
}

test_apply() {
  local out
  out=$(run --yes)
  assert_contains "$out" "DEL   merged" "apply: deletion reported"
  assert_branch_missing merged "apply: merged branch deleted"
  assert_branch_missing squashed "apply: squash-merged branch deleted"
  assert_branch_missing rebased "apply: squash-merged branch deleted"
  assert_branch_missing wt_clean "apply: clean worktree branch deleted"
  assert_branch_missing wt_stale "apply: stale worktree branch deleted"
  assert_branch_exists unmerged "apply: unmerged branch kept"
  assert_branch_exists newbranch "apply: new branch at base kept"
  assert_branch_exists wt_dirty "apply: dirty worktree branch kept"
  assert_branch_exists wt_locked "apply: locked worktree branch kept"
  assert_eq "0" "$([[ -d "$TEST_TMP_DIR/wt_clean" ]] && echo 1 || echo 0)" "apply: clean worktree directory removed"
  assert_eq "1" "$([[ -f "$TEST_TMP_DIR/wt_dirty/untracked.txt" ]] && echo 1 || echo 0)" "apply: dirty worktree contents untouched"
  assert_contains "$(cat "$REPO/.git/prunable.log")" " squashed " "apply: recovery log records branch"
}

test_gone_unmerged() {
  g checkout -q -b gonework
  commit_file "$REPO" gonework-1
  g checkout -q main
  g config remote.origin.url "$TEST_TMP_DIR/nonexistent"
  g config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
  g update-ref refs/remotes/origin/gonework HEAD
  g config branch.gonework.remote origin
  g config branch.gonework.merge refs/heads/gonework
  g update-ref -d refs/remotes/origin/gonework
  local out
  out=$(run)
  assert_contains "$out" "KEEP  gonework" "gone but unmerged: flagged KEEP"
}

test_dangling_origin_head() {
  # origin/HEAD points at origin/master, which does not exist: must fall back to main
  g symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
  local out
  out=$(cd "$REPO" && "$SCRIPT" 2>&1)
  assert_contains "$out" "base: main" "dangling origin/HEAD falls back to main"
  g symbolic-ref --delete refs/remotes/origin/HEAD
}

test_fetch_is_opt_in() {
  git clone -q --bare "$REPO" "$TEST_TMP_DIR/origin.git"
  g config remote.origin.url "$TEST_TMP_DIR/origin.git"
  g config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
  run > /dev/null
  local status=0
  g rev-parse --verify --quiet refs/remotes/origin/main > /dev/null || status=$?
  assert_not_status 0 "$status" "default run does not fetch"
  run --fetch > /dev/null
  status=0
  g rev-parse --verify --quiet refs/remotes/origin/main > /dev/null || status=$?
  assert_status 0 "$status" "--fetch updates remote refs"
}

test_bad_base() {
  local status=0
  (cd "$REPO" && "$SCRIPT" --base nope > /dev/null 2>&1) || status=$?
  assert_not_status 0 "$status" "unknown base exits non-zero"
}

main() {
  build_repo
  run_tests \
    test_dry_run \
    test_interactive \
    test_apply \
    test_gone_unmerged \
    test_dangling_origin_head \
    test_bad_base \
    test_fetch_is_opt_in \
    "$@"
}

main "$@"
