import XCTest
@testable import Vocab

final class OCRReviewAnalyzerTests: XCTestCase {
    // MARK: Headword

    func testDigitInHeadwordSuggestsTheLetterReadingAndAppliesToThatLineOnly() throws {
        let text = "0001-m0del-모형\n0002-adopt-채택하다"
        let item = try XCTUnwrap(analyze(text).first { $0.kind == .confusableGlyphs })

        XCTAssertEqual(item.lineNumber, 1)
        XCTAssertEqual(item.term, "m0del")
        XCTAssertEqual(item.field, .headword)
        XCTAssertEqual(item.fixes.first?.label, "model")
        let fixed = try XCTUnwrap(OCRReviewAnalyzer.applying(try XCTUnwrap(item.fixes.first), of: item, to: text))
        XCTAssertEqual(fixed, "0001-model-모형\n0002-adopt-채택하다")
    }

    func testLineRangeLocatesTheItemLineUntilItIsEdited() throws {
        let text = "0001-adopt-채택하다\n0002-m0del-모형\n0003-issue-문제"
        let item = try XCTUnwrap(analyze(text).first { $0.kind == .confusableGlyphs })

        let range = try XCTUnwrap(OCRReviewAnalyzer.lineRange(of: item, in: text))

        XCTAssertEqual((text as NSString).substring(with: range), "0002-m0del-모형")
        XCTAssertNil(OCRReviewAnalyzer.lineRange(of: item, in: "0001-adopt-채택하다\n0002-model-모형"))
        XCTAssertNil(OCRReviewAnalyzer.lineRange(of: item, in: "0001-adopt-채택하다"))
    }

    func testLineRangeLocatesLinesOfCarriageReturnText() throws {
        let text = "0001-adopt-채택하다\r\n0002-m0del-모형\r\n"
        let item = try XCTUnwrap(analyze(text).first { $0.kind == .confusableGlyphs })

        let range = try XCTUnwrap(OCRReviewAnalyzer.lineRange(of: item, in: text))

        XCTAssertTrue((text as NSString).substring(with: range).hasPrefix("0002-m0del-모형"))
    }

    func testFixIsRefusedOnceItsLineWasEdited() throws {
        let item = try XCTUnwrap(analyze("0001-m0del-모형").first { $0.kind == .confusableGlyphs })

        XCTAssertNil(OCRReviewAnalyzer.applying(try XCTUnwrap(item.fixes.first), of: item, to: "0001-mOdel-모형"))
    }

