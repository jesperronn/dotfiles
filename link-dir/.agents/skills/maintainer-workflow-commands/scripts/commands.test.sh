#!/usr/bin/env bash
# commands.test.sh — tests for the bin/ command templates; hermetic, uses --dry-run and a scratch project.
# shellcheck disable=SC1090,SC1091
set -euo pipefail

SCRIPT_DIR="$(cd "${BASH_SOURCE[0]%/*}" && pwd -P)"
# Never read the developer's git config: it may sign commits with a real key.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TEMPLATE_DIR=''
source "${BASH_TEST_LIB:-$SCRIPT_DIR/../../../../../bin/lib/bash_test.sh}"
TEST_TMP_DIR="$(mktemp -d)"
cleanup_test_tmp() {
  chmod -R u+w "$TEST_TMP_DIR"
  rm -rf "$TEST_TMP_DIR"
}
trap 'cleanup_test_tmp' EXIT
"$SCRIPT_DIR/bootstrap" --files=setup,dev,test,lint,deps,workflows,troubleshoot,changelog,release \
  --lang=bash,ruby,js,go,java --output="$TEST_TMP_DIR/generated" >/dev/null
BIN_DIR="$TEST_TMP_DIR/generated/bin"

# mk_project NAME FILES...: scratch git repo with a copy of bin/ and the given files.
mk_project() {
  local dir="$TEST_TMP_DIR/$1" f
  shift
  mkdir -p "$dir/bin"
  cp -R "$BIN_DIR/." "$dir/bin/"
  rm -f "$dir/bin/commands.test.sh" # the copy would run itself through bin/test --bash
  for f in "$@"; do
    [[ "$f" != */* ]] || mkdir -p "$dir/${f%/*}"
    : >"$dir/$f"
  done
  git -C "$dir" init -q
  git -C "$dir" add -A
  printf '%s\n' "$dir"
}

run() { # run VAR_OUT VAR_STATUS DIR CMD...
  local out_var="$1" st_var="$2" dir="$3"
  shift 3
  capture_command "$out_var" "$st_var" env -C "$dir" "$@"
}

test_workflows_prints_every_section() {
  local out st dir
  dir="$(mk_project wf)"
  run out st "$dir" bin/workflows
  assert_status 0 "$st" "workflows exits 0"
  local s
  for s in setup dev test lint deps release troubleshoot changelog; do
    assert_contains "$out" "bin/$s" "workflows lists generated $s"
  done
  assert_not_contains "$out" "deploy" "index does not invent a deploy command"
  run out st "$dir" bin/workflows nope
  assert_status 2 "$st" "unknown workflow exits 2"
}

test_test_runs_every_detected_group() {
  local out st dir
  dir="$(mk_project t1 Gemfile spec/a_spec.rb go.mod package.json pom.xml bin/x.sh)"
  run out st "$dir" bin/test --dry-run
  assert_status 0 "$st" "dry run exits 0"
  assert_contains "$out" "+ bundle exec rspec" "ruby runs rspec when spec/ exists"
  assert_contains "$out" "+ go test ./... -count=1 -race" "go runs all packages with race"
  assert_contains "$out" "+ npm run test" "js runs the test script"
  assert_contains "$out" "+ mvn -B test" "java runs maven"
  assert_contains "$out" "skipped: no *.test.sh" "bash group says when it has no tests"
}

test_test_group_flag_and_paths() {
  local out st dir
  dir="$(mk_project t2 Gemfile spec/models/a_spec.rb go.mod internal/x/y_test.go package.json)"
  run out st "$dir" bin/test --dry-run --go
  assert_not_contains "$out" "rspec" "--go skips ruby"
  assert_contains "$out" "go test" "--go runs go"
  run out st "$dir" bin/test --dry-run spec/models/a_spec.rb
  assert_contains "$out" "+ bundle exec rspec spec/models/a_spec.rb" "spec path goes to rspec"
  assert_not_contains "$out" "go test" "spec path does not run go"
  run out st "$dir" bin/test --dry-run internal/x/y_test.go
  assert_contains "$out" "+ go test ./internal/x -count=1 -race" "go file maps to its package"
  run out st "$dir" bin/test --dry-run --bogus
  assert_status 2 "$st" "unknown option exits 2"
  run out st "$dir" bin/test --dry-run nope.txt
  assert_status 2 "$st" "missing path exits 2"
}

