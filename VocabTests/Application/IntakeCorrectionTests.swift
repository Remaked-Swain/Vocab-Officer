import SwiftData
import XCTest
@testable import Vocab

@MainActor
final class IntakeCorrectionTests: XCTestCase {
    private let author = "claude-test"
    private let ocrText = "0001-durabie-오래가는\n0002-foe-적\n0003-junk-잡음"

    // MARK: Applying a file

    func testCorrectionListsEditedAddedAndRemovedLines() throws {
        let correction = try IntakeCorrection(correctedFile(), correcting: ocrText)

        XCTAssertEqual(correction.text, "durable\t오래가는\nfoe\t적\nkeen\t예민한, (~에) 열중한")
        XCTAssertEqual(
            correction.rows.map(\.change),
            [.edited(original: "0001-durabie-오래가는"), .unchanged, .added]
        )
        XCTAssertEqual(correction.removedLines, ["0003-junk-잡음"])
        XCTAssertEqual(Set(correction.aids.keys), ["durable", "foe"])
    }

    func testCorrectionRefusesTextThatChangedAfterTheExport() {
        for text in [ocrText + "\n0004-new-새", "0001-durabie-오래가는\n0002-foe-적"] {
            XCTAssertThrowsError(try IntakeCorrection(correctedFile(), correcting: text)) {
                XCTAssertEqual($0 as? IntakeCorrectionError, .inputChanged)
            }
        }
    }

    func testCorrectionRefusesRowsTheTextFormatCannotHold() {
        let rows: [(term: String, meanings: [String])] = [
            ("", ["뜻"]), ("foe", []), ("foe", ["적, 원수"]), ("foe\tfoe", ["적"]), (" foe", ["적"])
        ]
        for row in rows {
            let file = IntakeResultFile(
                author: author, rows: [self.row(source: "foe\t적", row.term, row.meanings)], removed: []
            )
            XCTAssertThrowsError(try IntakeCorrection(file, correcting: "foe\t적"), row.term) {
                XCTAssertEqual($0 as? IntakeCorrectionError, .invalidRow(row.term))
            }
        }
    }

    func testAidThatFailsTheQualityGateIsReportedAndNotKept() throws {
        let file = IntakeResultFile(
            author: author,
            rows: [row(source: "foe\t적", "foe", ["적"], aid: aid("friend", ["적"]))],
            removed: []
        )

        let correction = try IntakeCorrection(file, correcting: "foe\t적")

        XCTAssertTrue(correction.aids.isEmpty)
        XCTAssertEqual(correction.rejectedAids, ["foe"])
    }

    func testRowsOfOneHeadwordShareItsAcceptedAid() throws {
        let file = IntakeResultFile(
            author: author,
            rows: [
                row(source: "foe\t적", "foe", ["적"], aid: aid("foe", ["적", "원수"])),
                row(source: "foe\t원수", "foe", ["원수"], aid: aid("friend", ["적", "원수"]))
            ],
            removed: []
        )

        let correction = try IntakeCorrection(file, correcting: "foe\t적\nfoe\t원수")

        XCTAssertEqual(Set(correction.aids.keys), ["foe"])
        XCTAssertTrue(correction.rejectedAids.isEmpty)
    }

    func testLineBothKeptAndRemovedIsRefused() {
        let file = IntakeResultFile(author: author, rows: [row(source: "foe\t적", "foe", ["적"])], removed: ["foe\t적"])

        XCTAssertThrowsError(try IntakeCorrection(file, correcting: "foe\t적")) {
            XCTAssertEqual($0 as? IntakeCorrectionError, .unreadableFile)
        }
    }

    func testClearingAfterAFailedRecognitionShowsTheEmptyStatus() {
        let session = makeSession(text: "")
        session.beginRecognition()
        session.failRecognition(OCRError.noText)
        XCTAssertEqual(session.pasteAnalysis.status, PasteAnalysis.ocrFailed.status)

        session.clear()

        XCTAssertEqual(session.pasteAnalysis.status, PasteAnalysis.empty.status)
        XCTAssertNil(session.message)
    }

