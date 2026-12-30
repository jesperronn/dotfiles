#!/usr/bin/env bash
# shellcheck disable=SC1090,SC1091

set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$DOTFILES_ROOT/bin/copilot-leaderboard"

source "$DOTFILES_ROOT/bin/lib/bash_test.sh"

SUITE_TMP_DIR=""
TEST_TMP_DIR=""

cleanup_test_tmp() {
  [[ -z "$SUITE_TMP_DIR" ]] || rm -rf "$SUITE_TMP_DIR"
}

setup_tmpdir() {
  SUITE_TMP_DIR="$(mktemp -d)"
  trap 'cleanup_test_tmp' EXIT
}

# Private scratch dir per test, so tests can run concurrently.
setup_each_test() {
  TEST_TMP_DIR="$SUITE_TMP_DIR/$1"
  mkdir -p "$TEST_TMP_DIR"
}

strip_ansi() {
  perl -pe 's/\e\[[0-9;]*m//g'
}

write_config() {
  local path="$1"
  mkdir -p "$(dirname "$path")"
  printf '[accounts.stil]\nlabel = "buvm-stil"\napi_path = "orgs/buvm-stil"\narchive_dir = "~/src/copilot-leaderboard-stil"\ntoken_from_1password_item = "GITHUB_COPILOT_BUVM_STIL_USAGE"\n\n[accounts.nine]\nlabel = "nine"\napi_path = "enterprises/nine"\narchive_dir = "~/src/copilot-leaderboard-nine"\ntoken_from_1password_item = "GITHUB_COPILOT_TOKEN_JRJ_NINE"\n' > "$path"
}

write_nine_only_config() {
  local path="$1"
  mkdir -p "$(dirname "$path")"
  printf '[accounts.nine]\nlabel = "nine"\napi_path = "enterprises/nine"\narchive_dir = "~/src/copilot-leaderboard-nine"\ntoken_from_1password_item = "GITHUB_COPILOT_TOKEN_JRJ_NINE"\n' > "$path"
}

# Fixture: 3 users over 3 days in June 2026, cells show "credits/interactions"
# alice:   100/10 | 50/5 | 20/3 | total=170/18
# bob:     80/8   | 60/6 | 40/4 | total=180/18
# charlie: 10/2   | 5/1  | (no day3) | total=15/3
# Grand total credits=365, interactions=39
_FIXTURE_DATA='{"user_login":"alice","day":"2026-06-01","ai_credits_used":100.9,"user_initiated_interaction_count":10,"code_acceptance_activity_count":5,"code_generation_activity_count":20,"loc_suggested_to_add_sum":100,"loc_added_sum":50,"report_start_day":"2026-05-14","report_end_day":"2026-06-10","organization_id":"123","enterprise_id":""}
{"user_login":"alice","day":"2026-06-02","ai_credits_used":50.7,"user_initiated_interaction_count":5,"code_acceptance_activity_count":3,"code_generation_activity_count":12,"loc_suggested_to_add_sum":60,"loc_added_sum":30,"report_start_day":"2026-05-14","report_end_day":"2026-06-10","organization_id":"123","enterprise_id":""}
{"user_login":"alice","day":"2026-06-03","ai_credits_used":20.3,"user_initiated_interaction_count":3,"code_acceptance_activity_count":2,"code_generation_activity_count":8,"loc_suggested_to_add_sum":40,"loc_added_sum":20,"report_start_day":"2026-05-14","report_end_day":"2026-06-10","organization_id":"123","enterprise_id":""}
{"user_login":"bob","day":"2026-06-01","ai_credits_used":80.1,"user_initiated_interaction_count":8,"code_acceptance_activity_count":2,"code_generation_activity_count":15,"loc_suggested_to_add_sum":80,"loc_added_sum":20,"report_start_day":"2026-05-14","report_end_day":"2026-06-10","organization_id":"123","enterprise_id":""}
{"user_login":"bob","day":"2026-06-02","ai_credits_used":60.5,"user_initiated_interaction_count":6,"code_acceptance_activity_count":1,"code_generation_activity_count":10,"loc_suggested_to_add_sum":50,"loc_added_sum":15,"report_start_day":"2026-05-14","report_end_day":"2026-06-10","organization_id":"123","enterprise_id":""}
{"user_login":"bob","day":"2026-06-03","ai_credits_used":40.9,"user_initiated_interaction_count":4,"code_acceptance_activity_count":0,"code_generation_activity_count":6,"loc_suggested_to_add_sum":30,"loc_added_sum":10,"report_start_day":"2026-05-14","report_end_day":"2026-06-10","organization_id":"123","enterprise_id":""}
{"user_login":"charlie","day":"2026-06-01","ai_credits_used":10.2,"user_initiated_interaction_count":2,"code_acceptance_activity_count":0,"code_generation_activity_count":3,"loc_suggested_to_add_sum":10,"loc_added_sum":0,"report_start_day":"2026-05-14","report_end_day":"2026-06-10","organization_id":"123","enterprise_id":""}
{"user_login":"charlie","day":"2026-06-02","ai_credits_used":5.8,"user_initiated_interaction_count":1,"code_acceptance_activity_count":0,"code_generation_activity_count":2,"loc_suggested_to_add_sum":5,"loc_added_sum":0,"report_start_day":"2026-05-14","report_end_day":"2026-06-10","organization_id":"123","enterprise_id":""}'