test_java_paths_and_language_selection() {
  local out st dir
  dir="$(mk_project java-paths pom.xml src/test/java/a/OneTest.java src/test/java/b/TwoTests.java src/test/java/a/Helper.java package.json other.test.js)"
  run out st "$dir" bin/test --dry-run --java src/test/java
  assert_status 0 "$st" "Java directory is accepted"
  assert_contains "$out" '-Dtest=OneTest\,TwoTests' "Java directory selects test classes recursively"
  assert_not_contains "$out" "Helper" "directory excludes helper classes"
  run out st "$dir" bin/test --dry-run src/test/java
  assert_status 0 "$st" "Java directory is detected without a language flag"
  assert_contains "$out" '-Dtest=OneTest\,TwoTests' "directory detection selects Java classes"
  run out st "$dir" bin/test --dry-run --java other.test.js src/test/java/a/OneTest.java
  assert_not_contains "$out" "npm run test" "language flag filters paths"
  assert_contains "$out" "-Dtest=OneTest" "Java file selects its class"
  mkdir -p "$dir/empty"
  run out st "$dir" bin/test --dry-run --java empty
  assert_status 2 "$st" "empty Java directory is a usage error"
  assert_not_contains "$out" "+ mvn" "empty directory never runs the whole suite"
  rm "$dir/pom.xml"
  : >"$dir/build.gradle"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$dir/gradlew"
  chmod +x "$dir/gradlew"
  run out st "$dir" bin/test --dry-run --java src/test/java
  assert_contains "$out" "+ ./gradlew test --tests OneTest --tests TwoTests" "Java selector prefers Gradle wrapper"
  run out st "$dir" bin/test --dry-run --maven
  assert_status 2 "$st" "build tool names are not language flags"
}

test_test_bash_group_runs_colocated_tests() {
  local out st dir
  dir="$(mk_project t3 bin/tool.sh)"
  printf '#!/usr/bin/env bash\necho ran-tool-test\n' >"$dir/bin/tool.test.sh"
  run out st "$dir" bin/test --bash
  assert_status 0 "$st" "passing bash test exits 0"
  assert_contains "$out" "ran-tool-test" "colocated test ran"
  printf '#!/usr/bin/env bash\nexit 3\n' >"$dir/bin/tool.test.sh"
  run out st "$dir" bin/test --bash bin/tool.test.sh
  assert_status 1 "$st" "failing bash test exits 1"
  assert_contains "$out" "FAIL" "summary names the failure"
}

test_test_missing_tool_exits_9() {
  local out st dir
  dir="$(mk_project t4 go.mod)"
  run out st "$dir" env PATH="/nonexistent" "$(command -v bash)" bin/test --go
  assert_status 9 "$st" "missing go exits 9"
  assert_contains "$out" "MISSING" "summary says MISSING"
}