    func testMisspelledHeadwordIsOfferedOnlyKnownSpellingsAsOneItem() throws {
        let line = "0001-howing-흐르는"
        let evidence = row(
            term: "howing",
            termEvidence: OCRTokenEvidence(confidence: 0.3, alternatives: ["tlowing"], otherPassReading: "bowinq", voteShare: 0.5),
            pieces: [piece("흐르는")]
        )
        let spelling: [String: OCRSpellingVerdict] = [
            "howing": .init(isKnown: false, guesses: ["showing"]),
            "tlowing": .init(isKnown: false, guesses: []),
            "bowinq": .init(isKnown: false, guesses: []),
            "flowing": .init(isKnown: true, guesses: [])
        ]

        let items = analyze(line, evidence: [line: evidence], spelling: spelling)

        XCTAssertEqual(items.filter { $0.field == .headword }.map(\.kind), [.unknownSpelling])
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.fixes.map(\.label), ["flowing", "showing"])
        XCTAssertTrue(item.reason.contains("30%"))
    }

    func testReadingCandidatesAreCollectedOnlyForMisspelledHeadwords() {
        let line = "0001-howing-흐르는"
        let evidence = row(
            term: "howing",
            termEvidence: OCRTokenEvidence(confidence: 0.3, alternatives: ["tlowing"], otherPassReading: nil, voteShare: nil),
            pieces: [piece("흐르는")]
        )
        let text = line + "\n0002-specify-명시하다"
        let context = OCRReviewContext(
            evidenceByLine: [line: evidence],
            library: .empty,
            spelling: ["howing": .init(isKnown: false, guesses: []), "specify": .init(isKnown: true, guesses: [])]
        )

        let candidates = OCRReviewAnalyzer.readingCandidates(in: text, context: context)

        XCTAssertEqual(candidates.first, "tlowing")
        XCTAssertTrue(candidates.contains("flowing"))
        XCTAssertFalse(candidates.contains { $0.hasPrefix("spec") })
    }

    func testKnownWordIsNotQuestionedByItsMisreadAlternatives() {
        let line = "0001-specify-명시하다"
        let evidence = row(
            term: "specify",
            termEvidence: OCRTokenEvidence(confidence: 0.3, alternatives: ["specity"], otherPassReading: "specity", voteShare: 0.5),
            pieces: [piece("명시하다")]
        )
        let library = OCRLibraryIndex(entries: [.init(term: "specify", meanings: ["명시하다"])])

        XCTAssertEqual(analyze(line, evidence: [line: evidence], spelling: ["specify": .init(isKnown: true, guesses: [])]), [])
        XCTAssertEqual(
            analyze(line, evidence: [line: evidence], library: library, spelling: ["specify": .init(isKnown: false, guesses: [])]).map(\.kind),
            [.existingWord]
        )
    }

    func testEditedLineLosesItsEvidenceButKeepsTextChecks() throws {
        let evidence = row(
            term: "ditch",
            termEvidence: OCRTokenEvidence(confidence: 0.3, alternatives: [], otherPassReading: "aitch", voteShare: nil),
            pieces: [piece("도랑")]
        )

        let items = analyze(
            "0001-ditch-도랑, 개천",
            evidence: ["0001-ditch-도랑": evidence],
            spelling: ["ditch": .init(isKnown: false, guesses: [])]
        )

        let spelling = try XCTUnwrap(items.first { $0.kind == .unknownSpelling })
        XCTAssertEqual(spelling.reason, "사전에 없는 철자입니다.", "the confidence came from evidence the edit dropped")
        XCTAssertFalse(items.contains { $0.kind == .lowConfidence })
    }

    func testUnknownSpellingSuggestsConfusableLibraryHeadwordWithoutASeparateMergeNote() {
        let library = OCRLibraryIndex(entries: [.init(term: "model", meanings: ["모형"])])
        let items = analyze(
            "rnodel\t모형",
            library: library,
            spelling: ["rnodel": OCRSpellingVerdict(isKnown: false, guesses: ["morel"])]
        )

        let spelling = items.first { $0.kind == .unknownSpelling }
        XCTAssertEqual(spelling?.fixes.map(\.label), ["model", "morel"])
        XCTAssertEqual(spelling?.isSuspicion, true)
        XCTAssertFalse(items.contains { $0.kind == .newWordNearExisting })
    }

    func testCorrectlySpelledNewWordNearAnExistingOneIsADismissibleNoticeOfferingIt() {
        let library = OCRLibraryIndex(entries: [.init(term: "word", meanings: ["단어"])])

        let merge = analyze("ward\t병동", library: library, spelling: ["ward": .init(isKnown: true, guesses: [])])
            .first { $0.kind == .newWordNearExisting }

        XCTAssertEqual(merge?.isSuspicion, false)
        XCTAssertEqual(merge?.fixes.map(\.replacementLine), ["word\t병동"])
    }

    func testExistingHeadwordIsADismissibleMergeNoticeAndNewKnownWordRaisesNothing() {
        let library = OCRLibraryIndex(entries: [.init(term: "model", meanings: ["모형"])])

        let items = analyze("model\t모형", library: library, spelling: ["model": .init(isKnown: true, guesses: [])])

        XCTAssertEqual(items.map(\.kind), [.existingWord])
        XCTAssertEqual(items.first?.isSuspicion, false)
        XCTAssertEqual(analyze("adopt\t채택하다", spelling: ["adopt": .init(isKnown: true, guesses: [])]), [])
    }

    func testHangulInHeadwordIsFlagged() {
        // The paste parser accepts any letters before a tab.
        XCTAssertTrue(analyze("ad옵t\t채택하다").contains { $0.kind == .hangulInHeadword })
    }

    // MARK: Meaning

    func testAutomaticWrapJoinIsListedWithAnUndo() throws {
        let line = "0001-issue-일, 문제, 중요하다, 물질"
        let evidence = row(term: "issue", pieces: [piece("일, 문제, 중요"), piece("하다, 물질", wraps: true)])

        let item = try XCTUnwrap(analyze(line, evidence: [line: evidence]).first { $0.kind == .autoJoinedWrap })

        XCTAssertFalse(item.isSuspicion)
        XCTAssertEqual(item.excerpt, "중요하다")
        let undo = try XCTUnwrap(item.fixes.first)
        XCTAssertEqual(OCRReviewAnalyzer.applying(undo, of: item, to: line), "0001-issue-일, 문제, 중요 하다, 물질")
    }

    func testRemovedHanjaIsListedAsAnAutomaticChangeWithAnUndo() throws {
        let line = "0001-specify-명시하다, 지정하다"
        let removal = OCRRemovedHanja(preceding: "명시하다", hanja: "明示")
        var evidence = OCRTokenEvidence.none
        evidence.removedHanja = [removal]
        let rowEvidence = OCRRowEvidence(
            term: "specify",
            termEvidence: evidence,
            meaningPieces: [OCRMeaningPiece(text: "명시하다, 지정하다", startsNewLine: false, evidence: evidence)]
        )

        let item = try XCTUnwrap(analyze(line, evidence: [line: rowEvidence]).first { $0.kind == .removedHanja })

        XCTAssertTrue(item.isAutomaticChange)
        let undo = try XCTUnwrap(item.fixes.first)
        XCTAssertEqual(OCRReviewAnalyzer.applying(undo, of: item, to: line), "0001-specify-명시하다(明示), 지정하다")
    }

    func testWordEveryOtherReadingChangesIsFlaggedWithARemovalFix() throws {
        let line = "0001-specify-명시하다 배치, 지정하다"
        var evidence = OCRTokenEvidence.none
        evidence.alternatives = ["명시하다 배지, 지정하다", "명시하다 배기, 지정하다"]
        let rowEvidence = OCRRowEvidence(
            term: "specify",
            termEvidence: .none,
            meaningPieces: [OCRMeaningPiece(text: "명시하다 배치, 지정하다", startsNewLine: false, evidence: evidence)]
        )

        let items = analyze(line, evidence: [line: rowEvidence]).filter { $0.kind == .unstableReading }

        XCTAssertEqual(items.map(\.excerpt), ["배치"], "words every reading repeats stay quiet")
        XCTAssertTrue(analyze(
            "handle\t다루다",
            evidence: ["handle\t다루다": OCRRowEvidence(
                term: "handle",
                termEvidence: .none,
                meaningPieces: [OCRMeaningPiece(
                    text: "다루다",
                    startsNewLine: false,
                    evidence: OCRTokenEvidence(confidence: 0.5, alternatives: ["다루", "다다", "요합하다"], otherPassReading: nil, voteShare: nil)
                )]
            )]
        ).isEmpty, "readings that only drop a character agree")
        let item = try XCTUnwrap(items.first)
        XCTAssertTrue(item.isSuspicion)
        XCTAssertEqual(OCRReviewAnalyzer.applying(try XCTUnwrap(item.fixes.first), of: item, to: line), "0001-specify-명시하다, 지정하다")
    }

    func testRemovingAWordDropsAWholeItemWithItsComma() {
        XCTAssertEqual(OCRReviewAnalyzer.removingWord("뭣", from: "뭣, 발행하다"), "발행하다")
        XCTAssertEqual(OCRReviewAnalyzer.removingWord("매해", from: "토론 매해 논쟁"), "토론 논쟁")
        XCTAssertNil(OCRReviewAnalyzer.removingWord("없음", from: "토론"))
    }

    func testRemovingAWordNeverCutsALongerWord() {
        XCTAssertEqual(OCRReviewAnalyzer.removingWord("배치", from: "명시 배치하다 배치"), "명시 배치하다")
        XCTAssertNil(OCRReviewAnalyzer.removingWord("배치", from: "가배치 x"))
        XCTAssertEqual(OCRReviewAnalyzer.removingWord("배치", from: "명시하다 배치, 지정하다"), "명시하다, 지정하다")
        XCTAssertEqual(OCRReviewAnalyzer.removingWord("배치", from: "배치 명시"), "명시")
    }

    func testUnjoinedWrapBetweenHangulWordsIsSuggestedForJoining() throws {
        let line = "0001-term-구성 요소"
        let evidence = row(term: "term", pieces: [piece("구성"), piece("요소", wraps: true)])

        let item = try XCTUnwrap(analyze(line, evidence: [line: evidence]).first { $0.kind == .wrapSpace })

        XCTAssertEqual(item.fixes.first?.replacementLine, "0001-term-구성요소")
    }

    func testPastedSuffixSpaceIsFlaggedButAmbiguousWordsStayQuiet() {
        XCTAssertEqual(
            analyze("issue\t중요 하다, 문제").first { $0.kind == .wrapSpace }?.fixes.first?.replacementLine,
            "issue\t중요하다, 문제"
        )
        XCTAssertFalse(analyze("once\t다시 한 번").contains { $0.kind == .wrapSpace })
        XCTAssertFalse(analyze("well-known\t널리 알려진").contains { $0.kind == .wrapSpace })
    }

    func testMeaningGlyphChecks() {
        // OCR reads `.` and `·` reliably, so they are never questioned.
        XCTAssertEqual(analyze("issue\t문제·중요성. 쟁점"), [])
        XCTAssertTrue(analyze("issue\t문제 (논의").contains { $0.kind == .unbalancedParenthesis })
        XCTAssertFalse(analyze("issue\t(논의의) 문제").contains { $0.kind == .unbalancedParenthesis })
        XCTAssertEqual(analyze("issue\t문제l, 쟁점").first { $0.kind == .strayLatinOrDigit }?.excerpt, "l")
        XCTAssertFalse(analyze("issue\t(A가) 문제").contains { $0.kind == .strayLatinOrDigit })
    }

    func testMeaningOneSyllableFromAnExistingMeaningSuggestsIt() {
        let library = OCRLibraryIndex(entries: [.init(term: "issue", meanings: ["문제", "쟁점"])])

        let item = analyze("issue\t문재, 발행", library: library).first { $0.kind == .nearExistingMeaning }

        XCTAssertEqual(item?.excerpt, "문재")
        XCTAssertEqual(item?.fixes.first?.replacementLine, "issue\t문제, 발행")
    }

    // MARK: Library index

    func testLibraryIndexFindsOneEditAndConfusableHeadwordsButNotItself() {
        let index = OCRLibraryIndex(entries: ["model", "modal", "world", "word", "fill"].map { .init(term: $0, meanings: []) })

        XCTAssertEqual(index.nearHeadwords(of: "rnodel"), ["model"])
        XCTAssertEqual(index.nearHeadwords(of: "wordd"), ["word", "world"])
        XCTAssertEqual(index.nearHeadwords(of: "model"), ["modal"])
        XCTAssertEqual(index.nearHeadwords(of: "f1ll"), ["fill"])
        XCTAssertEqual(index.nearHeadwords(of: "zebra"), [])
        XCTAssertTrue(OCRLibraryIndex.isOneEditApart("word", "words"))
        XCTAssertTrue(OCRLibraryIndex.isOneEditApart("word", "ward"))
        XCTAssertFalse(OCRLibraryIndex.isOneEditApart("word", "wrod"))
        XCTAssertFalse(OCRLibraryIndex.isOneEditApart("word", "word"))
    }

    // MARK: Session

    @MainActor
    func testSessionAnalyzesAdoptedRecognitionWithCachedSpelling() async throws {
        let checker = RecordingSpellChecker()
        let session = OCRReviewSession(spellChecker: checker, debounce: .zero)
        let text = "0001-m0del-모형"
        session.adopt(OCRVocabularyFormattingResult(
            text: text,
            suspectedMissingNumbers: [],
            rows: [row(term: "m0del", pieces: [piece("모형")])]
        ))
        try await waitUntil { !session.items.isEmpty }
        session.textDidChange(text + "\n")
        session.textDidChange(text)
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertTrue(session.items.contains { $0.kind == .confusableGlyphs })
        let calls = await checker.calls
        XCTAssertEqual(calls, [["m0del"]], "a headword is spell-checked once per session")
        session.reset()
        XCTAssertEqual(session.items, [])
    }

    @MainActor
    func testAutomaticJoinsAreListedAndCountedApartFromSuspicions() async throws {
        let session = OCRReviewSession(spellChecker: RecordingSpellChecker(), debounce: .zero)
        session.adopt(OCRVocabularyFormattingResult(
            text: "0001-issue-중요하다",
            suspectedMissingNumbers: [],
            rows: [row(term: "issue", pieces: [piece("중요"), piece("하다", wraps: true)])]
        ))
        try await waitUntil { !session.items.isEmpty }

        XCTAssertEqual(session.items.map(\.kind), [.autoJoinedWrap])
        XCTAssertEqual(session.automaticChangeCount, 1)
        XCTAssertEqual(session.reviewCount, 0)
    }

    @MainActor
    func testDismissingOneItemKeepsAnotherOfTheSameKindOnItsLine() async throws {
        let line = "0001-specify-명시하다 배치, 뭣"
        let piece = OCRMeaningPiece(
            text: "명시하다 배치, 뭣",
            startsNewLine: false,
            evidence: OCRTokenEvidence(confidence: 0.5, alternatives: ["명시하다 배지, 캠뭣", "명시하다 배기, 명뭣"], otherPassReading: nil, voteShare: nil)
        )
        let session = OCRReviewSession(spellChecker: RecordingSpellChecker(), debounce: .zero)
        session.adopt(OCRVocabularyFormattingResult(
            text: line,
            suspectedMissingNumbers: [],
            rows: [OCRRowEvidence(term: "specify", termEvidence: .none, meaningPieces: [piece])]
        ))
        try await waitUntil { session.items.count == 2 }
        XCTAssertEqual(session.items.map(\.excerpt), ["배치", "뭣"])

        session.dismiss(try XCTUnwrap(session.items.first))

        XCTAssertEqual(session.items.map(\.excerpt), ["뭣"])
    }

    @MainActor
    func testDismissedNoticeStaysAwayUntilItsLineChanges() async throws {
        let session = OCRReviewSession(spellChecker: RecordingSpellChecker(), debounce: .zero)
        session.useLibrary(OCRLibraryIndex(entries: [.init(term: "model", meanings: ["모형"])]), revision: 1)
        session.textDidChange("model\t모형")
        try await waitUntil { !session.items.isEmpty }
        let notice = try XCTUnwrap(session.items.first)
        XCTAssertEqual(notice.kind, .existingWord)
        XCTAssertEqual(session.reviewCount, 1)

        session.dismiss(notice)
        XCTAssertEqual(session.items, [])
        XCTAssertEqual(session.reviewCount, 0)

        session.textDidChange("model\t모형\nadopt\t채택하다")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(session.items, [], "moving lines keeps the confirmation")
        session.textDidChange("model\t모형, 본보기")
        try await waitUntil { !session.items.isEmpty }
        XCTAssertEqual(session.items.map(\.kind), [.existingWord], "an edited line asks again")
    }

    // MARK: Performance

    func testHundredRowAnalysisWithTenThousandWordLibraryP95MeetsTarget() throws {
        try requirePerformanceTests()
        let library = OCRLibraryIndex(entries: (0..<10_000).map { index in
            .init(term: syntheticWord(index), meanings: ["뜻\(index)", "의미\(index)"])
        })
        var lines: [String] = []
        var evidence: [String: OCRRowEvidence] = [:]
        var spelling: [String: OCRSpellingVerdict] = [:]
        for index in 0..<100 {
            // Every row is a one-edit variant of a library word, so the near
            // lookup and its candidate checks run on each row.
            let term = syntheticWord(index * 97) + "s"
            let line = String(format: "%04d-%@-중요, 문제.의미%d", index + 1, term, index)
            lines.append(line)
            spelling[term] = OCRSpellingVerdict(isKnown: false, guesses: [])
            evidence[line] = row(
                term: term,
                termEvidence: OCRTokenEvidence(confidence: 0.3, alternatives: [term + "e"], otherPassReading: nil, voteShare: 0.5),
                pieces: [piece("중요,"), piece("문제.의미\(index)", wraps: true)]
            )
        }
        let text = lines.joined(separator: "\n")
        let context = OCRReviewContext(evidenceByLine: evidence, library: library, spelling: spelling)

        var durations: [Double] = []
        for _ in 0..<60 {
            let started = ContinuousClock.now
            let items = OCRReviewAnalyzer.analyze(text, context: context)
            let elapsed = started.duration(to: .now).components
            durations.append(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
            XCTAssertGreaterThan(items.count, 100)
        }
        durations.sort()
        let p95 = durations[Int((Double(durations.count) * 0.95).rounded(.up)) - 1]
        print("PERF ocr_review_100_rows_10000_words_p95_ms=\(p95 * 1000)")
        XCTAssertLessThanOrEqual(p95, 0.050)
    }

    // MARK: Helpers

    private func analyze(
        _ text: String,
        evidence: [String: OCRRowEvidence] = [:],
        library: OCRLibraryIndex = .empty,
        spelling: [String: OCRSpellingVerdict] = [:]
    ) -> [OCRReviewItem] {
        OCRReviewAnalyzer.analyze(
            text,
            context: OCRReviewContext(evidenceByLine: evidence, library: library, spelling: spelling)
        )
    }

    private func row(term: String, termEvidence: OCRTokenEvidence = .none, pieces: [OCRMeaningPiece]) -> OCRRowEvidence {
        OCRRowEvidence(term: term, termEvidence: termEvidence, meaningPieces: pieces)
    }

    private func piece(_ text: String, wraps: Bool = false) -> OCRMeaningPiece {
        OCRMeaningPiece(text: text, startsNewLine: wraps, evidence: .none)
    }

    private func syntheticWord(_ index: Int) -> String {
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        var value = index
        var word = ""
        repeat {
            word.append(letters[value % 26])
            value /= 26
        } while value > 0
        return "w" + word + "ord"
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition())
    }

    private func requirePerformanceTests() throws {
        guard Bundle.main.bundlePath.contains("/performance-build/") else {
            throw XCTSkip("Run via script/measure_intake_performance.sh.")
        }
    }
}

private actor RecordingSpellChecker: OCRSpellChecking {
    private(set) var calls: [[String]] = []

    func verdicts(for terms: [String]) async -> [String: OCRSpellingVerdict] {
        calls.append(terms.sorted())
        return Dictionary(uniqueKeysWithValues: terms.map { ($0, OCRSpellingVerdict(isKnown: true, guesses: [])) })
    }
}