write_fixture() {
  local dir="$1"
  mkdir -p "$dir/archive"
  printf '%s\n' "$_FIXTURE_DATA" > "$dir/archive/2026-06-10.ndjson"
}

capture_with_config() {
  local output_var="$1"
  local status_var="$2"
  local config_path="$3"
  shift 3
  capture_command "$output_var" "$status_var" env "COPILOT_LEADERBOARD_CONFIG=$config_path" "$@"
}

capture_with_default_config() {
  local output_var="$1"
  local status_var="$2"
  shift 2
  local config="$TEST_TMP_DIR/default-config.toml"
  [[ -f "$config" ]] || write_config "$config"
  capture_with_config "$output_var" "$status_var" "$config" "$@"
}

test_help_exits_zero() {
  local config="$TEST_TMP_DIR/help-config.toml"
  write_config "$config"
  local output="" status=0
  capture_with_config output status "$config" "$BIN" --help
  assert_status "0" "$status" "--help exits 0"
  assert_contains "$output" "Usage:" "--help shows usage"
  assert_contains "$output" "--only NAMES" "--help mentions --only"
  assert_contains "$output" "--all" "--help mentions --all"
  assert_contains "$output" "Available accounts:" "--help shows available accounts"
  assert_contains "$output" "nine, stil" "--help lists accounts"
  assert_contains "$output" "$config" "--help shows config path"
  assert_contains "$output" "Examples:" "--help shows examples"
  assert_contains "$output" "copilot-leaderboard --init" "--help shows init example"
  assert_contains "$output" "copilot-leaderboard --only nine,stil --month" "--help shows multi-account month example"
  assert_contains "$output" "Config format:" "--help shows config hint"
  assert_contains "$output" "--debug" "--help mentions --debug"
  assert_contains "$output" "--verbose" "--help mentions --verbose"
  assert_contains "$output" "--full" "--help mentions --full"
  if grep -q -- "copilot-leaderboard --only nine --update" < <(echo "$output"); then
    test_fail "--help should not include redundant single-account update example" "$output"
  else
    test_pass "--help omits redundant single-account update example"
  fi
  if grep -q -- "copilot-leaderboard --all --report-only" < <(echo "$output"); then
    test_fail "--help should not include redundant all report-only example" "$output"
  else
    test_pass "--help omits redundant all report-only example"
  fi
  if grep -q -- "--stil\\|--nine" < <(echo "$output"); then
    test_fail "--help should not advertise legacy aliases" "$output"
  else
    test_pass "--help hides legacy aliases"
  fi
}

