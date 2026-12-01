#!/usr/bin/env bash
# shellcheck disable=SC1090,SC1091,SC2088

set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOTFILES_BIN="$DOTFILES_ROOT/bin/dotfiles"

source "$DOTFILES_ROOT/bin/lib/bash_test.sh"

TEST_TMP_DIR=""

cleanup_test_tmp() {
  rm -rf "$TEST_TMP_DIR"
}

setup_tmpdir() {
  TEST_TMP_DIR="$(mktemp -d)"
  trap 'cleanup_test_tmp' EXIT
}

test_readme_relative_links_exist() {
  local line="" target="" output="" status=0
  local link_pattern='\]\(([^)#]+)(#[^)]*)?\)'
  while IFS= read -r line; do
    while [[ "$line" =~ $link_pattern ]]; do
      target="${BASH_REMATCH[1]}"
      line="${line#*"${BASH_REMATCH[0]}"}"
      [[ "$target" == *://* ]] && continue
      capture_command output status test -e "$DOTFILES_ROOT/$target"
      assert_status 0 "$status" "README link exists: $target"
    done
  done < "$DOTFILES_ROOT/README.md"
}

test_readme_lists_current_init_scripts() {
  local readme="" script=""
  readme="$(cat "$DOTFILES_ROOT/README.md")"
  for script in "$DOTFILES_ROOT"/init/*.sh; do
    assert_contains "$readme" "(init/$(basename "$script"))" "README links current init script $(basename "$script")"
  done
}

test_link_phase_skips_temporary_link_file_artifacts() {
  local home_dir="$TEST_TMP_DIR/home"
  local repo_root="$home_dir/src/dotfiles"
  local output=""
  local status=0

  mkdir -p "$repo_root/link-file/.config/myapp" "$repo_root/link-dir" "$repo_root/copy" "$repo_root/init"
  cp "$DOTFILES_BIN" "$repo_root/bin.dotfiles"
  mkdir -p "$repo_root/bin"
  mv "$repo_root/bin.dotfiles" "$repo_root/bin/dotfiles"
  chmod +x "$repo_root/bin/dotfiles"

  printf 'managed\n' >"$repo_root/link-file/.claude.json"
  printf 'temp\n' >"$repo_root/link-file/.claude.json.tmp.14926.28a48d52b754"
  printf 'swap\n' >"$repo_root/link-file/.config/myapp/settings.json.swp"
  printf 'managed nested\n' >"$repo_root/link-file/.config/myapp/settings.json"

  capture_command output status env HOME="$home_dir" bash "$repo_root/bin/dotfiles" --link

  assert_status "0" "$status" "dotfiles --link succeeds"
  assert_contains "$output" "Linking ~/.claude.json." "managed top-level file is linked"
  assert_contains "$output" "Linking ~/.config/myapp/settings.json." "managed nested file is linked"
  assert_not_contains "$output" ".claude.json.tmp.14926.28a48d52b754" "tmp artifact is not linked"
  assert_not_contains "$output" "settings.json.swp" "swap artifact is not linked"
  if [[ -e "$home_dir/.claude.json.tmp.14926.28a48d52b754" || -L "$home_dir/.claude.json.tmp.14926.28a48d52b754" ]]; then
    test_fail "tmp artifact is not created in home" "Unexpected linked temp file at [$home_dir/.claude.json.tmp.14926.28a48d52b754]"
  fi
}

test_link_phase_does_not_link_state_heavy_top_level_dirs() {
  local home_dir="$TEST_TMP_DIR/home-state-dirs"
  local repo_root="$home_dir/src/dotfiles"
  local output=""
  local status=0

  mkdir -p "$repo_root/link-dir/.config/myapp" "$repo_root/link-dir/.vim/plugin" "$repo_root/link-file/.config/myapp" "$repo_root/copy" "$repo_root/init"
  cp "$DOTFILES_BIN" "$repo_root/bin.dotfiles"
  mkdir -p "$repo_root/bin"
  mv "$repo_root/bin.dotfiles" "$repo_root/bin/dotfiles"
  chmod +x "$repo_root/bin/dotfiles"

  printf 'runtime state\n' >"$repo_root/link-dir/.config/myapp/state.json"
  printf 'managed config\n' >"$repo_root/link-file/.config/myapp/settings.json"
  printf 'vim plugin\n' >"$repo_root/link-dir/.vim/plugin/example.vim"

  capture_command output status env HOME="$home_dir" bash "$repo_root/bin/dotfiles" --link

  assert_status "0" "$status" "dotfiles --link succeeds"
  assert_not_contains "$output" "Linking ~/.config." "state-heavy .config directory is not linked wholesale"
  assert_contains "$output" "Linking ~/.config/myapp/settings.json." "nested config file is linked individually"
  assert_contains "$output" "Linking ~/.vim." "managed link-dir directory is still linked"
  if [[ -L "$home_dir/.config" ]]; then
    test_fail ".config is not a symlink" "Unexpected symlink at [$home_dir/.config]"
  fi
  if [[ ! -L "$home_dir/.config/myapp/settings.json" ]]; then
    test_fail "nested config file is linked" "Missing symlink at [$home_dir/.config/myapp/settings.json]"
  fi
}

test_link_phase_replaces_old_managed_parent_dir_symlinks() {
  local home_dir="$TEST_TMP_DIR/home-parent-symlink"
  local repo_root="$home_dir/src/dotfiles"
  local output=""
  local status=0

  mkdir -p "$repo_root/link-dir/.config/myapp" "$repo_root/link-file/.config/myapp" "$repo_root/copy" "$repo_root/init" "$home_dir"
  cp "$DOTFILES_BIN" "$repo_root/bin.dotfiles"
  mkdir -p "$repo_root/bin"
  mv "$repo_root/bin.dotfiles" "$repo_root/bin/dotfiles"
  chmod +x "$repo_root/bin/dotfiles"

  printf 'runtime state\n' >"$repo_root/link-dir/.config/myapp/state.json"
  printf 'managed config\n' >"$repo_root/link-file/.config/myapp/settings.json"
  ln -s "$repo_root/link-dir/.config" "$home_dir/.config"

  capture_command output status env HOME="$home_dir" bash "$repo_root/bin/dotfiles" --link

  assert_status "0" "$status" "dotfiles --link succeeds"
  assert_contains "$output" "Backing up managed directory link ~/.config." "old managed parent symlink is backed up"
  if [[ -L "$home_dir/.config" ]]; then
    test_fail ".config is replaced with a directory" "Unexpected symlink at [$home_dir/.config]"
  fi
  if [[ ! -L "$home_dir/.config/myapp/settings.json" ]]; then
    test_fail "nested config file is linked under real parent dir" "Missing symlink at [$home_dir/.config/myapp/settings.json]"
  fi
  if [[ -e "$repo_root/link-dir/.config/myapp/settings.json" || -L "$repo_root/link-dir/.config/myapp/settings.json" ]]; then
    test_fail "nested config is not written back into link-dir" "Unexpected file at [$repo_root/link-dir/.config/myapp/settings.json]"
  fi
}

test_link_phase_replaces_old_parent_symlink_even_when_file_target_matches() {
  local home_dir="$TEST_TMP_DIR/home-parent-symlink-same-file"
  local repo_root="$home_dir/src/dotfiles"
  local output=""
  local status=0

  mkdir -p "$repo_root/link-dir/.cave/agent" "$repo_root/link-file/.cave/agent" "$repo_root/copy" "$repo_root/init" "$home_dir"
  cp "$DOTFILES_BIN" "$repo_root/bin.dotfiles"
  mkdir -p "$repo_root/bin"
  mv "$repo_root/bin.dotfiles" "$repo_root/bin/dotfiles"
  chmod +x "$repo_root/bin/dotfiles"

  printf 'managed model config\n' >"$repo_root/link-file/.cave/agent/models.json"
  ln -s "$repo_root/link-file/.cave/agent/models.json" "$repo_root/link-dir/.cave/agent/models.json"
  ln -s "$repo_root/link-dir/.cave" "$home_dir/.cave"

  capture_command output status env HOME="$home_dir" bash "$repo_root/bin/dotfiles" --link

  assert_status "0" "$status" "dotfiles --link succeeds"
  assert_contains "$output" "Backing up managed directory link ~/.cave." "matching file under old parent symlink still triggers parent backup"
  if [[ -L "$home_dir/.cave" ]]; then
    test_fail ".cave is replaced with a directory" "Unexpected symlink at [$home_dir/.cave]"
  fi
  if [[ ! -L "$home_dir/.cave/agent/models.json" ]]; then
    test_fail "matching nested file is relinked under real parent dir" "Missing symlink at [$home_dir/.cave/agent/models.json]"
  fi
}

test_link_phase_links_symlinked_instruction_file() {
  local home_dir="$TEST_TMP_DIR/home-instructions"
  local repo_root="$home_dir/src/dotfiles"
  local output=""
  local status=0

  mkdir -p "$repo_root/bin" "$repo_root/link-file/.codex" "$repo_root/link-dir/.agents" "$repo_root/copy" "$repo_root/init"
  cp "$DOTFILES_BIN" "$repo_root/bin/dotfiles"
  printf 'shared instructions\n' >"$repo_root/link-dir/.agents/AGENTS.md"
  ln -s ../../link-dir/.agents/AGENTS.md "$repo_root/link-file/.codex/AGENTS.md"
  ln -s "$repo_root/link-dir/.agents" "$repo_root/link-file/.codex/directory"
  ln -s missing "$repo_root/link-file/.codex/broken"

  capture_command output status env HOME="$home_dir" bash "$repo_root/bin/dotfiles" --link

  assert_status "0" "$status" "dotfiles --link accepts symlinked files"
  assert_contains "$output" "Linking ~/.codex/AGENTS.md." "symlinked instructions are installed"
  assert_eq "$repo_root/link-file/.codex/AGENTS.md" "$(readlink "$home_dir/.codex/AGENTS.md")" "Codex instructions link through the managed file"
  assert_eq "$(cat "$home_dir/.agents/AGENTS.md")" "$(cat "$home_dir/.codex/AGENTS.md")" "Codex reads the shared instructions"
  assert_not_contains "$output" "Linking ~/.codex/directory." "directory symlinks are skipped"
  assert_not_contains "$output" "Linking ~/.codex/broken." "broken symlinks are skipped"
}

test_check_reports_replaced_and_missing_links() {
  local home_dir="$TEST_TMP_DIR/home-check"
  local repo_root="$home_dir/src/dotfiles"
  local output=""
  local status=0

  mkdir -p "$repo_root/bin" "$repo_root/link-file/.omlx" "$repo_root/link-dir" "$repo_root/copy" "$repo_root/init" "$home_dir/.omlx"
  cp "$DOTFILES_BIN" "$repo_root/bin/dotfiles"
  printf 'a\n' >"$repo_root/link-file/.omlx/model_settings.json"
  printf 'b\n' >"$repo_root/link-file/.okfile"
  printf 'c\n' >"$repo_root/link-file/.missingfile"
  ln -s "$repo_root/link-file/.okfile" "$home_dir/.okfile"
  printf 'saved by app\n' >"$home_dir/.omlx/model_settings.json"

  capture_command output status env HOME="$home_dir" bash "$repo_root/bin/dotfiles" --check

  assert_status "1" "$status" "dotfiles --check fails when links are broken"
  assert_contains "$output" "~/.omlx/model_settings.json: regular file replaced the symlink" "replaced symlink is reported"
  assert_contains "$output" "~/.missingfile: missing" "missing link is reported"
  assert_not_contains "$output" "~/.okfile:" "intact link is not reported"
  assert_contains "$output" "2 of 3 link-file entries are not linked" "summary counts broken links"
  if [[ -e "$repo_root/backups" || "$(cat "$home_dir/.omlx/model_settings.json")" != "saved by app" ]]; then
    test_fail "check is read-only" "check created backups or changed the live file"
  fi
}

test_check_passes_when_all_links_intact() {
  local home_dir="$TEST_TMP_DIR/home-check-ok"
  local repo_root="$home_dir/src/dotfiles"
  local output=""
  local status=0

  mkdir -p "$repo_root/bin" "$repo_root/link-file" "$repo_root/link-dir" "$repo_root/copy" "$repo_root/init"
  cp "$DOTFILES_BIN" "$repo_root/bin/dotfiles"
  printf 'b\n' >"$repo_root/link-file/.okfile"
  ln -s "$repo_root/link-file/.okfile" "$home_dir/.okfile"

  capture_command output status env HOME="$home_dir" bash "$repo_root/bin/dotfiles" --check

  assert_status "0" "$status" "dotfiles --check passes with intact links"
  assert_contains "$output" "All 1 link-file entries are linked." "success message is shown"
}

setup_tmpdir
run_tests "$@"
