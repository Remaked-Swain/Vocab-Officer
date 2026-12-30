---
paths:
  - "Vocab/Domain/**"
  - "Vocab/Application/LearningCoordinator.swift"
  - "Vocab/Application/VocabularyIntake.swift"
  - "Vocab/Application/VocabRecordScrubbing.swift"
  - "Vocab/Application/WordLibrarySearch.swift"
  - "Vocab/Presentation/TestViews.swift"
  - "VocabTests/Domain/**"
  - "VocabTests/Application/LearningCoordinatorTests.swift"
  - "script/measure_intake_performance.sh"
---

# Learning Policy

How pages show this policy is in `presentation.md`; intake timing advice is in
`intake-schedule.md`.

## Vocabulary

- `normalizedTerm` is the SOT merge key across nondeleted words. Exact
  duplicates are no-ops; new meanings are unioned. A union merge is not an
  SOT revision: it keeps `word.updatedAt`, the status (장기정착 included) and
  every existing success date, and the new meaning starts with empty
  `successDays` of its own (#57). Deleted words are excluded from
  merge lookup; re-registration creates a new UUID.
- Registration skips drafts with neither headword nor meanings (untouched
  rows of fixed-size intake tables); a draft missing only one of them fails
  with that field's error.
- IDs are app-managed UUIDs (no `@Attribute(.unique)`). `createdAt` is the
  immutable first registration; grouping compares its `Asia/Seoul` day.
- Meaning trackability uses the parenthesis-aware `MeaningTextSplitter`: a
  meaning is trackable only when it splits to exactly one value. Legacy
  combined meanings never earn automatic or corrected credit.

## Sessions

- At most 20 distinct words; candidate-free starts fail with
  `noSessionCandidates` and persist nothing; never index an empty question
  list. Presentation owns the session and its questions as one value.
- Today: today's registrations, else the latest registration day.
- Review: up to 14 active-review candidates, reserved due consolidation
  maintenance (4, raised to ⌈due/2⌉ for a backlog, ceiling 10 so half the
  session stays active), then the preceding registration day as bounded
  re-exposure; leftover slots take more due maintenance (same ceiling)
  before the latest registration day. Mixed keeps its cap of 2. The
  active-review slots come from `ReviewSessionSelectionPolicy` (#64): words
  not presented that Seoul day (top-tier backfill included) before any
  that were; the highest priority tier takes at most 8 of the 14 slots in
  total, one cap shared by both groups (scaled, rounded up, when
  maintenance shrinks the slots), and lower tiers fill the rest by oldest
  presentation; a short tier backfills from the other.
- Mixed: caps of 6 promotion-due, 4 active-review, 2 due maintenance;
  multi-category words count against every cap; broad rotation fills the
  rest (normally at least 8) and capped categories never backfill it. Order by
  lower lifetime exposure, then older presentation. No word repeats on the
  same Seoul day while an eligible unseen word remains; quotas select only at
  the library's current minimum presentation count. Future-dated words are
  excluded.
- Daily targets (`DailyTestTargetPolicy`, user decisions, #91; display only),
  minimum/recommended of Today, Review, Mixed: 5/5, 7/8, 1/1 on a day with
  50 or more new words, else 0/0, 11/12, 2/2. Review is limited to
  max(2, ⌈review candidates ÷ 10⌉) and Mixed takes what the limit cuts.
  The candidates are those at the start of the Seoul day, replayed from
  attempts, so a finished test never moves that day's targets; reaching 50
  new words does, and editing or deleting a word can (user decision, #95).
- Generation uses presentation summaries and cached candidate pools, never
  full attempt-history scans.

## Grading

- English→Korean accepts any one stored meaning or approved alias and tracks
  each core meaning; Korean→English tracks per word. Near typos are never
  auto-correct: the user accepts once or adds an approved answer (Mac only).
- A Korean→English question shows one meaning, fixed at question creation:
  nonblank core meanings (else any nonblank active meaning) in UUID order,
  indexed by a stable hash of session and word IDs, so sessions rotate
  across every meaning without persisted state or attempt scans.
- A test is one unit: answers stay in memory (`PendingSessionAnswer`) until
  the end-of-test review, where every answer (misses first) can be
  corrected, then `completeSession(_:answers:date:)` saves all attempts and
  the completion in one save. Every attempt takes the completion time, so a
  test crossing midnight counts on one Seoul day. A failed save rolls the
  context back so a retry records the edited answers. Closing before
  completion asks first and records no attempt, alias or completion; the
  session start and its presentation exposure stay, so rotation still
  counts the words as shown.
- Multiple choice (`QuestionFormat.multipleChoice`): one correct + three
  seeded-shuffled distractors; questions lacking distractors are dropped;
  attempts store the selected label. Distractors come from the Domain
  `DistractorSelector` over the session's cached candidate pool (O(pool) per
  question): most similar to the answer first (surface form from the Korean
  ending or English suffix, then label length, then meaning count), seeded
  order breaking ties and filling with dissimilar ones; a word sharing any
  normalized meaning (parentheticals ignored) or label with the answer is
  never an option, in either direction. (#58)
- `failureCheck` is historical (+1 per final wrong/unknown, max 3, never
  reduced). `activePriority` is separate (`ReviewPriorityPolicy`, used by
  both the Domain fold and coordinator replay): a final wrong/unknown raises
  it one step (max 3), at most once per Seoul day (a same-day repeat keeps it
  ≥ 1); `failureCheck` never sets it, so a slip on a once-hard word restarts
  low (#63). Two consecutive E→K correct reduce it by one; two consecutive
  correct in both directions also reduce it and reset both streaks. A
  corrected automatic mistake never commits a failure.

## Lifecycle

- Evidence: one success per Seoul date; any mode, direction or format; only
  dates after the latest wrong/unknown count. A correct answer counts when
  answered at or after the latest SOT revision (`word.updatedAt`: a headword
  or meaning edit through `updateWord`, never an intake union merge), but
  only strictly after a legacy mastery boundary (the last pre-migration
  answer).
- `consolidating` (`장기정착`): two eligible dates; one date makes the word
  promotion-due from the next day. Excluded from ordinary rotation;
  maintenance after 7/14/30/45 days (2/3/4/5+ dates). Wrong/unknown returns
  it to `active`.
- `masteredV2` (`암기완료`, terminal): five eligible dates, ≥45-day span,
  ≥30 days between the last two; meaning coverage not required. Legacy
  `mastered` migrates to `consolidating` and is never auto-retired.
- Retirement runs in a background model actor: scrub identifying word,
  meaning, attempt, review and memory-aid content, unlink sessions,
  soft-delete, emit tombstones for every identifying record type, keep only an
  unlinkable daily count. Report delay after 200 ms without blocking UI.
  Bound: `O(W + I + S + M + A)`.

## Performance Acceptance

Release build, fixture of 10,000 words × ~3 meanings, 200,000 attempts,
10,000 corrections (`script/measure_intake_performance.sh`). Paste targets
are in `intake-ocr.md`.

| Operation | Target |
| --- | ---: |
| Automatic judgement + state update | p95 ≤ 50 ms |
| Manual correction recomputation | p95 ≤ 150 ms |
| Retirement / deletion | ≤ 3 s |
| Main-thread block during interaction | none > 100 ms |