    func testResultFileOfAnotherFormatOrVersionIsRefused() throws {
        let request = IntakeRequestFile(lines: [], suspectedMissingNumbers: [], hints: [], existingWords: [])
        let newer = IntakeResultFile(version: 2, author: author, rows: [row(source: nil, "foe", ["적"])], removed: [])
        for data in [Data("text".utf8), try request.encoded(), try JSONEncoder().encode(newer)] {
            XCTAssertThrowsError(try IntakeResultFile.decoded(from: data)) {
                XCTAssertEqual($0 as? IntakeCorrectionError, .unreadableFile)
            }
        }
    }

    // MARK: Session

    func testSessionAppliesUndoesAndTracksEditsAfterTheCorrection() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        let session = makeSession(text: ocrText)

        try await session.apply(correctedFile(), in: container)
        XCTAssertEqual(session.pasteAnalysis.drafts.map(\.term), ["durable", "foe", "keen"])
        XCTAssertEqual(state(of: "durable", in: session), .ready)
        XCTAssertEqual(state(of: "keen", in: session), .missing)

        session.pastedText = session.pastedText.replacingOccurrences(of: "오래가는", with: "튼튼한")
        XCTAssertEqual(state(of: "durable", in: session), .outdated)
        XCTAssertEqual(state(of: "foe", in: session), .ready)

