---
paths:
  - "Vocab/Domain/**"
  - "Vocab/Application/LearningCoordinator.swift"
  - "Vocab/Application/VocabularyIntake.swift"
  - "Vocab/Application/VocabRecordScrubbing.swift"
  - "Vocab/Application/WordLibrarySearch.swift"
  - "Vocab/Application/VocabLibraryReadModel.swift"
  - "Vocab/Presentation/TestViews.swift"
  - "Vocab/Presentation/FeedbackPanel.swift"
  - "Vocab/Presentation/LibraryViews.swift"
  - "Vocab/Presentation/MasteredView.swift"
  - "Vocab/Presentation/Shared/**"
  - "VocabIOS/Presentation/**"
  - "VocabTests/Domain/**"
  - "VocabTests/Application/LearningCoordinatorTests.swift"
  - "VocabTests/Application/VocabLibraryReadModelTests.swift"
---

# Learning Policy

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
- On both platforms the runner pins `TestActionBar` in the bottom safe-area
  inset, so it never scrolls out of view: 모름/제출 before judgement, then in
  the same place the feedback (result, headword for Korean→English, all
  meanings, a rejected typed answer; `unknown` is an immediate failure) with
  the countdown and 다음. It moves on after `TestAutoAdvancePolicy`'s fixed
  delay (correct 0.8 s, incorrect/unknown 4 s) or at once on Return/다음,
  and has no correction controls. The countdown stops (manual 다음 only)
  under VoiceOver or while the window/scene is inactive; Reduce Motion or
  Low Power Mode shows static text instead of the animated bar. The answer
  review pins its 검토 완료 bar the same way. (User decisions, #51.)
- The answer review changes a judgement by tap only on iOS, so a drag that
  starts on the control scrolls the list and never alters a result: no
  segmented `Picker` or `Button` there. macOS keeps the segmented `Picker`.
  (User decision, #71.)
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
- Intake advice (`IntakeSchedulePolicy`, pure; macOS intake page only,
  never blocks registration): interval = ⌈last intake day's words × 5 ÷
  recent daily questions⌉ (≥ 1 day; questions = words per completed
  session summed over up to 7 days, none stamped after now); the nearest
  target exam day on or after today sets the final intake day at D-21.
  Intake is advised closed only after that day; before it, a recommended
  day past it marks the batch added by then as the last. Backlog: the
  Review sessions that answer every due maintenance check are counted by
  replaying `reviewReservedQuestions` (at most; at least ⌈due ÷ ceiling⌉
  when spare slots fill to the ceiling, shown as a range). It is a backlog
  when the most sessions take more than 2 days at the recent daily
  session pace (more than 20 due without a pace). A backlog shows that
  session range and pushes the recommended day to at least today + those
  days.
  Maintenance intervals and the mastery bar are never relaxed to make room
  for intake: a false mastery retires a word irreversibly before the exam,
  while a strict one costs a check or two (#67). Target exam days live in this
  Mac's defaults (`TargetExamDays`), not SwiftData/CloudKit, because only
  the macOS intake page reads them; past days drop on the next add.
  Inputs come from bounded fetches (`IntakeScheduleReadModel.swift`, kept
  out of the iOS target list).
- Learning cards group by registration day and toggle headword/meanings
  without changing progress. Both card grids are adaptive (min 210 pt,
  16 pt spacing) and carry accessibility labels.
- Review cards (`ReviewCardGrid`, user decisions, #74) ask for recall first:
  meanings start hidden, a tap shows or hides one card's, and "뜻 모두 보기"
  covers all of them. This is display state only (`MeaningRevealState`): it
  never records progress and is not stored. Shown meanings are never
  truncated, the memory aid button appears only beside a shown meaning, and
  cards in one row share the row's height. Priority shows as sections
  (`ReviewPriorityGroup`: 3 and above, 2, 1) and "2일 전 틀림 · 실패 2회"
  in Seoul days, never as badges.

## Shared Presentation

- `Vocab/Presentation/Shared/` compiles into both targets (iOS lists each
  file in the project); macOS and iOS compose its cards, test components and
  display mappings instead of duplicating them. It holds display only.
- Review lists on both platforms come from `ReviewCandidateList`: active,
  nondeleted words with positive priority, by priority, failure checks, then
  oldest presentation. Registration-day grouping is rebuilt per library
  change, never per render.
- Library pages (learning cards, review, 장기정착, 단어장, 학습 기록) never
  `@Query` the library. They render `Sendable` snapshots built by
  `VocabLibraryReadModel` on a fresh background context and reload in
  `task(id:)` on `vocabStoreRevision`, which the root bumps on every save or
  import (`PageReloadPolicy` coalesces bursts). 단어장 and 학습 기록 load in
  pages; an action that needs the live record fetches it by ID on demand.
- iOS tabs mirror the Mac learning section (테스트, 학습 카드, 복습) in name,
  symbol and order; page titles come from the navigation item name.
- A finished test shows a completion summary before closing; the tally is
  display-only and never feeds grading. It also shows how many tests of any
  type were completed that `Asia/Seoul` day (reset at 00:00), derived from
  `completedAt` rather than a stored counter; unfinished tests do not count,
  and a failed count hides the card without blocking completion.
- Each page has exactly one scroll container; put headers and status panels
  inside the List (a Section) or in a safe-area inset, never in a VStack
  above it. Exception (user decision, #49): the macOS intake page scrolls
  as a whole so small windows reach every section, and holds only
  fixed-height inner scroll areas (intake editor, manual-entry table, OCR
  review list past five rows, correction list). Prominent (`borderedProminent`) buttons are text-only on both
  platforms.

## Pitfalls

- 장기정착 (a GroupBox above a long List in a VStack) shifted the whole Mac
  window content, sidebar included, upward; removing `navigationSubtitle`
  did not fix it (bab9067). The cause is unconfirmed, so keep one scroll
  container per page.
- SF Symbols inside prominent buttons took the accent fill color (iOS List
  rows, Mac) and were invisible while enabled (7bb9e2a).
