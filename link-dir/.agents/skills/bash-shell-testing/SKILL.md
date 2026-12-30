---
name: bash-shell-testing
group: shell-bash
summary: "Colocated *.test.sh structure, bin/test + bin/lint templates, colored [PASS]/[FAIL] output."
description: Use when creating or refactoring Bash test files, repository shell test runners, or shell lint runners. Covers colocated `*.test.sh` structure, direct-execution test files, colored `[PASS]` and `[FAIL]` output, and reusable `bin/test` and `bin/lint` templates.
---

# Bash Shell Testing

Use this skill for the test and validation side of Bash projects.

This skill owns:
- `*.test.sh` layout and conventions
- repository `bin/test` runner patterns
- repository `bin/lint` runner patterns
- test helper shape and assertion output

## Template Files

Start from these under `assets/`:
- `script-template.test.sh`: a new sibling test file
- `bin-test-template`: creating or replacing a repo `bin/test`
- `bin-lint-template`: creating or replacing a repo `bin/lint`

For CLI structure, option parsing, color UX or orchestration, also use `fancy-interactive-bash`.

## Core Rules

- Keep tests next to the script they cover: `foo.sh` beside `foo.test.sh`.
- Make every `*.test.sh` executable.
- Test files must be runnable directly, not only through `bash path/to/test`.
- Keep tests non-interactive by default so `bin/test` never blocks.
- Prefer unit tests that source helpers; see "Stubs vs real tools" for what to stub.
- Keep tests small, readable, and deterministic.
- Cover at least one success path and one failure or edge case for each public command or helper.
- For bug fixes, add a regression test first or alongside the fix.

## Assertion Output

- Print colored `[PASS]` markers at the front of successful assertion lines.
- Print colored `[FAIL]` markers at the front of failed assertion lines.
- Failure output must make `expected` and `actual` easy to compare.
- Keep output readable without color when `NO_COLOR` is set.

## `*.test.sh` Shape

Prefer a small in-repo helper such as `bin/lib/bash_test.sh`.

Rules:
- use `#!/usr/bin/env bash`
- use `set -euo pipefail`
- source shared test helpers
- source the script under test when practical; prefer scripts that gate execution with `[[ "${BASH_SOURCE[0]}" == "$0" ]]`
- end with `run_tests "$@"`

## Stubs vs real tools

Stub what is unsafe or unavailable, and run what merely differs.

| The dependency | In tests | Examples |
|---|---|---|
| Needs secrets or network, changes the machine, or depends on what is running | Always stub | `op`, `curl`, `podman`, `launchctl`, `brew` |
| Local and safe on temp files, but its options differ between macOS and GNU | Run the real one | `sed -i`, `base64 -d`/`-D`, `find -maxdepth`/`-depth`, `stat`, `date`, `script` |

For tools whose options differ:

- Detect by behaviour: try the operation on a tiny input and check the result, not `uname` or `--version`.
- Use the tool on `PATH`. Do not switch the script under test to `gsed` because it is installed, or the BSD form is never tested.
- Fail loudly when no known form works.
- Do not stub these tools or replace them with shell functions: a fake only proves what we assumed. Two exceptions, both only while a test still runs the real tool:
  - An extra test may fake one to reach a fallback branch the real tool can't.
  - For speed, repeated calls may use a fake, if one test runs the real tool with the same flags and kind of input.
- Run the tests on every platform you support. macOS locally and Ubuntu in CI each prove only their own tools.

```bash
# in the script: pick the form that actually works
if [[ "$(printf 'YQ==' | base64 -d 2>/dev/null)" == a ]]; then
  BASE64_CMD=(base64 -d)
elif [[ "$(printf 'YQ==' | base64 -D 2>/dev/null)" == a ]]; then
  BASE64_CMD=(base64 -D)
else
  printf 'no supported base64 decode flag\n' >&2
  exit 1
fi
```

```bash
# in the test: no stub, so the platform's own base64 decodes
test_decodes_with_the_real_base64() {
  local output="" status=0
  capture_command output status "$BIN" < <(printf '%s' "$RAW")
  assert_status 0 "$status" "decodes with this platform's base64"
  assert_contains "$output" "<saml2p:AuthnRequest" "real decode produces XML"
}
```

For tools you stub:

- Make the stub strict: fail on unexpected arguments, or record them and assert on them.
- Start simple stubs and overrides with `#!/bin/bash`, not `#!/usr/bin/env bash`: they start much faster (about 5 ms against 22 ms on one Mac). On macOS `/bin/bash` is 3.2, so no `mapfile`, associative arrays or `${var,,}`. A stub that needs newer Bash keeps `env bash`, as do test files and the scripts under test.

```bash
# in the test: a strict fake curl for a script that would otherwise use the network
mkdir -p "$stub_dir"
cat >"$stub_dir/curl" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >>"${CURL_LOG:?}"
case "$*" in
  "-fsS https://api.example.test/items") printf '{"items":[]}\n' ;;
  *) printf 'unexpected curl call: %s\n' "$*" >&2; exit 1 ;;
esac
STUB
chmod +x "$stub_dir/curl"

test_list_calls_the_items_endpoint() {
  local output="" status=0
  capture_command output status env CURL_LOG="$stub_dir/curl.log" PATH="$stub_dir:$PATH" "$BIN" list
  assert_status "0" "$status" "list succeeds"
  assert_eq "-fsS https://api.example.test/items" "$(<"$stub_dir/curl.log")" "curl gets the expected arguments"
}
```

A stub checks what your script sends, not that the real program accepts it, so check new flags against its help or docs.

## Test speed

- Measure first, per file. The cost is often process starts, not sleeps.
- Look for waste, such as tests that run twice.
- Run each distinct command once. Build expensive fixtures once, then copy them.
- Give each test its own writable files, then run them in parallel.
- When the test sources the script, write stubs as shell functions, not files.
- Never wait for real time: make sleeps and poll intervals configurable.
- Keep isolation: git config, `HOME` and host state stay out of reach.
- Compare before and after under the same load, on wall time.

## `bin/test`

`bin/test` should be the standard repository entrypoint for shell tests.

Rules:
- discover all `*.test.sh` files in a stable order
- print one bold colored file header before each file
- keep the heading reproducible so the file can be rerun directly
- execute test files directly rather than with `bash <file>`
- fail clearly when a discovered test file is not executable
- preserve each test file's native output
- exit non-zero if any test file fails
- print an actionable failure summary that lists each failed test file as a direct `bin/test ...` rerun command, similar to RSpec's failed-example rerun hints
- support targeting one or more explicit test files
- support a verbose mode that exposes per-test `RUN` lines when the test helper supports it

## `bin/lint`

`bin/lint` should be the standard repository entrypoint for shell linting.

Rules:
- support linting the full repository or an explicit file subset
- prefer `bin/lint <file> [<file> ...]` when only a few files changed
- run syntax checks consistently
- run `shellcheck` when available
- fail non-zero on lint errors
- keep output reproducible and easy to rerun
- use the same color system as the rest of the Bash UX

## Validation Workflow

Treat linting and tests as part of the Bash contract.

Default workflow:
- run `bin/lint` for changed shell files
- run `bin/test` before finishing
- if a test seems to hang, check for interactive prompts and login-shell startup side effects first