test_interactions_hidden_from_terminal_by_default() {
  local dir="$TEST_TMP_DIR/default-sections"
  write_fixture "$dir"
  local output="" status=0
  capture_with_default_config output status "$BIN" --only stil --report-only --archive-dir "$dir" --month 2026-06
  assert_status "0" "$status" "default report exits 0"
  assert_not_contains "$output" "user_initiated_interaction_count" "default terminal output hides interaction section"
  assert_contains "$(cat "$dir/2026-06-report.md")" "user_initiated_interaction_count" "saved Markdown keeps interaction section"
}

test_full_shows_interactions_in_terminal() {
  local dir="$TEST_TMP_DIR/full-sections"
  write_fixture "$dir"
  local output="" status=0
  capture_with_default_config output status "$BIN" --only stil --report-only --archive-dir "$dir" --month 2026-06 --full
  assert_status "0" "$status" "full report exits 0"
  assert_contains "$output" "user_initiated_interaction_count" "--full terminal output shows interaction section"
}

test_debug_reports_diagnostics_without_credentials() {
  local dir="$TEST_TMP_DIR/debug"
  write_fixture "$dir"
  local output="" status=0
  capture_with_default_config output status "$BIN" --only stil --report-only --archive-dir "$dir" --month 2026-06 --debug
  assert_status "0" "$status" "--debug report exits 0"
  assert_contains "$output" "[debug] Arguments parsed:" "--debug reports parsed arguments"
  assert_contains "$output" "[debug] Loaded configuration:" "--debug reports configuration"
  assert_contains "$output" "[debug] Selected accounts: stil" "--debug reports selected account"
  assert_contains "$output" "[debug] Loading 1 archive file(s)" "--debug reports archive discovery"
  assert_contains "$output" "[debug] Loaded 8 unique user/day record(s)" "--debug reports record count"
  assert_contains "$output" "[debug] Built leaderboard for 2026-06" "--debug reports leaderboard summary"
  if grep -q "GITHUB_COPILOT" < <(echo "$output"); then
    test_fail "--debug should not expose token source details in report-only mode"
  else
    test_pass "--debug does not expose credentials in report-only mode"
  fi
}

test_verbose_and_debug_link_to_fetched_metadata() {
  local fake_bin="$TEST_TMP_DIR/metadata-bin"
  local config="$TEST_TMP_DIR/metadata-config.toml"
  local archive_dir="$TEST_TMP_DIR/metadata-archive"
  mkdir -p "$fake_bin"
  cat > "$fake_bin/curl" <<'CURL'
#!/bin/sh
if [ "${*#*https://api.github.com/user}" != "$*" ]; then
  printf '{"login":"debug-user"}\n200\n'
elif [ "${*#*users-28-day/latest}" != "$*" ]; then
  printf '{"report_start_day":"2026-06-01","download_links":["https://example.test/shard?signature=secret-value"]}\n200\n'
else
  printf '{"user_login":"alice","day":"2026-06-01","ai_credits_used":1,"user_initiated_interaction_count":1}\n'
fi
CURL
  chmod +x "$fake_bin/curl"
  cat > "$config" <<'TOML'
[accounts.stil]
label = "buvm-stil"
api_path = "orgs/buvm-stil"
archive_dir = "/unused"
token_from_env = "TEST_COPILOT_TOKEN"
TOML

  local flag output status meta_file
  meta_file="$archive_dir/archive/$(date -u +%F)-meta.json"
  for flag in --debug --verbose; do
    output="" status=0
    capture_command output status env "PATH=$fake_bin:$PATH" "COPILOT_LEADERBOARD_CONFIG=$config" TEST_COPILOT_TOKEN="fake-token" \
      "$BIN" --only stil --update --archive-dir "$archive_dir" --month 2026-06 "$flag"
    assert_status "0" "$status" "$flag update exits 0"
    assert_contains "$output" "file://$meta_file" "$flag links to exact saved metadata"
    assert_not_contains "$output" '"report_start_day":"2026-06-01"' "$flag does not dump metadata"
    assert_not_contains "$output" "secret-value" "$flag hides signed URL secret"
    assert_contains "$output" "1 download link(s)" "$flag shows parsed link count"
    assert_contains "$(cat "$meta_file")" "secret-value" "$flag preserves exact fetched metadata on disk"
  done
}

