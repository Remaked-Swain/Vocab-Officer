---
paths:
  - "Vocab/Presentation/**"
  - "VocabIOS/Presentation/**"
  - "Vocab/Application/VocabLibraryReadModel.swift"
  - "VocabTests/Application/VocabLibraryReadModelTests.swift"
  - "VocabTests/Presentation/**"
---

# Presentation

Read `learning-policy.md` as well when a change touches a test's
answers, grading, session completion or which words a page offers.

## Pages

- Each page has exactly one scroll container; put headers and status panels
  inside the List (a Section) or in a safe-area inset, never in a VStack
  above it. Exception (user decision, #49): the macOS intake page scrolls
  as a whole so small windows reach every section, and holds only
  fixed-height inner scroll areas (intake editor, manual-entry table, OCR
  review list past five rows, correction list).
- Prominent (`borderedProminent`) buttons are text-only on both platforms.
- Library pages (learning cards, review, 장기정착, 단어장, 학습 기록) never
  `@Query` the library. They render `Sendable` snapshots built by
  `VocabLibraryReadModel` on a fresh background context and reload in
  `task(id:)` on `vocabStoreRevision`, which the root bumps on every save or
  import (`PageReloadPolicy` coalesces bursts). 단어장 and 학습 기록 load in
  pages; an action that needs the live record fetches it by ID on demand.
- `Vocab/Presentation/Shared/` compiles into both targets (iOS lists each
  file in the project); macOS and iOS compose its cards, test components and
  display mappings instead of duplicating them. It holds display only.
- iOS tabs mirror the Mac learning section (테스트, 학습 카드, 복습) in name,
  symbol and order; page titles come from the navigation item name.

## Test Runner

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
- A finished test shows a completion summary before closing; the tally is
  display-only and never feeds grading. It also shows the tests completed
  that `Asia/Seoul` day (reset at 00:00) per mode, never as one total, with
  each mode's minimum and recommended count (user decision, #91) as a marked
  bar whose level reads from symbol and text as well as color. Counts derive
  from `completedAt` rather than a stored counter; unfinished tests do not
  count, and a failed count hides the card without blocking completion.
- The test tab shows the same counts and targets before a test starts (user
  request, #93), first on the page with one line per mode; iOS puts them in
  the mode section so the start button stays above the tab bar on an iPhone
  12 mini. They reload per store change and at Seoul midnight.

## Cards

- Learning cards group by registration day and toggle headword/meanings
  without changing progress. Both card grids are adaptive (min 210 pt,
  16 pt spacing) and carry accessibility labels.
- Review lists on both platforms come from `ReviewCandidateList`: active,
  nondeleted words with positive priority, by priority, failure checks, then
  oldest presentation. Registration-day grouping is rebuilt per library
  change, never per render.
- Review cards (`ReviewCardGrid`, user decisions, #74) ask for recall first:
  meanings start hidden, a tap shows or hides one card's, and "뜻 모두 보기"
  covers all of them. This is display state only (`MeaningRevealState`): it
  never records progress and is not stored. Shown meanings are never
  truncated, the memory aid button appears only beside a shown meaning, and
  cards in one row share the row's height. Priority shows as sections
  (`ReviewPriorityGroup`: 3 and above, 2, 1) and "2일 전 틀림 · 실패 2회"
  in Seoul days, never as badges.

## Pitfalls

- 장기정착 (a GroupBox above a long List in a VStack) shifted the whole Mac
  window content, sidebar included, upward; removing `navigationSubtitle`
  did not fix it (bab9067). The cause is unconfirmed, so keep one scroll
  container per page.
- SF Symbols inside prominent buttons took the accent fill color (iOS List
  rows, Mac) and were invisible while enabled (7bb9e2a).
