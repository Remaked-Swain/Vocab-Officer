# Vocab — Claude Code Contract

This file is the only always-loaded rule set. Area rules live in
`.claude/rules/*.md` and load automatically when you touch their paths; read
one explicitly when a change affects its area without touching those paths.

## Product

- macOS + iOS vocabulary trainer, SwiftUI + SwiftData, OS 26+. Bundle
  `com.swainyun.Vocab`; root `/Users/swainyun/Desktop/Project/Vocab`.
- One normalized-headword vocabulary, no daily or loose sets. Intake accepts
  any positive count and merges meanings into the existing SOT.
- Today uses the latest registration day when today has no intake; Review and
  Mixed keep spaced review and fair whole-library rotation.
- Legacy set entities stay persistence-only until a separately verified
  SwiftData and CloudKit migration removes them.
- Layers: Domain (pure, no SwiftUI/SwiftData/CloudKit) ← Application ←
  Data/Infrastructure/Presentation. UI never decides grading, mastery,
  deletion or sync policy. macOS and iOS share business rules.

## Workflow

1. Check `git status --short`; preserve unrelated changes. A change that
   edits files is one work unit, mapped 1:1:1 to an issue, a branch and a
   PR. The branch starts from `develop`, or from another unit's branch when
   it builds on that unit (a stacked PR targeting that branch). Before the
   first edit, register its issue (observed vs expected behavior) or reuse
   the open issue it belongs to, and switch to that issue's branch. Never
   edit on `develop` or `main`, and never split one unit into several
   branches and PRs.
2. Never change what an existing use case does without the user's decision.
   While planning, trace every entry point, automatic behavior, default,
   displayed value and stored result the work touches on both platforms, and
   list each use case it changes, weakens or removes (including one that
   still exists but loses its purpose): before, after, who is affected. Put
   that list to the user as explicit decisions, apart from the general plan,
   before the first edit; approval of a plan that omitted an item does not
   cover it. Record the decisions in the unit's issue. One found during the
   work stops that part until the user decides. If none is affected, say so.
3. Before tests, review the change for time/space complexity, cache lifetime,
   architecture direction, SOLID and readability. Performance and readability
   are acceptance criteria for every change.
4. Verify with the `verify` skill: focused tests only during a stage. Full
   builds need user approval until the stage is complete; `--final` and
   `script/build_and_run.sh --install-verify` are final-stage only.
5. Code, persistence, sync, security, deletion, release and harness changes
   need the `auditor` subagent before commit; use the `audit` skill.
   Questions, inspection and command-only work need no Auditor.
6. When a change alters a recorded policy, update it in the same change.
   A new, changed or removed convention from the user goes through the
   `convention` skill.
7. Commit each logical change separately on the unit's branch, then open
   its PR to the branch it started from, closing its issue.
8. Every reply to the user (chat answers, summaries, questions, next-step
   recaps and buttons) and every issue and PR title and body is written in
   Korean; keep code identifiers, commands, paths and quoted output as they
   are. Commit messages stay in English.

## Where Conventions Live

| Kind | Place | Enforced by |
| --- | --- | --- |
| Area design and contextual code rules | `.claude/rules/<area>.md` (`paths:` scoped) | auto-load + Auditor |
| Objective, pattern-checkable bans | `.claude/lint/swift.rules` (+ `baselines/`) | lint on edit and on `git commit` |
| Product, workflow, Git, privacy | this file | always loaded |
| When any of these may change (fixed rule) | `.claude/rules/harness.md` | auto-load, edit prompt, commit gate |

Rules hold current truth only. A failed approach worth not repeating goes in
its area rule under `## Pitfalls` as one line with the commit hash.

## Git

- Commits: `type(scope): imperative summary` (`feat`, `fix`, `refactor`,
  `docs`, `chore`, `test`); the body states why. Audited commits end with
  `Audit: approved`.
- PR descriptions list changed areas, the improvement achieved (measured
  before/after where possible), its limits and residual risk, the reason
  behind each design decision (including alternatives considered and
  rejected), and the verification run.

## Agents And Tools

- The main session alone edits files. The only subagent is `auditor`, once
  per change; after a rejection continue it with `SendMessage`. Do not use
  Explore, Plan, general-purpose or fork agents for repository work.
- Edit Swift, Xcode and harness files with Edit/Write, never with Python or
  `sed -i` rewrites.
- Hooks: a `.swift` or lint-rule edit runs the lint (failure = blocking
  finding); the auditor's verdict is recorded under `.git/claude-audit/`
  bound to the worktree tree, and `git commit` of gated paths is blocked
  without a matching approval; loaded rule files are logged to
  `.git/claude-metrics/`. Never write under `.git/claude-*` yourself.

## Privacy

Never commit vocabulary payloads, SwiftData/SQLite stores, `.tsv/.csv/.jsonl`
intake files, secrets, signing material, build or test output, Xcode user
state, or absolute local paths in evidence.

## Context Budget

Skip `build-ios/`, `device-build/`, `release-build/`, `test-build/`,
`performance-build/` and result bundles unless diagnosing that output.
