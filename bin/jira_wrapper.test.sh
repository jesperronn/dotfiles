#!/usr/bin/env bash
# shellcheck disable=SC1090,SC1091

set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

source "$DOTFILES_ROOT/bin/lib/bash_test.sh"

STUB_DIR="$(mktemp -d)"

cleanup_test_tmp() {
  rm -rf "$STUB_DIR"
}
trap 'cleanup_test_tmp' EXIT

# Stub op and jira so no 1Password prompt or Jira server is ever reached.
cat > "$STUB_DIR/op" <<'STUB'
#!/usr/bin/env bash
echo "op $* token=$JIRA_API_TOKEN"
exit "${OP_STUB_STATUS:-0}"
STUB
cat > "$STUB_DIR/jira" <<'STUB'
#!/usr/bin/env bash
echo "jira $* token=${JIRA_API_TOKEN:-none}"
STUB
chmod +x "$STUB_DIR/op" "$STUB_DIR/jira"
export PATH="$STUB_DIR:$PATH"

unset JIRA_API_TOKEN JIRA_OP_REFERENCE FORCE_COLOR
source "$DOTFILES_ROOT/source/80_jira.sh"

test_fetches_through_op_run() {
  local output="" status=0

  capture_command output status jira sprint list
  assert_status "0" "$status" "jira succeeds"
  assert_contains "$output" "Waiting for 1Password: op run JIRA_API_TOKEN=op://stil/JIRA_API_TOKEN_NINE_JRJ/token..." "hints that 1Password will be asked"
  assert_contains "$output" "op run --no-masking -- jira sprint list token=op://stil/JIRA_API_TOKEN_NINE_JRJ/token" "runs jira through op run"
}

test_existing_token_skips_op() {
  local output="" status=0

  JIRA_API_TOKEN=preset capture_command output status jira sprint list
  assert_eq "jira sprint list token=preset" "$output" "uses the token already set"
}

test_completion_skips_op() {
  local output="" status=0

  capture_command output status jira __complete sprint
  assert_eq "jira __complete sprint token=none" "$output" "completion never asks 1Password"
}

test_op_failure_is_returned() {
  local output="" status=0

  OP_STUB_STATUS=3 capture_command output status jira sprint list
  assert_status "3" "$status" "returns op's exit status"
}

test_fetches_through_op_run
test_existing_token_skips_op
test_completion_skips_op
test_op_failure_is_returned