test_verbose_links_to_metadata_when_json_is_invalid() {
  local fake_bin="$TEST_TMP_DIR/invalid-metadata-bin"
  local config="$TEST_TMP_DIR/invalid-metadata-config.toml"
  local archive_dir="$TEST_TMP_DIR/invalid-metadata-archive"
  mkdir -p "$fake_bin"
  cat > "$fake_bin/curl" <<'CURL'
#!/bin/sh
if [ "${*#*https://api.github.com/user}" != "$*" ]; then
  printf '{"login":"debug-user"}\n200\n'
else
  printf '{invalid json\n200\n'
fi
CURL
  chmod +x "$fake_bin/curl"
  cat > "$config" <<'TOML'
[accounts.stil]
label = "buvm-stil"
api_path = "orgs/buvm-stil"
archive_dir = "/unused"
token_from_env = "TEST_COPILOT_TOKEN"
TOML

  local output="" status=0 meta_file
  meta_file="$archive_dir/archive/$(date -u +%F)-meta.json"
  capture_command output status env "PATH=$fake_bin:$PATH" "COPILOT_LEADERBOARD_CONFIG=$config" TEST_COPILOT_TOKEN="fake-token" \
    "$BIN" --only stil --update --archive-dir "$archive_dir" --verbose
  assert_status "1" "$status" "invalid metadata exits 1"
  assert_contains "$output" "file://$meta_file" "invalid metadata still has saved response link"
  assert_contains "$(cat "$meta_file")" '{invalid json' "invalid metadata preserves exact response"
}

test_401_reports_authenticated_user_endpoint() {
  local fake_bin="$TEST_TMP_DIR/fake-bin"
  local config="$TEST_TMP_DIR/401-config.toml"
  mkdir -p "$fake_bin"
  cat > "$fake_bin/curl" <<'CURL'
#!/bin/sh
if [ "${*#*https://api.github.com/user}" != "$*" ]; then
  printf '{"login":"debug-user"}\n200\n'
else
  printf '{"message":"Bad credentials"}\n401\n'
fi
CURL
  chmod +x "$fake_bin/curl"
  mkdir -p "$(dirname "$config")"
  cat > "$config" <<'TOML'
[accounts.stil]
label = "buvm-stil"
api_path = "orgs/buvm-stil"
archive_dir = "~/src/copilot-leaderboard-stil"
token_from_env = "TEST_COPILOT_TOKEN"
TOML

  local output="" status=0
  capture_command output status env "PATH=$fake_bin:$PATH" "COPILOT_LEADERBOARD_CONFIG=$config" TEST_COPILOT_TOKEN="fake-token" "$BIN" --only stil --update --debug
  assert_status "1" "$status" "401 metrics response exits 1"
  assert_contains "$output" "GitHub returned 401" "401 error is identified"
  assert_contains "$output" "GitHub authentication preflight: https://api.github.com/user returned login=debug-user" "preflight reports authenticated user"
  if grep -q "fake-token" < <(echo "$output"); then
    test_fail "401 diagnostics should not expose the token"
  else
    test_pass "401 diagnostics do not expose the token"
  fi
}

