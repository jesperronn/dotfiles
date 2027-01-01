---
name: concise-docs
summary: "Organize and tighten project docs, standalone documents and CLI help through progressive disclosure and single-sourcing."
description: Use when shortening, restructuring or splitting documentation, editing a standalone document, improving README navigation, tightening CLI help or eliminating duplicated facts.
---

# Concise docs

Make documentation easy to navigate without losing detail.

- **Progressive disclosure.** Start with what readers need most. Put
  deeper guidance in focused sections or linked documents.
- **Single source of truth.** Give each fact one authoritative home.
  Keep brief summaries or deliberate repetition where readers need them.

## Procedure

1. **Survey first.** Read every document in scope in full. Record line
   counts and identify readers, tasks, conventions and authoritative
   sources. Look for duplication, gaps and hard-to-find information.
   Resolve conflicting instructions before editing.
2. **Choose the scope.** For a [standalone document](references/standalone.md),
   work entirely within its sections. For project docs, follow existing
   conventions. Read the [CLI guide](references/cli.md) for CLI work.
   Only after this review, if the docs already meet the reader's needs,
   both principles and the user's request, explain why and stop.
3. **Organize by concern.** Keep the README as the project entry point.
   Split independent topics when readers benefit from separate guides.
   Prefer existing documents and avoid unnecessary nesting. See the
   [example layout](references/layout.md) for when to split or combine.
4. **Pick one home per fact.** Prefer generated or tested project sources
   closest to the code. Keep rationale in design docs. Link to details
   from the tasks that need them.
5. **Audit before cutting.** Map each moved, consolidated or removed fact
   to its destination in a scratch or PR table. For obsolete project facts,
   record evidence instead. No row, no deletion.
6. **Lead with the task.** Default README order is overview, install,
   setup, first run, usage, updates, troubleshooting, further reading
   and license. Skip sections that do not apply.
   - Prefer one example per distinct task and tables for comparisons or lookup.
   - Cut redundant explanations. Preserve warnings, exceptions and intent.
   - Keep changelogs focused on changes and maintainer guidance on
     non-obvious requirements.
7. **Verify.** Check changed claims against their sources and run relevant
   existing checks. Add a test only when a likely, costly failure can
   be caught by exercising a documented example. For instance, run the
   quick start in isolation and check that it produces the expected result.

## Before finishing

- [ ] Every audit row accounts for the original information.
- [ ] Readers can reach each specialized topic from an entry point.
- [ ] Links and anchors resolve, including inbound links to moved sections.
- [ ] Report before/after line counts for each touched doc and any verification gaps.