test_lint_routes_files_and_autofix() {
  local out st dir
  dir="$(mk_project l1 Gemfile a.rb go.mod pkg/b.go package.json biome.json)"
  run out st "$dir" bin/lint --dry-run
  assert_contains "$out" "+ bundle exec rubocop" "ruby uses rubocop"
  assert_contains "$out" "+ go_fmt_check ." "go checks gofmt"
  assert_contains "$out" "+ go vet ./..." "go runs vet"
  assert_contains "$out" "+ npx --no-install biome check ." "js uses biome"
  run out st "$dir" bin/lint --dry-run --autofix a.rb pkg/b.go
  assert_contains "$out" "+ bundle exec rubocop -a a.rb" "autofix passes -a and the file"
  assert_contains "$out" "+ gofmt -w pkg/b.go" "autofix formats the go file"
  assert_contains "$out" "+ go vet ./pkg" "vet gets the package dir"
  assert_not_contains "$out" "biome" "js is not linted for ruby/go paths"
  run out st "$dir" bin/lint --dry-run pkg
  assert_contains "$out" "gofmt -l" "a directory expands to its files"
}

test_lint_bash_scripts_by_shebang() {
  local out st dir
  dir="$(mk_project l2 bin/x.sh)"
  printf '#!/usr/bin/env bash\n' >"$dir/bin/tool"
  git -C "$dir" add -A
  run out st "$dir" bin/lint --dry-run
  assert_contains "$out" "bin/x.sh" "tracked .sh is linted"
  assert_contains "$out" "bin/tool" "extensionless bash script is linted by shebang"
  assert_contains "$out" "shfmt -i 2 -ci -d" "shfmt falls back to -i 2 -ci without .editorconfig"
}

test_setup_installs_by_lockfile() {
  local out st dir
  dir="$(mk_project s1 Gemfile package.json package-lock.json go.mod bin/setup.d/10-x)"
  chmod +x "$dir/bin/setup.d/10-x"
  run out st "$dir" bin/setup --dry-run
  assert_contains "$out" "+ ruby_install" "ruby installs bundle"
  assert_contains "$out" "+ npm ci" "npm ci with a package-lock"
  assert_contains "$out" "+ go mod download" "go downloads modules"
  assert_contains "$out" "+ bin/setup.d/10-x" "setup.d steps run"
  run out st "$dir" env PATH="/nonexistent" "$(command -v bash)" bin/setup --check
  assert_status 9 "$st" "--check with no tools exits 9"
}

test_dev_picks_command() {
  local out st dir
  dir="$(mk_project d1 Gemfile config/application.rb bin/rails)"
  run out st "$dir" bin/dev --dry-run -p 4000
  assert_contains "$out" "+ bin/rails server -p 4000" "rails server with passthrough args"
  run out st "$dir" env DEV_CMD="echo hi" bin/dev --dry-run
  assert_contains "$out" "bash -c" "DEV_CMD wins"
  dir="$(mk_project d2 README.md)"
  run out st "$dir" bin/dev --dry-run
  assert_status 1 "$st" "nothing to start exits 1"
}

test_deps_levels_and_scopes() {
  local out st dir
  dir="$(mk_project p1 Gemfile go.mod pom.xml)"
  run out st "$dir" bin/deps --dry-run --ruby
  assert_contains "$out" "+ ruby_list" "no level lists outdated"
  run out st "$dir" bin/deps --dry-run --patch --ruby
  assert_contains "$out" "+ bundle update --patch" "ruby patch update"
  run out st "$dir" bin/deps --dry-run --patch --go
  assert_contains "$out" "+ go_update -u=patch ./..." "go patch update"
  run out st "$dir" bin/deps --dry-run --major --go
  assert_contains "$out" "skipped: a major version changes the import path" "go major is manual"
  run out st "$dir" bin/deps --dry-run --minor --java
  assert_contains "$out" "+ java_update mvn -DallowMajorUpdates=false" "maven minor excludes major"
  run out st "$dir" bin/deps --dry-run --patch --minor
  assert_status 2 "$st" "two levels exit 2"
  run out st "$dir" bin/deps --dry-run --patch rails
  assert_status 2 "$st" "packages without one scope exit 2"
  run out st "$dir" bin/deps --dry-run --patch --ruby rails
  assert_contains "$out" "bundle update --patch rails" "named package is passed on"
}

