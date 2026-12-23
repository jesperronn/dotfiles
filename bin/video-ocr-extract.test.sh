#!/usr/bin/env bash
# shellcheck disable=SC1091
set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT_UNDER_TEST="$DOTFILES_ROOT/bin/video-ocr-extract"
source "$DOTFILES_ROOT/bin/lib/bash_test.sh"

TEST_TMP_DIR="$(mktemp -d)"
cleanup_test_tmp() {
  rm -rf "$TEST_TMP_DIR"
}
trap 'cleanup_test_tmp' EXIT

STUB_DIR="$TEST_TMP_DIR/bin"
mkdir -p "$STUB_DIR"

cat >"$STUB_DIR/ffmpeg" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "-version" ]]; then
  printf 'ffmpeg version 6.0\n'
  exit 0
fi
printf 'stub ffmpeg invoked\n' >&2
exit 1
STUB

cat >"$STUB_DIR/uv" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then
  printf 'uv 0.1.0\n'
  exit 0
fi
if [[ "$*" == *"import cv2, numpy"* ]]; then
  exit 0
fi
printf 'stub uv invoked\n' >&2
exit 1
STUB

cat >"$STUB_DIR/tesseract" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  --version)
    printf 'tesseract 5.0\n'
    ;;
  --list-langs)
    printf 'List of available languages:\neng\ndan\n'
    ;;
  *)
    printf 'stub tesseract invoked\n' >&2
    exit 1
    ;;
esac
STUB

chmod +x "$STUB_DIR/ffmpeg" "$STUB_DIR/uv" "$STUB_DIR/tesseract"
export PATH="$STUB_DIR:$PATH"

VIDEO_PATH="$TEST_TMP_DIR/input.mp4"
: >"$VIDEO_PATH"
CLI_OUTPUT=""
CLI_STATUS=0
LANG_LINE=""

run_cli() {
  capture_command CLI_OUTPUT CLI_STATUS "$SCRIPT_UNDER_TEST" "$@"
}

run_lang_form() {
  run_cli run "$VIDEO_PATH" --fps 1 "$@"
  assert_status 1 "$CLI_STATUS" "language form reaches processing"
  assert_contains "$CLI_OUTPUT" "stub ffmpeg invoked" "language form reaches ffmpeg"
  LANG_LINE="$(grep '^lang:' <<<"$CLI_OUTPUT" || true)"
}

test_no_subcommand() {
  run_cli
  assert_status 1 "$CLI_STATUS" "no subcommand exits 1"
  assert_contains "$CLI_OUTPUT" "Usage:" "no subcommand shows usage"
}

test_unknown_subcommand() {
  run_cli unknown_cmd
  assert_status 1 "$CLI_STATUS" "unknown subcommand exits 1"
  assert_contains "$CLI_OUTPUT" "Unknown subcommand" "unknown subcommand is reported"
}

test_check_with_stubbed_dependencies() {
  run_cli check
  assert_status 0 "$CLI_STATUS" "check succeeds with stubs"
  assert_contains "$CLI_OUTPUT" "Checking dependencies" "check shows header"
  assert_contains "$CLI_OUTPUT" "ffmpeg" "check mentions ffmpeg"
  assert_contains "$CLI_OUTPUT" "uv" "check mentions uv"
  assert_contains "$CLI_OUTPUT" "tesseract" "check mentions tesseract"
  assert_contains "$CLI_OUTPUT" "cv2/numpy" "check mentions Python dependencies"
}

test_run_requires_video() {
  run_cli run
  assert_status 1 "$CLI_STATUS" "run without video exits 1"
  assert_contains "$CLI_OUTPUT" "Usage:" "run without video shows usage"
}

test_missing_video() {
  run_cli run "$TEST_TMP_DIR/missing.mp4"
  assert_status 1 "$CLI_STATUS" "missing video exits 1"
  assert_contains "$CLI_OUTPUT" "Video not found" "missing video is reported"
}

test_unknown_option() {
  run_cli run "$VIDEO_PATH" --unknown-flag value
  assert_status 1 "$CLI_STATUS" "unknown option exits 1"
  assert_contains "$CLI_OUTPUT" "Unknown option" "unknown option is reported"
}

test_valid_flags_reach_processing() {
  run_cli run "$VIDEO_PATH" --fps 10 --start 00:00:01 --end 00:00:05
  assert_status 1 "$CLI_STATUS" "valid flags reach the stubbed pipeline"
  assert_contains "$CLI_OUTPUT" "stub ffmpeg invoked" "valid flags reach ffmpeg"
  assert_not_contains "$CLI_OUTPUT" "Unknown option" "valid flags are accepted"
}

test_threshold_flags_reach_processing() {
  run_cli run "$VIDEO_PATH" --diff-threshold 20.5 --similarity-threshold 0.95
  assert_status 1 "$CLI_STATUS" "threshold flags reach the stubbed pipeline"
  assert_contains "$CLI_OUTPUT" "stub ffmpeg invoked" "threshold flags reach ffmpeg"
  assert_not_contains "$CLI_OUTPUT" "Unknown option" "threshold flags are accepted"
}

test_run_help_lists_languages() {
  run_cli run --help
  assert_status 0 "$CLI_STATUS" "run help exits 0"
  assert_contains "$CLI_OUTPUT" "Available tesseract languages" "run help lists languages"
}

test_lang_forms() {
  run_lang_form --lang eng --lang dan
  local repeat="$LANG_LINE"
  run_lang_form --lang eng,dan
  assert_eq "$repeat" "$LANG_LINE" "comma-separated languages match repeatable flags"
  run_lang_form --lang eng+dan
  assert_eq "$repeat" "$LANG_LINE" "plus-separated languages match repeatable flags"
}

test_missing_language() {
  run_cli run "$VIDEO_PATH" --lang zz_not_a_real_lang
  assert_status 1 "$CLI_STATUS" "missing language exits 1"
  assert_contains "$CLI_OUTPUT" "language data not installed" "missing language is reported"
  assert_not_contains "$CLI_OUTPUT" "stub ffmpeg invoked" "missing language stops before processing"
}

run_tests "$@"
