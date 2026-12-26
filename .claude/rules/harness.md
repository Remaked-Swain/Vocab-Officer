---
paths:
  - "CLAUDE.md"
  - ".claude/**"
---

# Changing The Harness

This is the fixed rule: it decides how every other harness rule changes
(`CLAUDE.md`, `.claude/rules/`, lint, hooks, skills, agents, settings). Where
a rule goes is the `convention` skill's job; whether it may change is decided
here.

## When A Change Is Allowed

- **Add** a rule only for a user decision, or for a problem that happened
  twice; cite both occurrences (commit, issue or audit verdict). Something
  that might go wrong is not a reason. Recording a policy or a failed
  approach (`## Pitfalls`) as part of the change that made it is not adding a
  rule.
- **Change the meaning of a rule, weaken or remove it** only with evidence
  and the user's approval of that item. Evidence is a user decision, a rule
  the code or lint now states, or measurement: usage from
  `.git/claude-metrics/` and verdicts from `.git/claude-audit/`, over at
  least 4 weeks or 20 sessions. Rarely loaded is not unused: compare with
  how often its area was worked on.
- **Rewording, moving or shortening without a change of meaning** needs only
  the Auditor, who compares old and new text for anything lost.
- Hooks, lint, permissions and the Auditor's duties count as rules: loosening
  a check is weakening a rule, even when the text stays the same.

## How

- Prefer enforcement to prose: what a machine can check goes to lint or a
  hook, and its prose is removed.
- One place per rule. Text that the code or its comments already state does
  not belong in a rule.
- The self-test limits the size of `CLAUDE.md` and of each rule file. At the
  limit, shorten or split by the paths that need it; raising a limit is a
  change of meaning.
- A change made for efficiency reports before and after, for example the
  logged sessions replayed against both rule sets.

## This File

- Only an explicit user instruction to change this file changes it, never an
  agent's proposal, an Auditor finding or a general cleanup request.
- It changes in its own issue and PR, holding only harness files. Editing it
  asks the user, and the commit gate rejects it beside other files. Weakening
  either protection counts as changing this file.
- These protections stop accidents, not every route; the user's merge of the
  PR is the final approval.
