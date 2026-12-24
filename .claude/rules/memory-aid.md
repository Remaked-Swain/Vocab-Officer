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

Every aid follows these rules, whoever writes it. The prompt's `rules` text
states them for a model; change both together and bump the prompt version.

- Accuracy first: a wrong origin or meaning is worse than none. Uncertain
  content is left out, never written with a disclaimer.
- At most one strategy per word, the first that truly works: well-established
  word parts that lead to the meaning (형태/어원), else a cue in the word's
  spelling or sound (연상 포인트), written `단서 → 뜻`. Cues in order: a
  related word the learner knows, a loanword used in Korean, a fixed phrase,
  a Korean sound close to the real pronunciation. Without one, leave both
  sections out: a scene that only pictures the meaning is useless to someone
  who forgot it (user decision, #80).
- Several meanings that share a core image are linked by it in 한줄 기억.
  Only registered meanings are covered.
- One short example per clearly different meaning, at most three, each
  containing the headword and showing its meaning from context.
- 비교 names one word learners really confuse and the point that separates
  them; otherwise the section is absent. Nothing generic, no filler section.
- Aids support recall: they are read after the learner tries to remember,
  never shown before the meaning.
- Mass writing starts only after the user approves a sample.

## Implementation

- Optional feature: the app must work fully without an API key. The key is
  entered in Settings and stored in Keychain, never in files or logs.
- Requests run off the UI path. Every new aid must pass
  `MemoryAidQualityGate.accept`; a rejection queues a repair prompt naming
  the reason until the deadline, then surfaces a readable Korean error.
  Transient provider errors use the bounded retry schedule in
  `MemoryAidRequestPolicy`.
- The gate checks form, that the two strategies never appear together, that
  an association has a cue before its `→`, and the headword in examples. It
  cannot check facts or whether a cue works: that rests on the prompt, the
  writer and review.
- `MemoryAidQualityGate.parsed` reads stored aids and stays lenient, so aids
  from older rules remain readable.
- Cache entries are keyed by prompt version; bump the version whenever prompt
  or gate semantics change. An older aid is then replaced on the next
  generation and stays visible until that succeeds. #80 kept version 5: the
  aids with 형태/어원 meet its rules, and a bump would have marked them
  outdated too. Its cue-less associations are replaced by a file import.
- There is no manual regeneration: an aid is replaced only because the rules
  or the word's meanings changed, by a file import (#73), or by saving an
  intake whose applied correction carries an aid for the word (#81, see
  `intake-ocr.md`). Both file paths write through `MemoryAidWriter`.
- Retirement scrubs memory-aid caches and emits their tombstones.

## Transfer And Reading (user decisions, #73)

- The Mac writes aids; the iPhone only reads the synced ones
  (`MemoryAidReader`), with no key and no request. Its button on a flip card
  or review card appears only while the meaning is shown.
- `MemoryAidTransfer` (Mac only) exports words without a current aid, review
  words first by review order, and imports finished aids. The request file
  holds only identifier, word, meanings and review priority; never add
  history, dates or device data. Both files stay out of Git.
- An import checks mutation authority, the word and meanings each aid was
  written for and `MemoryAidQualityGate.accept`, reports every skipped aid,
  and saves once. It rewrites a word's aid in place, because a hard delete
  requests a full sync audit.
- `modelRaw` names the writer. A current aid by a non-Gemini writer is used
  as is and never triggers a request.
- `VocabLibraryReadModel` marks `hasMemoryAid` once per page load through
  `MemoryAidIndex`; no per-card fetches. The Mac shows it as static text
  (있음 / 수집 대기 중); the Mac button stays until automatic collection
  replaces it (#75).
