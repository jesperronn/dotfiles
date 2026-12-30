# AGENTS.md — dotfiles

## Verify before done

- Run `bin/lint` then `bin/runtests`; both default to all of `bin/`, pass paths to narrow. GitHub Actions runs both on Ubuntu. Run `bin/gen_skills_readme` after editing a skill.
- Single test file: `bin/runtests bin/<name>.test.sh`; `--verbose` prints per-test `[RUN]`/`[TIME]` lines.

## Commits

- Conventional commits: `feat|fix|chore|docs|test|refactor(scope): subject`.
- One logical change per commit; stage only the files you changed (never `git add -A`).

## Bash test rules

- New/changed script in `bin/` gets a colocated `bin/<name>.test.sh`, `chmod +x`.
- Hermetic: no network, no real host state, no 1Password (`bin/runtests` fails any test file that calls the real `op`). Stub `podman`/`curl` in a dir prepended to `PATH` (pattern: `bin/npmscout.test.sh`).
- Make sleep/wait durations configurable env vars, set to `0` in tests (e.g. `PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0`).
- Define a local `cleanup_test_tmp()` + `trap 'cleanup_test_tmp' EXIT`.
- Target under ~1s per test file; `bin/runtests` runs files in parallel (`--jobs 1` for serial).
- End a slow test file with `run_tests_parallel "$@"`; give each test private writable state in `setup_each_test`.
- assert with `test_pass`/`assert_*` so every assertion prints `[PASS]` — a silent conditional is not a test.
