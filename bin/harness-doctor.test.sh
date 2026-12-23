#!/usr/bin/env bash
# shellcheck disable=SC1091

set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="$DOTFILES_ROOT/bin/harness-doctor"
source "$DOTFILES_ROOT/bin/lib/bash_test.sh"

TMP="$(mktemp -d)"
cleanup_test_tmp() { rm -rf "$TMP"; }
trap 'cleanup_test_tmp' EXIT

export HOME="$TMP/home" PATH="$TMP/stub:$PATH" HD_LINK_ROOT="$TMP/link-file"
mkdir -p "$TMP/stub" "$HOME/.pi/agent" "$HOME/.config/opencode" "$HOME/.hermes"
cat >"$TMP/stub/curl" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == *:8000/* ]] || exit 7
echo '{"data":[{"id":"new","context_length":123},{"id":"kept"},{"id":"text-embed"}]}'
STUB
chmod +x "$TMP/stub/curl"

PI="$HOME/.pi/agent/models.json"
OC="$HOME/.config/opencode/opencode.jsonc"
HM="$HOME/.hermes/config.yaml"
cat >"$PI" <<'JSON'
{"providers":{
  "omlx":{"baseUrl":"http://127.0.0.1:8000/v1","models":[{"id":"kept","contextWindow":9},{"id":"gone"}]},
  "down":{"baseUrl":"http://127.0.0.1:1234/v1","models":[{"id":"stays"}]}
}}
JSON
cat >"$OC" <<'JSON'
{
  // top comment
  "provider": {
    "omlx": {
      "options": { "baseURL": "http://127.0.0.1:8000/v1" },
      "models": {
        // why kept
        "kept": { "name": "Kept" },
        "gone": { "name": "Gone" },
      }
    }
  }
}
JSON
cat >"$HM" <<'YAML'
providers:
  omlx:
    base_url: http://127.0.0.1:8000/v1
    models:
      - gone
    name: oMLX
other: 1
YAML

# run <args...> → sets OUT and STATUS
run() {
  STATUS=0
  OUT="$("$TOOL" "$@" 2>&1)" || STATUS=$?
}
has() {
  if [[ "$2" == *"$3"* ]]; then test_pass "$1"; else test_fail "$1: missing '$3' in: $2"; fi
}
lacks() {
  if [[ "$2" != *"$3"* ]]; then test_pass "$1"; else test_fail "$1: unexpected '$3' in: $2"; fi
}
status_is() {
  if [[ "$STATUS" == "$2" ]]; then test_pass "$1"; else test_fail "$1: status $STATUS, want $2: $OUT"; fi
}

run
status_is "no args exits 0" 0
has "no args shows usage" "$OUT" "Usage:"
has "usage ends with next step" "$OUT" "Next step:"

run list
has "list shows home-relative paths" "$OUT" " ~/.pi/agent/models.json"

run --bogus
status_is "unknown argument exits 2" 2

run --only nope check
status_is "unknown harness exits 2" 2

before="$(cat "$PI")"
run check
status_is "check reports drift with 1" 1
has "check shows addition" "$OUT" "omlx: new"
has "check shows removal" "$OUT" "omlx: gone"
has "check suggests fix" "$OUT" "harness-doctor --fix"
if [[ "$(cat "$PI")" == "$before" ]]; then test_pass "check writes nothing"; else test_fail "check modified pi"; fi

run --fix
status_is "fix exits 0" 0
pi="$(cat "$PI")" oc="$(cat "$OC")" hm="$(cat "$HM")"
has "pi keeps metadata" "$pi" '"contextWindow": 9'
has "pi adds model" "$pi" '"new"'
has "pi records context window" "$pi" '"contextWindow": 123'
lacks "pi drops model" "$pi" '"gone"'
has "unreachable provider untouched" "$pi" '"stays"'
lacks "embedding models skipped" "$pi" 'text-embed'
has "opencode keeps top comment" "$oc" '// top comment'
has "opencode keeps model comment" "$oc" '// why kept'
has "opencode adds model" "$oc" '"new"'
lacks "opencode drops model" "$oc" '"gone"'
has "hermes adds model" "$hm" '- new'
lacks "hermes drops model" "$hm" '- gone'
has "hermes keeps the rest" "$hm" 'other: 1'

run check
status_is "second check is clean" 0

mkdir -p "$HD_LINK_ROOT/.pi/agent"
cp "$PI" "$HD_LINK_ROOT/.pi/agent/models.json"
run check
status_is "unlinked config exits 1" 1
has "unlinked config is reported" "$OUT" "no longer linked"

printf '%s\n' '{"providers":{"omlx":{"baseUrl":"http://127.0.0.1:8000/v1","models":[]}}}' >"$HD_LINK_ROOT/.pi/agent/models.json"
ln -sf "$HD_LINK_ROOT/.pi/agent/models.json" "$PI"
run --fix --only pi
status_is "fix through a symlink exits 0" 0
if [[ -L "$PI" ]]; then test_pass "symlink survives fix"; else test_fail "symlink replaced"; fi
if compgen -G "$HD_LINK_ROOT/.pi/agent/*.bak.*" >/dev/null; then test_fail "backup written into link-file"; else test_pass "no backup in link-file"; fi
