---
paths:
  - "Vocab/Application/MemoryAid*.swift"
  - "Vocab/Application/IntakeCorrection.swift"
  - "Vocab/Presentation/MemoryAid*.swift"
  - "Vocab/Presentation/Shared/MemoryAid*.swift"
  - "VocabIOS/Presentation/VocabIOSMemoryAidViews.swift"
  - "VocabTests/Application/MemoryAid*.swift"
---

# Memory Aid

## Content (user decisions, #72)

Every aid follows these rules, whoever writes it. This file is their only
statement: a change of meaning here bumps `MemoryAidQualityGate.rulesVersion`.

- Accuracy first: a wrong origin or meaning is worse than none. Uncertain
  content is left out, never written with a disclaimer.
- At most one strategy per word, the first that truly works: well-established
  word parts, shown with their meanings, that lead to the word's meaning
  (형태/어원), else a cue in the word's spelling or sound (연상 포인트),
  written `단서 → 뜻`. Cues in order: a related word the learner knows
  (hefty: heave), a loanword used in Korean (prompt: 프롬프터), a fixed phrase
  (foe: friend or foe), a Korean sound close to the real pronunciation.
  Without one, leave both sections out: a scene that only pictures the
  meaning is useless to someone who forgot it (user decision, #80).
- Several meanings that share a core image are linked by it in 한줄 기억.
  Only registered meanings are covered.
- One short, natural exam-level example per clearly different meaning, at
  most three, each containing the headword (as given or regularly inflected)
  and showing its meaning from context. The Korean line translates it.
- 비교 names one word learners really confuse (similar spelling or meaning)
  and the point that separates them; otherwise the section is absent.
  Nothing generic that would also fit another word, no filler section.
- Aids support recall: they are read after the learner tries to remember,
  never shown before the meaning.
- Mass writing starts only after the user approves a sample.

## Output Format

Korean Markdown, headings in this order, separated by one blank line:

```markdown
## 한줄 기억
- (one line linking the word to its meaning)

## 형태/어원 or ## 연상 포인트 (only when a strategy works)
- (one line)

## 예문
- EN: (sentence)
- KO: (translation)

## 비교 (only when it applies)
- (one line)
```

Repeat the EN and KO pair for each further example. Keep every line under 90
characters, plain and readable at a glance: no bold, numbering, code blocks,
ellipses or text outside the sections.

## Implementation

- The app never writes an aid, calls a model or holds an API key (user
  decision, #89). Claude writes aids outside the app, and they enter through
  a file import (#73) or by saving an intake whose applied correction carries
  an aid for the word (#81, see `intake-ocr.md`). Both write through
  `MemoryAidWriter`.
- Optional feature: the app must work fully without any aid.
- Every new aid must pass `MemoryAidQualityGate.accept`. The gate checks
  form, that the two strategies never appear together, that an association
  has a cue before its `→`, and the headword in examples. It cannot check
  facts or whether a cue works: that rests on the writer and review.
- `MemoryAidQualityGate.parsed` reads stored aids and stays lenient, so aids
  from older rules remain readable.
- Aids carry the rules version; bump it whenever content rules or gate
  semantics change. An older aid is then exported for rewriting and stays
  visible until its replacement is saved. #80 kept version 5: the aids with
  형태/어원 meet its rules, and a bump would have marked them outdated too.
  Its cue-less associations are replaced by a file import.
- There is no manual regeneration: an aid is replaced only because the rules
  or the word's meanings changed, by one of the two paths above.
- Retirement scrubs memory-aid caches and emits their tombstones.

## Transfer And Reading (user decisions, #73)

- Aids are stored on the Mac and reach the iPhone by sync; both only read
  them (`MemoryAidReader`), without any request. The iPhone button on a flip
  card or review card appears only while the meaning is shown.
- `MemoryAidTransfer` (Mac only) exports words without a current aid, review
  words first by review order, and imports finished aids. The request file
  holds only identifier, word, meanings and review priority; never add
  history, dates or device data. Both files stay out of Git.
- An import checks mutation authority, the word and meanings each aid was
  written for and `MemoryAidQualityGate.accept`, reports every skipped aid,
  and saves once. It rewrites a word's aid in place, because a hard delete
  requests a full sync audit.
- `modelRaw` names the writer and is shown as stored.
- `VocabLibraryReadModel` marks `hasMemoryAid` once per page load through
  `MemoryAidIndex`; no per-card fetches. The Mac shows it as static text
  (있음 / 없음) beside a button that opens the stored aid (#89).
