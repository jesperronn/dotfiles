#!/usr/bin/env bash
# shellcheck disable=SC1090,SC1091,SC2016,SC2034,SC2329

set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERIFY_OLLAMA_BIN="$DOTFILES_ROOT/bin/verify_ollama"
VERIFY_OLLAMA_PLIST="$DOTFILES_ROOT/link-file/Library/LaunchAgents/com.jesperronn.ollama-keep-alive.plist"
AI_TOOLS_FILE="$DOTFILES_ROOT/source/91_ai_tools.sh"

source "$DOTFILES_ROOT/bin/lib/bash_test.sh"
source "$VERIFY_OLLAMA_BIN" source

TEST_TMP_DIR="$(mktemp -d)"
cleanup_test_tmp() { rm -rf "$TEST_TMP_DIR"; }
trap 'cleanup_test_tmp' EXIT

# The host commands are stubbed as shell functions: run_main is sourced, so no
# test reaches the real uname, pgrep, ps, launchctl or PlistBuddy, and no stub
# script has to be written and launched.
setup_each_test() {
  TEST_DIR="$TEST_TMP_DIR/$1"
  mkdir "$TEST_DIR"
  unset OLLAMA_KEEP_ALIVE OLLAMA_CONTEXT_LENGTH
  OLLAMA_HOMEBREW_PLIST="$TEST_DIR/homebrew.mxcl.ollama.plist"
  OLLAMA_PLIST_BUDDY=stub_plist_buddy
  OLLAMA_PROCESS_NAME=ollama
  TEST_LAUNCHCTL_LOG="$TEST_DIR/launchctl.log"

  uname() { printf 'Darwin\n'; }
  pgrep() { printf '61055\n'; }
  ps() {
    [[ -n "$2" ]] || return 1
    printf '/opt/homebrew/opt/ollama/bin/ollama serve\n'
  }
  launchctl() {
    [[ "$1" == "setenv" ]] && { printf '%s %s %s\n' "$1" "$2" "$3" >>"$TEST_LAUNCHCTL_LOG"; return 0; }
    [[ "$1" == "getenv" ]] && return 0
    return 1
  }
  stub_plist_buddy() { return 1; }
}

# PlistBuddy that reports the given values: stub_plist_values KEEP_ALIVE [CONTEXT_LENGTH]
stub_plist_values() {
  STUB_KEEP_ALIVE="$1" STUB_CONTEXT_LENGTH="${2:-}"
  stub_plist_buddy() {
    [[ "$2" == *"OLLAMA_KEEP_ALIVE"* ]] && printf '%s\n' "$STUB_KEEP_ALIVE" && return 0
    [[ "$2" == *"OLLAMA_CONTEXT_LENGTH"* && -n "$STUB_CONTEXT_LENGTH" ]] && printf '%s\n' "$STUB_CONTEXT_LENGTH" && return 0
    return 1
  }
}

# PlistBuddy that reads and edits the plist file.
stub_editable_plist_buddy() {
  stub_plist_buddy() {
    local path="${!#}" content=""
    content="$(<"$path")"
    case "$2" in
      *Print*KEEP_ALIVE*) [[ "$content" == *30m* ]] && printf '30m\n' || printf '5m\n' ;;
      *Print*CONTEXT_LENGTH*) [[ "$content" == *524288* ]] && printf '524288\n' || printf '131072\n' ;;
      *Set*KEEP_ALIVE*) printf '%s\n' "${content//5m/30m}" >"$path" ;;
      *Set*CONTEXT_LENGTH*) printf '%s\n' "${content//131072/524288}" >"$path" ;;
    esac
  }
}

# Helper to create plist files efficiently
make_plist_with_env() {
  local path="$1" keep_alive="$2" context_length="$3"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n<dict>\n  <key>EnvironmentVariables</key>\n  <dict>\n    <key>OLLAMA_KEEP_ALIVE</key>\n    <string>%s</string>\n    <key>OLLAMA_CONTEXT_LENGTH</key>\n    <string>%s</string>\n  </dict>\n</dict>\n</plist>\n' "$keep_alive" "$context_length" >"$path"
}

test_desired_keep_alive_defaults_to_30m() {
  local output=""
  local status=0

  capture_command output status verify_ollama_desired_keep_alive
  assert_status "0" "$status" "desired keep-alive helper succeeds"
  assert_eq "30m" "$output" "desired keep-alive defaults to 30m"
}

test_desired_context_length_defaults_to_524288() {
  local output=""
  local status=0

  capture_command output status verify_ollama_desired_context_length
  assert_status "0" "$status" "desired context-length helper succeeds"
  assert_eq "524288" "$output" "desired context length defaults to 524288"
}

test_run_main_applies_launchctl_value_on_macos() {
  local output=""
  local status=0

  make_plist_with_env "$OLLAMA_HOMEBREW_PLIST" "30m" "524288"

  stub_plist_values 30m 524288

  capture_command output status run_main

  local launchctl_log_contents
  launchctl_log_contents="$(<"$TEST_LAUNCHCTL_LOG")"
  assert_status "0" "$status" "verify_ollama succeeds on macOS"
  assert_contains "$output" "Set OLLAMA_KEEP_ALIVE=30m for this login session" "verify_ollama reports the applied value"
  assert_contains "$output" "Set OLLAMA_CONTEXT_LENGTH=524288 for this login session" "verify_ollama reports the applied context value"
  assert_contains "$output" "Restart Ollama and any VS Code windows" "verify_ollama explains restart requirement"
  assert_contains "$launchctl_log_contents" "setenv OLLAMA_KEEP_ALIVE 30m" "verify_ollama writes launchctl env"
  assert_contains "$launchctl_log_contents" "setenv OLLAMA_CONTEXT_LENGTH 524288" "verify_ollama writes launchctl context env"
}