test_troubleshoot_never_runs_remote() {
  local out st dir
  dir="$(mk_project r1 README.md)"
  run out st "$dir" env PATH="/nonexistent" "$(command -v bash)" bin/troubleshoot production
  assert_status 0 "$st" "remote target exits 0"
  assert_contains "$out" "empty for now" "remote target stays a placeholder"
  assert_not_contains "$out" "ssh" "placeholder has no remote implementation"
  run out st "$dir" bin/troubleshoot
  assert_status 2 "$st" "missing target exits 2"
}

# commit_at DIR OFFSET SUBJECT [BODY]: commit at 1700000000+OFFSET seconds.
commit_at() {
  local dir="$1" when="$2" subject="$3" body="${4-}"
  GIT_AUTHOR_DATE="$((1700000000 + when)) +0000" GIT_COMMITTER_DATE="$((1700000000 + when)) +0000" \
    git -C "$dir" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$subject${body:+

$body}"
}

FIXTURES="$TEST_TMP_DIR/fixtures"
CHANGELOG="$BIN_DIR/changelog"

# snapshot REPO NAME: keep the history so far as its own repo.
snapshot() { cp -R "$1" "$FIXTURES/$2"; }

# Repos for the changelog tests, built once and then read-only: next, render and
# due only read, and update can write elsewhere with --file.
build_changelog_fixtures() {
  local work="$TEST_TMP_DIR/history"
  mkdir -p "$FIXTURES"

  # Version rules: each snapshot adds one commit to the one before.
  git init -q "$work"
  commit_at "$work" 1000 "chore: init"
  snapshot "$work" chore-only
  commit_at "$work" 1100 "feat(api): add export"
  snapshot "$work" first-feat
  git -C "$work" tag v1.2.3
  commit_at "$work" 1200 "docs: typo"
  snapshot "$work" docs
  commit_at "$work" 1300 "fix: crash"
  snapshot "$work" fix
  commit_at "$work" 1400 "feat: more"
  snapshot "$work" feat
  commit_at "$work" 1500 "refactor: x" "BREAKING CHANGE: api removed"
  snapshot "$work" breaking

  # Histories on top of a v1.0.0 release, for render and update.
  work="$TEST_TMP_DIR/released"
  git init -q "$work"
  commit_at "$work" 0 "chore: init"
  git -C "$work" tag v1.0.0
  snapshot "$work" released-fix
  commit_at "$work" 1000 "feat(api): add export"
  snapshot "$work" released-feat
  commit_at "$work" 1100 "fix: crash"
  commit_at "$work" 1200 "perf!: drop cache"
  snapshot "$work" released-mixed
  work="$FIXTURES/released-fix"
  commit_at "$work" 1000 "fix: crash"

  git init -q "$FIXTURES/quiet-period"
  commit_at "$FIXTURES/quiet-period" 10000 "feat: x"

  chmod -R a-w "$FIXTURES"
}

test_changelog_bumps_from_conventional_commits() {
  local out st case
  # fixture=expected version; "none" means nothing releasable (exit 3).
  for case in chore-only=none first-feat=v0.1.0 docs=none fix=v1.2.4 feat=v1.3.0 breaking=v2.0.0; do
    run out st "$FIXTURES/${case%=*}" "$CHANGELOG" next
    if [[ "${case#*=}" == none ]]; then
      assert_status 3 "$st" "${case%=*}: nothing releasable exits 3"
      assert_contains "$out" "nothing releasable" "${case%=*}: says why"
    else
      assert_eq "${case#*=}" "$out" "${case%=*}: next version"
    fi
  done
}