test_update_reports_token_permissions() {
  local fake_bin="$TEST_TMP_DIR/scopes-bin"
  local config="$TEST_TMP_DIR/scopes-config.toml"
  mkdir -p "$fake_bin"
  cat > "$fake_bin/curl" <<'CURL'
#!/bin/sh
if [ "${*#*https://api.github.com/user}" != "$*" ]; then
  printf '{"login":"debug-user"}\n200 repo, read:org, manage_billing:copilot\n'
else
  printf '{"report_start_day":"2026-06-01","download_links":[]}\n200\n'
fi
CURL
  chmod +x "$fake_bin/curl"
  cat > "$config" <<'TOML'
[accounts.stil]
label = "buvm-stil"
api_path = "orgs/buvm-stil"
archive_dir = "/unused"
token_from_env = "TEST_COPILOT_TOKEN"
TOML

  local output="" status=0
  capture_command output status env "PATH=$fake_bin:$PATH" "COPILOT_LEADERBOARD_CONFIG=$config" TEST_COPILOT_TOKEN="fake-token" \
    "$BIN" --only stil --update --archive-dir "$TEST_TMP_DIR/scopes-archive" --month 2026-06
  assert_contains "$output" "Token permissions: repo, read:org, manage_billing:copilot" "token scopes are listed by name"

  cat > "$fake_bin/curl" <<'CURL'
#!/bin/sh
if [ "${*#*https://api.github.com/user}" != "$*" ]; then
  printf '{"login":"debug-user"}\n200\n'
else
  printf '{"report_start_day":"2026-06-01","download_links":[]}\n200\n'
fi
CURL
  output="" status=0
  capture_command output status env "PATH=$fake_bin:$PATH" "COPILOT_LEADERBOARD_CONFIG=$config" TEST_COPILOT_TOKEN="fake-token" \
    "$BIN" --only stil --update --archive-dir "$TEST_TMP_DIR/scopes-archive" --month 2026-06
  assert_contains "$output" "Token permissions: (none reported; fine-grained tokens do not expose scopes)" "missing scopes header is reported explicitly"
}

test_403_explains_missing_org_permission() {
  local fake_bin="$TEST_TMP_DIR/403-bin"
  local config="$TEST_TMP_DIR/403-config.toml"
  mkdir -p "$fake_bin"
  cat > "$fake_bin/curl" <<'CURL'
#!/bin/sh
if [ "${*#*https://api.github.com/user}" != "$*" ]; then
  printf '{"login":"debug-user"}\n200 repo\n'
else
  printf '{"message":"Resource not accessible by personal access token"}\n403\n'
fi
CURL
  chmod +x "$fake_bin/curl"
  cat > "$config" <<'TOML'
[accounts.stil]
label = "buvm-stil"
api_path = "orgs/buvm-stil"
archive_dir = "/unused"
token_from_env = "TEST_COPILOT_TOKEN"
TOML

  local output="" status=0
  capture_command output status env "PATH=$fake_bin:$PATH" "COPILOT_LEADERBOARD_CONFIG=$config" TEST_COPILOT_TOKEN="fake-token" \
    "$BIN" --only stil --update --archive-dir "$TEST_TMP_DIR/403-archive" --month 2026-06
  assert_status "1" "$status" "403 metrics response exits 1"
  assert_contains "$output" "Permission needed for GET /orgs/{org}/copilot/metrics/reports/users-28-day/latest" "403 names the endpoint"
  assert_contains "$output" '"View Organization Copilot Metrics"' "403 names the fine-grained permission"
  assert_contains "$output" "https://docs.github.com/en/rest/copilot/copilot-usage-metrics?apiVersion=2026-03-10#get-copilot-organization-users-usage-metrics" "403 links the org section of the docs"
  assert_not_contains "$output" "read:org" "403 does not list classic scopes"
  assert_contains "$output" "https://github.com/settings/personal-access-tokens" "403 links where to fix the token"
  assert_not_contains "$output" "fake-token" "403 diagnostics do not expose the token"
}

test_enterprise_unconfirmed_permissions_lists_requirements() {
  local fake_bin="$TEST_TMP_DIR/enterprise-bin"
  local config="$TEST_TMP_DIR/enterprise-config.toml"
  mkdir -p "$fake_bin"
  cat > "$fake_bin/curl" <<'CURL'
#!/bin/sh
if [ "${*#*https://api.github.com/user}" != "$*" ]; then
  printf '{"login":"debug-user"}\n200\n'
else
  printf '{"report_start_day":"2026-06-01","download_links":[]}\n200\n'
fi
CURL
  chmod +x "$fake_bin/curl"
  cat > "$config" <<'TOML'
[accounts.nine]
label = "nine"
api_path = "enterprises/nine"
archive_dir = "/unused"
token_from_env = "TEST_COPILOT_TOKEN"
TOML

  local output="" status=0
  capture_command output status env "PATH=$fake_bin:$PATH" "COPILOT_LEADERBOARD_CONFIG=$config" TEST_COPILOT_TOKEN="fake-token" \
    "$BIN" --only nine --update --archive-dir "$TEST_TMP_DIR/enterprise-archive" --month 2026-06
  assert_contains "$output" "Unable to confirm permissions from scopes" "fine-grained token gets an explicit requirements block"
  assert_contains "$output" '"View Enterprise Copilot Metrics"' "enterprise fine-grained permission is named"
  assert_not_contains "$output" "manage_billing:copilot" "enterprise does not list classic scopes"
  assert_contains "$output" 'Enabled everywhere' "enterprise policy prerequisite is listed"
}

