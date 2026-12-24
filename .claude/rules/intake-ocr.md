---
paths:
  - "Vocab/Application/OCR*.swift"
  - "Vocab/Application/Intake*.swift"
  - "Vocab/Application/VocabularyIntake.swift"
  - "Vocab/Presentation/TodayIntakeView.swift"
  - "Vocab/Presentation/IntakeCorrectionSection.swift"
  - "Vocab/Infrastructure/TextNormalizer.swift"
  - "VocabTests/Application/OCR*.swift"
  - "VocabTests/Application/Intake*.swift"
  - "VocabTests/Fixtures/**"
  - "script/measure_intake_performance.sh"
---

# Intake, Paste And OCR

- Paste accepts `number-headword-meanings` and `headword<TAB>meanings` lines,
  including meanings starting with fullwidth `（`. Parsed drafts always go
  through the atomic vocabulary registration path; OCR output stays editable
  text and never bypasses human review.
- Printed numbers are transient locators, never identity. Gap diagnostics
  run in input order; a non-increasing number starts a new sequence.
- OCR recognition (`OCRTextRecognizer`) reads each region twice: the
  Korean+English model for Hangul meanings, and the English-only model whose
  Latin tokens replace the mixed model's (it misreads small Latin, e.g. `d`
  as `a`). Lines Vision reads rotated 180° are dropped and re-read with the
  orientation flipped. A page whose pass had inverted lines, a median line
  height under 1.1% of the page, or fewer than 0.6 Latin lines per Hangul
  line is re-read in tiles (2×1, 2×2, 3×2) and merged by vote; a tile drops
  lines cut by its inner edges so fragments never out-vote whole lines. Small
  text is lost by its height relative to the page, not by pixels: the
  2,400 px downsample, `minimumTextHeight` and orientation hints do not
  change recall, and one tiling alone loses lines at its own edges. A picked
  file is read only inside its security scope (the macOS sandbox, #30), and a
  failure says whether the file could not be opened or is not an image;
  never show the paste prompt for an OCR failure. Pure
  merge and plan rules stay testable apart from Vision. Vision and
  downsampling run off the main actor; tiling stops on task cancellation.
- OCR formatting preserves selected page order, infers columns from
  number-token X clusters (4–8 digit numbers), opens a card block at each
  number, repairs `O`/`o` digit misreads, and uses token-height-aware rows. A
  page without numbered rows falls back to `OCRUnnumberedLayout`: a meaning
  pairs with the nearest headword to its left on its line, else the
  left-aligned headword just above; output is `headword<TAB>meanings`. When
  nothing pairs, the error says whether headwords, meanings or the pairing
  are missing.
- `OCRTokenClassifier` strips pronunciation from headwords: bracketed, IPA
  marks or `[` misread as `i`/`l`, keeping multiword, hyphenated and
  repeated-word terms (`hip hop`). A separate unbracketed token right after
  a headword with the same consonant skeleton (≥ 2 consonants) is its
  pronunciation; that rule never applies inside one token. Silent-letter
  transcriptions (`doubt daut`) are left for the reviewer: a looser match
  would cut phrases like `credit card`. A bracketed token with Latin letters
  is never a meaning. English in parentheses that Vision reads as its own
  token (`(stand)`, or a wrapped tail `as B)`; no IPA marks or `:`) joins
  the meaning beside it and is never a headword, but alone it makes no
  meaning.
- OCR keeps evidence beside its text (`OCRRowEvidence`, one per output
  line): per-token Vision confidence, up to 3 `topCandidates` alternatives
  plus readings that lost the tile vote, the mixed pass's differing reading
  of a Latin span, the tile vote share, and where a meaning wrapped. A wrap
  joins without a space only when the previous piece ends in a Hangul
  syllable and the wrapped piece opens with a word from
  `OCRMeaningPieces.wrapSuffixes` (`중요`/`하다` → `중요하다`); every such
  join is listed as "자동 결합" with an undo, other spaces stay.
- Hanja: the Korean model has none and prints junk for them (`명시하다(明示)`
  → `명시하다(명기)`, sometimes with its own `(`), and a gloss breaks exact
  answer matching, so parenthesized hanja are removed with their
  parentheses (user decision). One page-wide `zh-Hant` pass (tiles reuse
  it) finds ideograph runs right after an opening parenthesis. That model
  also reads Hangul as ideographs (`(문제를)` → `（是利号）`), so a run is
  kept only when a `zh-Hant` re-read of its own crop (half a line height
  of margin) returns it again; misread Hangul comes back different or
  empty. Its English stays Latin and is never a run. A Korean
  group (`(` to the first `)`) holding a run's center is removed with the
  space before it, and the space after it when a `wrapSuffixes` word
  follows (`주저(躊躇) 하다` → `주저하다`). Each removal stays in evidence
  and is listed with an undo restoring the hanja. Ordering `zh-Hant` into
  the Korean pass ruins Hangul. Hanja outside parentheses come back as
  plausible Hangul (`明示` → `배치`) that cannot be removed safely, so
  review flags them as unstable readings (below).
- OCR review (`OCRReviewAnalyzer`, pure) lists likely errors with fixes;
  each fix replaces one whole line and applies only while that line is
  unchanged. Evidence is keyed by the line as OCR produced it, so an edited
  line keeps only text checks. Headword: Hangul, digits, and unknown
  spelling (port `OCRSpellChecking`, AppKit impl, cached per word) as one
  item whose fixes are only library headwords or known spellings: Vision's
  alternatives, the other pass and confusable-glyph variants (`rn/m`,
  `cl/d`, `1/l/i`, `0/o`, `h/fl`) are spell-checked first, then near
  library headwords and the checker's guesses (`howing` → `flowing`, never
  `tlowing`). Evidence never questions a known word (`specify` →
  `specity`). Notices: a headword already in the library (meanings merge)
  and a correctly spelled new headword one edit or confusable glyphs from
  a library headword, offering it as a fix. Every item, suspicion or not,
  can be confirmed away ([확인], kept per kind, line text and excerpt until
  the line changes, so one confirmation never hides a sibling item);
  heuristics flag correct text too. Deleting a flagged word removes only a
  whole word, never part of a longer one. Meaning: unstable readings
  (a Hangul word most of Vision's alternative readings disagree with,
  dropping one character still agreeing; about 5% of words on the clean
  reference page, and every junk word from out-of-parenthesis hanja on the
  synthetic page), offering to delete the word; wrap spaces, Latin/digits
  outside brackets, unbalanced parentheses, low confidence, and a meaning
  one syllable from the same headword's existing meaning; `.`/`·` are read
  reliably and never flagged. The library index (`OCRLibraryIndex`:
  deletion keys + glyph skeletons) is rebuilt off the main actor once per
  `vocabStoreRevision`; lookups never scan the library. The review list
  shows every item, located by its headword (never a line number), in one
  list that scrolls in place past five rows; clicking an item selects its
  line in the editor (`IntakeTextView`, an `NSTextView` that scrolls to a
  requested range) and brings the editor on screen; the intake page itself
  scrolls so small windows reach the list and save bar. It only displays
  and applies fixes; it has no source image or row table and never
  registers on its own.