        session.undoCorrection()
        XCTAssertEqual(session.pastedText, ocrText)
        XCTAssertFalse(session.hasCorrection)
        XCTAssertTrue(session.memoryAids.isEmpty)
    }

    func testCorrectionListPutsQuestionsFirstAndUntouchedRowsLast() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        let session = makeSession(text: "foe\t적\nkeen\t예민한\ndurabie\t오래가는")
        let file = IntakeResultFile(
            author: author,
            rows: [
                row(source: "foe\t적", "foe", ["적"], aid: aid("foe", ["적"])),
                row(source: "durabie\t오래가는", "durable", ["오래가는"], aid: aid("durable", ["오래가는"])),
                IntakeResultFile.Row(
                    source: "keen\t예민한", term: "keen", meanings: ["예민한"], note: "흐린 글자", memoryAid: nil
                )
            ],
            removed: []
        )

        try await session.apply(file, in: container)

        XCTAssertEqual(session.correctionItems.map(\.term), ["keen", "durable", "foe"])
    }

    func testRefusedFileLeavesTheTextAlone() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        let session = makeSession(text: "other\t다른")

        do {
            try await session.apply(correctedFile(), in: container)
            XCTFail("the file was written for another text")
        } catch IntakeCorrectionError.inputChanged {
            XCTAssertEqual(session.pastedText, "other\t다른")
            XCTAssertFalse(session.hasCorrection)
        }
    }

    func testRequestCarriesLinesAndTheMeaningsOfWordsAlreadyStored() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        try coordinator(container).registerWords([
            WordDraft(term: "Foe", meanings: "원수"), WordDraft(term: "unrelated", meanings: "무관한")
        ])

        let request = try await makeSession(text: ocrText + "\n\nunreadable line").request(in: container)

        XCTAssertEqual(request.lines.count, 4)
        XCTAssertEqual(request.existingWords, [IntakeExistingWord(term: "Foe", meanings: ["원수"], hasMemoryAid: false)])
    }

    // MARK: Saving

    func testWordsAndAidsAreStoredTogether() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        let session = makeSession(text: ocrText)
        try await session.apply(correctedFile(), in: container)

        let result = try coordinator(container)
            .registerWordsWithSummary(session.pasteAnalysis.drafts, memoryAids: session.memoryAids)

        XCTAssertEqual(result.createdHeadwordCount, 3)
        XCTAssertEqual(result.memoryAidCount, 2)
        let words = try ModelContext(container).fetch(FetchDescriptor<WordRecord>())
        let durable = try XCTUnwrap(words.first { $0.term == "durable" })
        let stored = try await MemoryAidReader.aid(for: WordSummary(durable), in: container)
        XCTAssertNotNil(stored)
        do {
            _ = try await MemoryAidTransfer.request(in: container)
        } catch MemoryAidTransferError.nothingToExport {
            XCTFail("keen has no aid and still waits for one")
        }
    }

    func testAidOfAnExistingWordMustCoverItsStoredMeanings() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        try coordinator(container).registerWords([WordDraft(term: "foe", meanings: "원수")])
        let drafts = [WordDraft(term: "foe", meanings: "적")]

        let partial = try coordinator(container)
            .registerWordsWithSummary(drafts, memoryAids: ["foe": draftAid(covering: ["적"])])
        XCTAssertEqual(partial.memoryAidCount, 0)

        let complete = try coordinator(container)
            .registerWordsWithSummary(drafts, memoryAids: ["foe": draftAid(covering: ["적", "원수"])])
        XCTAssertEqual(complete.memoryAidCount, 1)
    }

    func testAidOfAnExistingWordIsRewrittenInPlace() throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        for meanings in [["적"], ["적", "원수"]] {
            _ = try coordinator(container).registerWordsWithSummary(
                [WordDraft(term: "foe", meanings: meanings.joined(separator: ", "))],
                memoryAids: ["foe": draftAid(covering: meanings)]
            )
        }

        XCTAssertEqual(
            try ModelContext(container).fetchCount(FetchDescriptor<MemoryAidCacheRecord>()), 1,
            "a deletion would request a full sync audit"
        )
    }

    func testStoredAidCountsAsPresentOnlyWhileNoMeaningIsAdded() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        _ = try coordinator(container).registerWordsWithSummary(
            [WordDraft(term: "foe", meanings: "적")], memoryAids: ["foe": draftAid(covering: ["적"])]
        )

        for (meaning, expected) in [("적", IntakeAidState.alreadyStored), ("원수", .missing)] {
            let session = makeSession(text: "foe\t\(meaning)")
            let file = IntakeResultFile(
                author: author, rows: [row(source: "foe\t\(meaning)", "foe", [meaning])], removed: []
            )
            try await session.apply(file, in: container)
            XCTAssertEqual(state(of: "foe", in: session), expected)
        }

        let session = makeSession(text: "foe\t적")
        let file = IntakeResultFile(
            author: author, rows: [row(source: "foe\t적", "foe", ["적"], aid: aid("foe", ["적"]))], removed: []
        )
        try await session.apply(file, in: container)
        XCTAssertEqual(state(of: "foe", in: session), .replacing)
    }

    // MARK: Fixtures

    private struct NoSpellChecker: OCRSpellChecking {
        func verdicts(for terms: [String]) async -> [String: OCRSpellingVerdict] { [:] }
    }

    private func makeSession(text: String) -> IntakeDraftSession {
        let session = IntakeDraftSession(spellChecker: NoSpellChecker())
        session.mode = .image
        session.pastedText = text
        return session
    }

    private func coordinator(_ container: ModelContainer) -> LearningCoordinator {
        LearningCoordinator(context: ModelContext(container), syncMode: .localOnly)
    }

    private func state(of term: String, in session: IntakeDraftSession) -> IntakeAidState? {
        session.correctionItems.first { $0.term == term }?.aidState
    }

    private func correctedFile() -> IntakeResultFile {
        IntakeResultFile(
            author: author,
            rows: [
                row(source: "0001-durabie-오래가는", "durable", ["오래가는"], aid: aid("durable", ["오래가는"])),
                row(source: "0002-foe-적", "foe", ["적"], aid: aid("foe", ["적"])),
                row(source: nil, "keen", ["예민한", "(~에) 열중한"])
            ],
            removed: ["0003-junk-잡음"]
        )
    }

    private func row(
        source: String?, _ term: String, _ meanings: [String], aid: IntakeResultFile.Aid? = nil
    ) -> IntakeResultFile.Row {
        IntakeResultFile.Row(source: source, term: term, meanings: meanings, note: nil, memoryAid: aid)
    }

    private func aid(_ term: String, _ meanings: [String]) -> IntakeResultFile.Aid {
        IntakeResultFile.Aid(meanings: meanings, markdown: Self.markdown(for: term))
    }

    private func draftAid(covering meanings: [String]) -> DraftMemoryAid {
        DraftMemoryAid(markdown: Self.markdown(for: "foe"), author: author, coveredMeanings: meanings)
    }

    private static func markdown(for term: String) -> String {
        """
        ## 한줄 기억
        - 단어와 뜻을 잇는 시험용 문장

        ## 예문
        - EN: This sentence has \(term) in it.
        - KO: 이 문장에는 그 단어가 있다.
        """
    }
}