test_backfill_permission_error_shows_help_without_token() {
  local fake_bin="$TEST_TMP_DIR/backfill-403-bin"
  local config="$TEST_TMP_DIR/backfill-403-config.toml"
  local archive_dir="$TEST_TMP_DIR/backfill-403-archive"
  mkdir -p "$fake_bin" "$archive_dir/archive"
  # Backfill skips days that already have a 1day-meta file; cache all but the
  # first so the stub is exec'd once instead of once per day of the month.
  local day
  for day in {02..30}; do
    : > "$archive_dir/archive/2026-06-$day-1day-meta.json"
  done
  cat > "$fake_bin/curl" <<'CURL'
#!/bin/sh
if [ "${*#*https://api.github.com/user}" != "$*" ]; then
  printf '{"login":"debug-user"}\n200 read:org\n'
else
  echo "curl: (22) The requested URL returned error: 403" >&2
  exit 22
fi
CURL
  chmod +x "$fake_bin/curl"
  cat > "$config" <<'TOML'
[accounts.stil]
label = "buvm-stil"
api_path = "orgs/buvm-stil"
archive_dir = "/unused"
token_from_env = "TEST_COPILOT_TOKEN"
TOML

  local output="" status=0
  capture_command output status env "PATH=$fake_bin:$PATH" "COPILOT_LEADERBOARD_CONFIG=$config" TEST_COPILOT_TOKEN="fake-token" \
    "$BIN" --only stil --backfill --archive-dir "$archive_dir" --month 2026-06
  assert_contains "$output" "2026-06-01 (curl: (22) The requested URL returned error: 403)" "backfill reports the HTTP status per day"
  assert_contains "$output" '"View Organization Copilot Metrics"' "backfill 403 names the permission once"
  assert_not_contains "$output" "fake-token" "backfill diagnostics do not expose the token"
}

test_no_args_exits_nonzero() {
  local output="" status=0
  local config="$TEST_TMP_DIR/no-args-config.toml"
  write_config "$config"
  capture_with_config output status "$config" "$BIN"
  assert_status "1" "$status" "no args exits 1"
  assert_contains "$output" "$config" "no-args help shows config path"
}

test_report_only_generates_markdown() {
  local dir="$TEST_TMP_DIR/basic"
  write_fixture "$dir"
  local output="" status=0
  capture_with_default_config output status "$BIN" --only stil --report-only --archive-dir "$dir" --month 2026-06
  assert_status "0" "$status" "exits 0 with fixture archive"
  assert_contains "$output" "Copilot Leaderboard" "output contains title"
  assert_contains "$output" "buvm-stil" "output contains org label"
  assert_contains "$output" "June 2026" "output contains month name"
}

test_all_users_present_in_table() {
  local dir="$TEST_TMP_DIR/users"
  write_fixture "$dir"
  local output="" status=0
  capture_with_default_config output status "$BIN" --only stil --report-only --archive-dir "$dir" --month 2026-06
  assert_status "0" "$status" "exits 0"
  assert_contains "$output" "alice" "alice in table"
  assert_contains "$output" "bob" "bob in table"
  assert_contains "$output" "charlie" "charlie in table"
  assert_contains "$output" "**All**" "All row present"
}

