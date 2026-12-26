---
paths:
  - "Vocab/Application/OCR*.swift"
  - "Vocab/Application/Intake*.swift"
  - "Vocab/Application/VocabularyIntake.swift"
  - "Vocab/Presentation/TodayIntakeView.swift"
  - "Vocab/Presentation/IntakeCorrectionSection.swift"
  - "Vocab/Presentation/IntakeTextView.swift"
  - "Vocab/Infrastructure/TextNormalizer.swift"
  - "VocabTests/Application/OCR*.swift"
  - "VocabTests/Application/Intake*.swift"
  - "VocabTests/Fixtures/**"
  - "script/measure_intake_performance.sh"
---

# Intake, Paste And OCR

Thresholds, merge steps and worked examples live in the doc comments of the
OCR sources; this file holds the contracts and what was tried and rejected.

## Paste And Registration

- Paste accepts `number-headword-meanings` and `headword<TAB>meanings` lines,
  including meanings starting with fullwidth `（`. Parsed drafts always go
  through the atomic vocabulary registration path; OCR output stays editable
  text and never bypasses human review.
- Printed numbers are transient locators, never identity. Gap diagnostics
  run in input order; a non-increasing number starts a new sequence.
- One cached `PasteAnalysis` per text mutation; the parser streams lines
  without per-line regex. 100 lines: parse p95 ≤ 10 ms, status update
  ≤ 150 ms (Release fixture in `learning-policy.md`).
- The root owns the unsaved intake (`IntakeDraftSession`): it survives page
  changes, not an app restart.
- Vocabulary payloads never enter repository files, fixtures or evidence.

## Recognition

- `OCRTextRecognizer` reads each region with the Korean+English model for
  Hangul and the English-only model for Latin. Inverted lines are re-read
  flipped; pages with small or missing lines are re-read in tiles and merged
  by vote, where a line cut by a tile edge never votes.
- Vision and downsampling run off the main actor; tiling stops on task
  cancellation. Pure merge and plan rules stay testable apart from Vision.
- A picked file is read only inside its security scope (the macOS sandbox,
  #30). A failure says whether the file could not be opened or is not an
  image; never show the paste prompt for an OCR failure.
- Formatting preserves selected page order, infers columns from printed
  4–8 digit numbers and falls back to `OCRUnnumberedLayout` without them.
  When nothing pairs, the error says whether headwords, meanings or the
  pairing are missing.
- `OCRTokenClassifier` strips pronunciation but keeps multiword, hyphenated
  and repeated-word terms (`hip hop`). The consonant-skeleton match applies
  only to a separate token, never inside one. Silent-letter transcriptions
  (`doubt daut`) stay for the reviewer: a looser match would cut phrases like
  `credit card`. English in parentheses joins the meaning beside it, is never
  a headword, and alone makes no meaning.
- Two automatic changes stay in `OCRRowEvidence` and are listed with an
  undo: a wrapped word joined without a space (only before a word from
  `OCRMeaningPieces.wrapSuffixes`) and a removed hanja gloss.
- Parenthesized hanja are removed with their parentheses (user decision): the
  Korean model prints junk for them and a gloss breaks exact answer matching.
  A run found by the page-wide `zh-Hant` pass counts only when a re-read of
  its own crop returns it again, since that model also reads Hangul as
  ideographs. Hanja outside parentheses come back as plausible Hangul that
  cannot be removed safely, so review flags them as unstable readings.

## Review

- `OCRReviewAnalyzer` is pure. It only displays and applies fixes, has no
  source image or row table, and never registers on its own. Each fix
  replaces one whole line and applies only while that line is unchanged;
  an edited line loses its OCR evidence and keeps only text checks.
- Headword fixes are only library headwords or known spellings, each
  spell-checked before it is offered (`howing` → `flowing`, never `tlowing`).
  Evidence never questions a known word (`specify` → `specity`).
- Library notices: a headword already stored (meanings merge) and a
  correctly spelled new headword close to a stored one.
- Meaning checks: unstable readings, wrap spaces, Latin or digits outside
  brackets, unbalanced parentheses, low confidence, and a meaning one
  syllable from an existing one. `.`/`·` are read reliably and never
  flagged. Deleting a flagged word removes only a whole word.
- Every item, suspicion or not, can be confirmed away until its line
  changes, because heuristics flag correct text too; one confirmation never
  hides a sibling item.
- The library index is rebuilt off the main actor once per
  `vocabStoreRevision`; lookups never scan the library.
- The review list shows every item, located by its headword (never a line
  number), in one list that scrolls in place past five rows. Clicking an item
  selects its line in the editor and brings the editor on screen.

## Correction By Claude (user decisions, #81)

- The OCR mode exports the text, OCR hints and the stored meanings of words
  it would merge with (`IntakeRequestFile`), and applies a result file
  (`IntakeCorrection`) as new text plus aids. A result must account for every
  current line as a row's `source` or in `removed`, else it is refused and
  nothing changes. The app shows each change, note and aid, in paste mode too
  since both modes share the text; only the user saves.
- Aids wait in the draft by normalized headword (`DraftMemoryAid`) and are
  stored in the registration save. One is left out, and shown as such, when
  its meanings differ from the word's merged meanings, or when the quality
  gate rejects it. Intake works the same without a correction.

## Pitfalls

- Vision's `usesLanguageCorrection` changes which Hangul glyphs come back
  per OS model: `false` (aea6a01) misreads 머뭇 as 머붓 on the macOS 27
  revision-3 model, `true` reads the reference fixture exactly. Re-check the
  reference image test when the OS changes; never loosen it to pass.
- Small text is lost by its height relative to the page, not by pixels: a
  larger downsample, `minimumTextHeight` and orientation hints did not change
  recall, and any single tiling loses lines at its own edges (e24186d).
- Adding `zh-Hant` to the Korean pass ruins Hangul; keep it a separate pass
  (f686a8b).