test_run_main_fails_when_homebrew_plist_is_wrong() {
  local output=""
  local status=0

  make_plist_with_env "$OLLAMA_HOMEBREW_PLIST" "5m" "131072"

  stub_plist_values 5m

  capture_command output status run_main

  assert_status "1" "$status" "verify_ollama fails when homebrew plist is wrong"
  assert_contains "$output" "does not set OLLAMA_KEEP_ALIVE=30m" "verify_ollama reports plist mismatch"
  assert_contains "$output" "next step: bin/verify_ollama --fix" "verify_ollama provides plist fix next step"
}

test_run_main_fails_when_ollama_is_not_running() {
  local output=""
  local status=0

  make_plist_with_env "$OLLAMA_HOMEBREW_PLIST" "30m" "524288"

  stub_plist_values 30m 524288
  pgrep() { return 1; }

  capture_command output status run_main

  assert_status "1" "$status" "verify_ollama fails when ollama is not running"
  assert_contains "$output" "Ollama is not running" "verify_ollama reports missing process"
  assert_contains "$output" "next step: brew services start ollama" "verify_ollama suggests the start command"
}

test_run_main_fix_repairs_homebrew_plist_and_restarts() {
  local output=""
  local status=0

  make_plist_with_env "$OLLAMA_HOMEBREW_PLIST" "5m" "131072"

  stub_editable_plist_buddy

  capture_command output status run_main --fix

  local plist_contents
  plist_contents="$(<"$OLLAMA_HOMEBREW_PLIST")"
  assert_status "0" "$status" "verify_ollama --fix succeeds"
  assert_contains "$output" "Homebrew Ollama plist" "verify_ollama --fix warns about the bad plist"
  assert_contains "$output" "editing: adding \"OLLAMA_KEEP_ALIVE=30m\"" "verify_ollama --fix reports the edit"
  assert_contains "$output" "editing: adding \"OLLAMA_CONTEXT_LENGTH=524288\"" "verify_ollama --fix reports the context edit"
  assert_contains "$output" "done, edit successful" "verify_ollama --fix confirms the edit"
  assert_contains "$output" "next step: brew services restart ollama" "verify_ollama --fix gives the restart next step"
  assert_contains "$plist_contents" "30m" "verify_ollama --fix repairs the plist"
  assert_contains "$plist_contents" "524288" "verify_ollama --fix repairs the context length"
}

test_run_main_fix_survives_launchctl_setenv_failure() {
  local output=""
  local status=0

  make_plist_with_env "$OLLAMA_HOMEBREW_PLIST" "5m" "131072"

  stub_editable_plist_buddy
  launchctl() {
    [[ "$1" == "getenv" ]] && return 0
    [[ "$1" == "setenv" ]] && { printf 'Could not set environment: 150: Operation not permitted while System Integrity Protection is engaged\n' >&2; return 1; }
    return 1
  }

  capture_command output status run_main --fix

  assert_status "0" "$status" "verify_ollama --fix ignores launchctl setenv failure"
  assert_contains "$output" "Could not set OLLAMA_KEEP_ALIVE=30m for this login session." "verify_ollama warns about the session env failure"
  assert_contains "$output" "next step: run bin/verify_ollama without sudo, or set it manually with launchctl" "verify_ollama explains the fallback"
  assert_contains "$output" "done, edit successful" "verify_ollama still completes the plist repair"
  assert_contains "$(<"$OLLAMA_HOMEBREW_PLIST")" "30m" "verify_ollama still repairs the plist"
}

test_sourcing_ai_tools_exports_keep_alive() {
  source "$AI_TOOLS_FILE"
  assert_eq "30m" "$OLLAMA_KEEP_ALIVE" "ai tools source exports the keep-alive env"
  assert_eq "524288" "$OLLAMA_CONTEXT_LENGTH" "ai tools source exports the context length env"
}

test_sourcing_ai_tools_keeps_export_stable() {
  source "$AI_TOOLS_FILE"
  assert_eq "30m" "$OLLAMA_KEEP_ALIVE" "ai tools source keeps the env export stable"
  assert_eq "524288" "$OLLAMA_CONTEXT_LENGTH" "ai tools source keeps the context length export stable"
}

test_run_main_skips_outside_macos() {
  local output=""
  local status=0

  uname() { printf 'Linux\n'; }

  capture_command output status run_main

  assert_status "0" "$status" "verify_ollama skips non-macOS hosts"
  assert_contains "$output" "Skipping: Ollama launchd env setup is only needed on macOS." "verify_ollama explains the skip"
}

test_launch_agent_plist_targets_verify_ollama() {
  local plist_contents=""

  plist_contents="$(<"$VERIFY_OLLAMA_PLIST")"
  assert_contains "$plist_contents" "bin/verify_ollama" "launch agent calls the verifier script"
  assert_contains "$plist_contents" "RunAtLoad" "launch agent runs at login"
}

run_tests_parallel "$@"
