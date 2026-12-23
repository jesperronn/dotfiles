# Agent Instructions (Always-On)

Detail lives in `~/.agents/notes/` — open a linked note only when it applies.

## Orchestration: delegate to subagents by default

- When a task splits into independent units of work, delegate them to subagents instead of doing it all inline.
- Run execution subagents on a cheaper model than the orchestrator; keep the top-tier model for planning, review and judging their output.
- Delegate to a local-model subagent (pi, omp, opencode against a local runtime) only for simple tasks, and only once the connection is tested and working.
- The orchestrator verifies delegated work; never relay a subagent's self-report as fact.

## Git & commits

- Conventional commits: `type(scope): subject`.
- Do not add `Co-authored-by:` trailers.
- Never record test/verification results in commit messages (no "Verified: …", "tests pass", example counts). The message says what changed and why.
- `git diff`/`log`/`show` → always `git --no-pager …` or `GIT_PAGER= git …` to avoid hanging output → `~/.agents/notes/git-pager.md`

## Verification

- Never say "fixed", "all passing", "verified" or "done" without having just run the relevant command and shown its actual output (or a specific excerpt). This applies to subtasks and subagents: require the command output, not a prose claim of success.
- If a fetch, build or test run fails, say so; never cite something you did not actually read or run successfully.
- After finishing a unit of work, check `git status` and commit; do not leave the tree dirty without saying so.
- Use memorable repository commands such as bin/test, bin/lint, and bin/validate.
- If those commands miss a necessary check, extend the appropriate script
  and its tests instead of adding a standalone validation command.
- Keep checks reproducible by maintainers without conversation context.
- After editing files, run checks on the touched paths before calling the change done.

## Linting

- Every project has a `bin/lint` (or equivalent) that takes any number of file/directory paths, supports `--autofix`, and lints the whole project with no args. If it is missing, add a minimal one rather than skipping lint.

## Tooling

- macOS: use `gsed` instead of BSD `sed` when `which gsed` succeeds (BSD sed breaks on `\n` in replacements with `-i`).
- If a sed command fails, edit the file with the file editor instead of retrying sed variations.

## Memory Bank

- Per-project memory lives in `./memory-bank/` (per-project, never global). Read `activeContext.md` + `progress.md` at task start and update them at milestones. Template: `~/.agents/templates/memory-bank/`; details: `~/.agents/notes/memory-bank.md`.

## Gotchas

- Background jobs started in one tool call die before the next → `~/.agents/notes/terminal-background-jobs.md`