test_sort_order_most_active_first() {
  local dir="$TEST_TMP_DIR/sort"
  write_fixture "$dir"
  local output="" status=0
  capture_with_default_config output status "$BIN" --only stil --report-only --archive-dir "$dir" --month 2026-06
  assert_status "0" "$status" "exits 0"
  local alice_line bob_line charlie_line
  alice_line=$(echo "$output" | grep -n "alice" | head -1 | cut -d: -f1)
  bob_line=$(echo "$output" | grep -n "bob" | head -1 | cut -d: -f1)
  charlie_line=$(echo "$output" | grep -n "charlie" | head -1 | cut -d: -f1)
  if [[ "$bob_line" -lt "$alice_line" ]]; then
    test_pass "bob (180) appears before alice (170)"
  else
    test_fail "bob (180) should appear before alice (170)"
  fi
  if [[ "$alice_line" -lt "$charlie_line" ]]; then
    test_pass "alice (170) appears before charlie (15)"
  else
    test_fail "alice (170) should appear before charlie (15)"
  fi
}

test_grand_total_correct() {
  local dir="$TEST_TMP_DIR/total"
  write_fixture "$dir"
  local output="" status=0
  capture_with_default_config output status "$BIN" --only stil --report-only --archive-dir "$dir" --month 2026-06 --full
  assert_status "0" "$status" "exits 0"
  assert_contains "$output" "365" "grand total credits 365 present in output"
  assert_contains "$output" "39" "grand total interactions 39 present in output"
}

test_day_columns_present() {
  local dir="$TEST_TMP_DIR/days"
  write_fixture "$dir"
  local output="" status=0
  capture_with_default_config output status "$BIN" --only stil --report-only --archive-dir "$dir" --month 2026-06
  assert_status "0" "$status" "exits 0"
  assert_contains "$output" "Total" "Total column header present"
  assert_not_contains "$output" "Month total" "old Month total heading is absent"
  local header_line
  header_line=$(echo "$output" | grep '^|' | grep 'Total' | head -1 | strip_ansi)
  assert_contains "$header_line" "Total" "Total is the first table column"
  assert_contains "$header_line" "1" "day 1 column in header"
  assert_contains "$header_line" "2" "day 2 column in header"
  assert_contains "$header_line" "3" "day 3 column in header"
  assert_contains "$header_line" "User" "User is the final table column"
}

test_missing_day_shows_empty() {
  local dir="$TEST_TMP_DIR/missing"
  write_fixture "$dir"
  local output="" status=0
  capture_with_default_config output status "$BIN" --only stil --report-only --archive-dir "$dir" --month 2026-06
  assert_status "0" "$status" "exits 0"
  local charlie_line
  charlie_line=$(echo "$output" | grep "charlie" | head -1 | strip_ansi)
  if grep -qE '\|[[:space:]]+\|[[:space:]]+charlie[[:space:]]*\|[[:space:]]*$' < <(echo "$charlie_line"); then
    test_pass "charlie row keeps an empty cell before the final user column"
  else
    test_fail "charlie row should keep an empty cell before the final user column" "$charlie_line"
  fi
}

test_report_file_written() {
  local dir="$TEST_TMP_DIR/file"
  write_fixture "$dir"
  local output="" status=0
  capture_with_default_config output status "$BIN" --only stil --report-only --archive-dir "$dir" --month 2026-06
  assert_status "0" "$status" "exits 0"
  if [[ -f "$dir/2026-06-report.md" ]]; then
    test_pass "2026-06-report.md written to archive dir"
  else
    test_fail "2026-06-report.md not found in archive dir"
  fi
}

test_seat_count_in_footer() {
  local dir="$TEST_TMP_DIR/seats"
  write_fixture "$dir"
  local output="" status=0
  capture_with_default_config output status "$BIN" --only stil --report-only --archive-dir "$dir" --month 2026-06
  assert_status "0" "$status" "exits 0"
  assert_contains "$output" "3 active seats" "seat count in metadata line"
}

