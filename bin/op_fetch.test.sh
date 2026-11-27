#!/usr/bin/env bash
# shellcheck disable=SC1090,SC1091

set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$DOTFILES_ROOT/bin/lib/bash_test.sh"
source "$DOTFILES_ROOT/bin/lib/op_fetch.sh"

STUB_DIR="$(mktemp -d)"
cleanup_test_tmp() {
  rm -rf "$STUB_DIR"
}
trap 'cleanup_test_tmp' EXIT

mkdir -p "$STUB_DIR/bin"
cat > "$STUB_DIR/bin/op" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/op_args"
if [[ -n "${OP_STUB_CREDENTIAL_ONLY:-}" && "$*" != *label=credential* ]]; then exit 1; fi
printf '%s\n' "${OP_STUB_VALUE-s3cret-value}"
exit "${OP_STUB_STATUS:-0}"
STUB
chmod +x "$STUB_DIR/bin/op"
export STUB_DIR
export PATH="$STUB_DIR/bin:$PATH"

test_fetches_field_and_hints_on_stderr() {
  local out err
  rm -f "$STUB_DIR/op_args"
  out="$(op_fetch MY_ITEM token 2>"$STUB_DIR/err")"
  err="$(cat "$STUB_DIR/err")"
  assert_eq "s3cret-value" "$out" "stdout carries only the secret"
  assert_eq "item get MY_ITEM --fields label=token --reveal" "$(cat "$STUB_DIR/op_args")" "calls op item get with label and --reveal"
  assert_contains "$err" "Waiting for 1Password: op item get MY_ITEM --fields label=token..." "stderr shows the command being waited on"
}

test_env_override_skips_op() {
  local out
  rm -f "$STUB_DIR/op_args"
  out="$(MY_TOKEN=from-env op_fetch MY_ITEM token MY_TOKEN 2>&1)"
  assert_eq "from-env" "$out" "env var value is used"
  assert_eq "absent" "$([[ -e "$STUB_DIR/op_args" ]] && echo present || echo absent)" "op is not called when the env var is set"
}

test_empty_env_falls_back_to_op() {
  local out
  out="$(MY_TOKEN="" op_fetch MY_ITEM token MY_TOKEN 2>/dev/null)"
  assert_eq "s3cret-value" "$out" "empty env var falls back to op"
}

test_op_failure_returns_status_and_message() {
  local status=0 err
  OP_STUB_STATUS=3 op_fetch MY_ITEM token MY_TOKEN >/dev/null 2>"$STUB_DIR/err" || status=$?
  err="$(cat "$STUB_DIR/err")"
  assert_status "3" "$status" "returns op's exit status"
  assert_contains "$err" "Could not fetch MY_ITEM from 1Password (exit 3); or set MY_TOKEN" "failure message names item, status and env override"
}

test_empty_value_is_a_failure() {
  local status=0
  OP_STUB_VALUE="" op_fetch MY_ITEM token >/dev/null 2>&1 || status=$?
  assert_status "1" "$status" "empty field counts as failure"
}

test_missing_op_returns_127() {
  local status=0 err
  PATH="/usr/bin:/bin" op_fetch MY_ITEM token >/dev/null 2>"$STUB_DIR/err" || status=$?
  err="$(cat "$STUB_DIR/err")"
  assert_status "127" "$status" "missing op returns 127"
  assert_contains "$err" "op (1Password CLI) not found" "missing op is explained"
}

test_fallback_field_is_tried_when_first_is_empty() {
  local out
  rm -f "$STUB_DIR/op_args"
  out="$(OP_STUB_CREDENTIAL_ONLY=1 OP_STUB_VALUE=from-credential op_fetch MY_ITEM token,credential 2>/dev/null)"
  assert_eq "from-credential" "$out" "falls back to the second label"
  assert_eq "2" "$(wc -l < "$STUB_DIR/op_args" | tr -d ' ')" "op is asked once per label"
  assert_contains "$(cat "$STUB_DIR/op_args")" "--fields label=token" "first label is tried first"
}

test_mask() {
  assert_eq "abc***xyz" "$(op_mask abcdefghijklmnopqrstuvwxyz)" "long secrets keep first and last three"
  assert_eq "****" "$(op_mask short)" "short secrets are fully masked"
}

test_skill_copy_is_identical() {
  assert_eq "same" "$(cmp -s "$DOTFILES_ROOT/bin/lib/op_fetch.sh" "$DOTFILES_ROOT/link-dir/.agents/skills/fancy-interactive-bash/assets/op_fetch.sh" && echo same || echo different)" "skill asset copy matches bin/lib/op_fetch.sh"
}

run_tests "$@"