- Correction by Claude (user decisions, #81): the OCR mode exports the text,
  OCR hints and the stored meanings of words it would merge with
  (`IntakeRequestFile`), and applies a result file (`IntakeCorrection`) as
  new text plus aids. A result must account for every current line as a
  row's `source` or in `removed`, else it is refused and nothing changes.
  The app shows each change, note and aid, in paste mode too since both
  modes share the text; only the user saves.
- Aids wait in the draft by normalized headword (`DraftMemoryAid`) and are
  stored in the registration save. One is left out, and shown as such, when
  its meanings differ from the word's merged meanings, or when the quality
  gate rejects it. Intake works the same without a correction.
- The root owns the unsaved intake (`IntakeDraftSession`): it survives page
  changes, not an app restart.
- One cached `PasteAnalysis` per text mutation; the parser streams lines
  without per-line regex.
- Vocabulary payloads never enter repository files, fixtures or evidence.

## Performance Acceptance

Release build, fixture of 10,000 words × ~3 meanings, 200,000 attempts,
10,000 corrections (`script/measure_intake_performance.sh`):

| Operation | Target |
| --- | ---: |
| Automatic judgement + state update | p95 ≤ 50 ms |
| Manual correction recomputation | p95 ≤ 150 ms |
| Retirement / deletion | ≤ 3 s |
| Main-thread block during interaction | none > 100 ms |
| 100-line paste parse / status update | p95 ≤ 10 ms / ≤ 150 ms |

## Pitfalls

- Vision's `usesLanguageCorrection` changes which Hangul glyphs come back
  per OS model: `false` (aea6a01) misreads 머뭇 as 머붓 on the macOS 27
  revision-3 model, `true` reads the reference fixture exactly. Re-check the
  reference image test when the OS changes; never loosen it to pass.
