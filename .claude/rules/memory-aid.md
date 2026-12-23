---
paths:
  - "Vocab/Application/MemoryAidService.swift"
  - "Vocab/Presentation/MemoryAidViews.swift"
  - "VocabTests/Application/MemoryAidServiceTests.swift"
---

# Memory Aid

## Content (user decisions, #72)

Every aid follows these rules, whoever writes it. The prompt's `rules` text
states them for a model; change both together and bump the prompt version.

- Accuracy first: a wrong origin or meaning is worse than none. Uncertain
  content is left out, never written with a disclaimer.
- One strategy per word, the first that truly fits: well-established word
  parts that lead to the meaning, else one concrete scene. A Korean sound
  cue only when it is close to the real pronunciation.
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
- The gate checks form, the single strategy and the headword in examples. It
  cannot check facts: accuracy rests on the prompt, the writer and review.
- `MemoryAidQualityGate.parsed` reads stored aids and stays lenient, so aids
  from older rules remain readable.
- Cache entries are keyed by prompt version; bump the version whenever prompt
  or gate semantics change. An older aid is then replaced on the next
  generation and stays visible until that succeeds.
- Retirement scrubs memory-aid caches and emits their tombstones.