test_changelog_render_groups_entries() {
  local out st dir="$FIXTURES/released-mixed"
  run out st "$dir" "$CHANGELOG" render
  assert_status 0 "$st" "render exits 0"
  assert_contains "$out" "## v2.0.0" "heading has the next version"
  assert_contains "$out" "### Changed (BREAKING)" "breaking section"
  assert_contains "$out" "### Added" "added section"
  assert_contains "$out" "- **api:** add export (" "scope and description format"
  assert_contains "$out" "### Fixed" "fixed section"
  run out st "$dir" "$CHANGELOG" render --repo "$TEST_TMP_DIR/nope"
  assert_status 1 "$st" "bad repo exits 1"
  run out st "$dir" "$CHANGELOG" bogus
  assert_status 2 "$st" "unknown subcommand exits 2"
}

test_changelog_due_uses_quiet_period() {
  local out st dir="$FIXTURES/quiet-period"
  run out st "$dir" "$CHANGELOG" due --now 1700010600
  assert_status 4 "$st" "inside the grace period exits 4"
  assert_eq "1h50m" "$out" "prints the time left"
  run out st "$dir" "$CHANGELOG" due --now 1700017200
  assert_status 0 "$st" "after the grace period exits 0"
  assert_eq "due" "$out" "prints due"
  run out st "$dir" "$CHANGELOG" due --grace 90m --now 1700010000
  assert_eq "1h30m" "$out" "custom grace"
  run out st "$dir" "$CHANGELOG" due --grace nope
  assert_status 2 "$st" "bad grace exits 2"
}

test_changelog_update_inserts_section() {
  local out st dir="$FIXTURES/released-feat" notes="$TEST_TMP_DIR/inserts.md" file
  printf '# Changelog\n\n## [Unreleased]\n\n- hand written\n\n## [1.0.0] - 2026-01-01\n\n- old\n' >"$notes"
  run out st "$dir" "$CHANGELOG" update --file "$notes" --date 2026-02-03
  assert_status 0 "$st" "update exits 0"
  file="$(<"$notes")"
  assert_contains "$file" "## [1.1.0] - 2026-02-03" "new heading uses Keep a Changelog form"
  assert_contains "$file" "- **api:** add export (" "entry is inserted"
  assert_contains "$file" "- hand written" "Unreleased body stays by default"
  assert_contains "$file" "- old" "older release stays"
  if [[ "$file" == *"[Unreleased]"*"[1.1.0]"*"[1.0.0]"* ]]; then
    test_pass "new section sits between Unreleased and the newest release"
  else
    test_fail "section order" "$file"
  fi
  run out st "$dir" "$CHANGELOG" update --file "$notes" --date 2026-02-03
  assert_status 1 "$st" "second update refuses a duplicate version"
  assert_contains "$out" "already has a section" "says why"
}

test_changelog_update_replace_unreleased_and_create() {
  local out st dir="$TEST_TMP_DIR/default-file" file
  # A writable copy: this one checks that update writes CHANGELOG.md in the repo.
  cp -R "$FIXTURES/released-fix" "$dir"
  chmod -R u+w "$dir"
  printf '# Changelog\n\n## [Unreleased]\n\n- hand written\n\n## [1.0.0] - 2026-01-01\n' >"$dir/CHANGELOG.md"
  run out st "$dir" "$CHANGELOG" update --replace-unreleased --date 2026-02-03
  file="$(cat "$dir/CHANGELOG.md")"
  assert_not_contains "$file" "hand written" "--replace-unreleased drops the body"
  assert_contains "$file" "## [Unreleased]" "...but keeps the heading"
  assert_contains "$file" "## [1.0.1] - 2026-02-03" "patch section added"
  rm "$dir/CHANGELOG.md"
  run out st "$dir" "$CHANGELOG" update --date 2026-02-03
  assert_status 0 "$st" "a missing file is created"
  assert_contains "$(cat "$dir/CHANGELOG.md")" "## [1.0.1] - 2026-02-03" "created file has the section"
  run out st "$dir" "$CHANGELOG" next --file x.md
  assert_status 2 "$st" "--file only applies to update"
}

build_changelog_fixtures
# Tests only write to their own dirs, so they can run side by side.
run_tests_parallel "$@"