test_dry_run_prints_urls_no_fetch() {
  local config="$TEST_TMP_DIR/dry-run-config.toml"
  write_config "$config"
  local output="" status=0
  capture_with_config output status "$config" "$BIN" --only stil --dry-run
  assert_status "0" "$status" "--dry-run exits 0"
  assert_contains "$output" "dry-run" "dry-run label in output"
  assert_contains "$output" "buvm-stil" "org slug in dry-run output"
  assert_contains "$output" "Using config: $config" "dry-run reports config path"
  assert_contains "$output" "Using account: stil" "dry-run reports selected account"
}

test_init_writes_template() {
  local config="$TEST_TMP_DIR/init/copilot-leaderboard.toml"
  local output="" status=0
  capture_command output status "$BIN" --init --config "$config"
  assert_status "0" "$status" "--init exits 0"
  assert_contains "$output" "Wrote $config" "--init reports path"
  assert_contains "$output" "Added example accounts" "--init explains template contents"
  assert_contains "$output" "Edit this file with your own account names" "--init tells user to customize config"
  assert_contains "$output" "copilot-leaderboard --help" "--init suggests checking discovered accounts"
  if [[ -f "$config" ]]; then
    test_pass "config file written"
  else
    test_fail "config file not written"
  fi
  local config_body
  config_body="$(cat "$config")"
  assert_contains "$config_body" "[accounts.account_acme]" "template includes generic example account"
  assert_contains "$config_body" "api_path = \"orgs/acme\"" "template includes org API path example"
  assert_contains "$config_body" "token_from_env" "template includes env example"
}

test_removed_legacy_flags_are_unknown_options() {
  local output="" status=0
  capture_command output status "$BIN" --stil
  assert_status "1" "$status" "--stil is removed"
  assert_contains "$output" "Unknown option: --stil" "--stil reports unknown option"

  output="" status=0
  capture_command output status "$BIN" --nine
  assert_status "1" "$status" "--nine is removed"
  assert_contains "$output" "Unknown option: --nine" "--nine reports unknown option"
}

test_only_unknown_account_fails_with_available_accounts() {
  local config="$TEST_TMP_DIR/unknown-config.toml"
  write_config "$config"
  local output="" status=0
  capture_with_config output status "$config" "$BIN" --only missing
  assert_status "1" "$status" "unknown --only exits 1"
  assert_contains "$output" "Unknown account(s): missing" "unknown account error"
  assert_contains "$output" "Available: nine, stil" "unknown account lists available names"
}

test_missing_config_does_not_use_builtin_accounts() {
  local config="$TEST_TMP_DIR/missing/copilot-leaderboard.toml"
  local output="" status=0
  capture_command output status "$BIN" --config "$config" --help
  assert_status "0" "$status" "missing config help exits 0"
  assert_contains "$output" "Available accounts:" "missing config help shows accounts section"
  assert_contains "$output" "(none)" "missing config has no built-in accounts"
  assert_contains "$output" "copilot-leaderboard --init" "missing config suggests init"
  assert_contains "$output" "$config" "missing config help shows config path"
}

test_missing_config_run_suggests_init() {
  local config="$TEST_TMP_DIR/missing-run/copilot-leaderboard.toml"
  local output="" status=0
  capture_command output status "$BIN" --config "$config" --only stil
  assert_status "1" "$status" "missing config run exits 1"
  assert_contains "$output" "Config not found: $config" "missing config run shows config path"
  assert_contains "$output" "copilot-leaderboard --init" "missing config run suggests init"
}

test_help_uses_live_toml_accounts_only() {
  local config="$TEST_TMP_DIR/nine-only.toml"
  write_nine_only_config "$config"
  local output="" status=0
  capture_with_config output status "$config" "$BIN" --help
  assert_status "0" "$status" "nine-only help exits 0"
  assert_contains "$output" "Available accounts:" "nine-only help shows accounts"
  assert_contains "$output" "nine" "nine-only help includes nine"
  if grep -q "Available accounts:" <<<"$output" && grep -q "stil" <<<"$(grep -A1 "Available accounts:" <<<"$output")"; then
    test_fail "nine-only help should not list removed stil account"
  else
    test_pass "nine-only help does not list removed stil account"
  fi
}

setup_tmpdir
run_tests_parallel "$@"
