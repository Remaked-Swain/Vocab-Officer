import Foundation
import SwiftData
import XCTest
@testable import Vocab

@MainActor
final class MemoryAidTransferTests: XCTestCase {
    private let author = "claude-opus-5-6"

    func testRequestListsReviewWordsFirstAndOnlyWordsWithoutACurrentAid() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        let context = ModelContext(container)
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        makeWord("older", meanings: ["예전"], createdAt: base, in: context)
        makeWord("newer", meanings: ["최근"], createdAt: base.addingTimeInterval(60), in: context)
        makeWord("mild", meanings: ["순한"], priority: 1, in: context)
        makeWord("urgent", meanings: ["급한"], priority: 3, in: context)
        makeWord("settled", meanings: ["정착한"], priority: 3, createdAt: base.addingTimeInterval(-60), in: context)
            .learningStatus = .consolidating
        makeWord("deleted", meanings: ["삭제"], in: context).deletedAt = base
        makeWord("bare", meanings: [], in: context)
        insertAid(for: makeWord("covered", meanings: ["완료"], in: context), in: context)
        insertAid(for: makeWord("outdated", meanings: ["옛규칙"], priority: 2, in: context), version: 4, in: context)
        try context.save()

        let request = try await MemoryAidTransfer.request(in: container)

        XCTAssertEqual(request.words.map(\.term), ["urgent", "outdated", "mild", "newer", "older", "settled"])
        XCTAssertEqual(request.words.map(\.reviewPriority), [3, 2, 1, 0, 0, 0])
        XCTAssertEqual(request.words.first?.meanings, ["급한"])
    }

    func testRequestFileHoldsOnlyWordMeaningsIdentifierAndPriority() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        let context = ModelContext(container)
        makeWord("derive", meanings: ["끌어내다"], priority: 1, in: context)
        try context.save()

        let data = try await MemoryAidTransfer.request(in: container).encoded()

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["format", "version", "words"])
        let word = try XCTUnwrap((object["words"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(word.keys), ["id", "term", "meanings", "reviewPriority"])
    }

    func testRequestFailsWhenEveryWordHasACurrentAid() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        let context = ModelContext(container)
        insertAid(for: makeWord("derive", meanings: ["끌어내다"], in: context), in: context)
        try context.save()

        do {
            _ = try await MemoryAidTransfer.request(in: container)
            XCTFail("an empty request must not be written")
        } catch {
            XCTAssertEqual(error as? MemoryAidTransferError, .nothingToExport)
        }
    }

    func testImportStoresAcceptedAidsAndReportsEverySkippedOne() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        let context = ModelContext(container)
        let derive = makeWord("derive", meanings: ["끌어내다", "유래하다"], in: context)
        let edited = makeWord("edited", meanings: ["새 뜻"], in: context)
        let invalid = makeWord("invalid", meanings: ["무효한"], in: context)
        try context.save()

        let data = try file([
            // Meaning order carries no information, so it must not matter.
            aid(derive, meanings: ["유래하다", "끌어내다"]),
            aid(edited, meanings: ["옛 뜻"]),
            aid(invalid, meanings: ["무효한"]),
            .init(id: UUID(), term: "gone", meanings: ["없음"], markdown: Self.markdown)
        ])
        let summary = try await MemoryAidTransfer.importResults(from: data, into: container, syncMode: .localOnly)

        XCTAssertEqual(summary, MemoryAidImportSummary(
            importedCount: 1, missingWordCount: 1, changedWordCount: 1, rejectedTerms: ["invalid"]
        ))
        let stored = try ModelContext(container).fetch(FetchDescriptor<MemoryAidCacheRecord>())
        XCTAssertEqual(stored.map(\.wordID), [derive.id])
        XCTAssertEqual(stored.first?.modelRaw, author)
        XCTAssertEqual(stored.first?.promptVersion, MemoryAidPromptBuilder.version)
    }

    func testImportReplacesTheExistingAidInPlaceAndRepeatingItAddsNothing() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        let context = ModelContext(container)
        let word = makeWord("derive", meanings: ["끌어내다"], in: context)
        let existing = insertAid(for: word, version: 4, in: context)
        try context.save()

        let data = try file([aid(word, meanings: ["끌어내다"])])
        for _ in 0..<2 {
            _ = try await MemoryAidTransfer.importResults(from: data, into: container, syncMode: .localOnly)
        }

        let stored = try ModelContext(container).fetch(FetchDescriptor<MemoryAidCacheRecord>())
        XCTAssertEqual(stored.map(\.id), [existing.id], "a deletion would request a full sync audit")
        XCTAssertEqual(stored.first?.markdown, Self.markdown)
    }

    func testImportWritesNothingWithoutMutationAuthority() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        let context = ModelContext(container)
        let word = makeWord("derive", meanings: ["끌어내다"], in: context)
        try context.save()

        do {
            _ = try await MemoryAidTransfer.importResults(
                from: file([aid(word, meanings: ["끌어내다"])]), into: container, syncMode: .cloudKitPrivate
            )
            XCTFail("an unaudited mirrored store must stay unchanged")
        } catch LearningError.mutationsBlockedForIntegrity {
            XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<MemoryAidCacheRecord>()), 0)
        }
    }

    func testImportRefusesFilesOfAnotherFormatOrVersion() throws {
        let request = try MemoryAidRequestFile(words: []).encoded()
        let newer = try JSONEncoder().encode(MemoryAidResultFile(version: 2, author: author, aids: []))
        for data in [Data("text".utf8), request, newer] {
            XCTAssertThrowsError(try MemoryAidResultFile.decoded(from: data)) {
                XCTAssertEqual($0 as? MemoryAidTransferError, .unreadableFile)
            }
        }
    }

    func testImportedAidIsMarkedReadableAndUsedWithoutAKeyOrRequest() async throws {
        let container = try VocabModelContainerFactory.makeInMemoryContainer()
        let context = ModelContext(container)
        let word = makeWord("derive", meanings: ["끌어내다"], priority: 1, in: context)
        makeWord("waiting", meanings: ["대기"], priority: 2, in: context)
        try context.save()
        _ = try await MemoryAidTransfer.importResults(
            from: file([aid(word, meanings: ["끌어내다"])]), into: container, syncMode: .localOnly
        )

        let candidates = try await VocabLibraryReadModel.reviewCandidates(in: container).flatMap(\.words)
        XCTAssertEqual(candidates.map(\.hasMemoryAid), [false, true])
        let waiting = try await MemoryAidReader.aid(for: candidates[0], in: container)
        XCTAssertNil(waiting)
        let imported = try await MemoryAidReader.aid(for: candidates[1], in: container)
        XCTAssertEqual(imported?.content.hook, "근원에서 결과를 끌어내는 그림")

        let keyStore = GeminiAPIKeyStore(service: "com.swainyun.Vocab.tests.\(UUID().uuidString)")
        let result = try await MemoryAidService(context: ModelContext(container), apiKeyStore: keyStore)
            .generate(for: word, model: .defaultModel)
        XCTAssertEqual(result.source, .cached)
        XCTAssertEqual(result.authorName, author)
    }

    // MARK: Fixtures

    private static let markdown = """
        ## 한줄 기억
        - 근원에서 결과를 끌어내는 그림

        ## 연상 포인트
        - derive 속의 river(강) → 강에서 물을 끌어내다

        ## 예문
        - EN: We derive energy from food.
        - KO: 우리는 음식에서 에너지를 얻는다.
        """

    @discardableResult
    private func makeWord(
        _ term: String,
        meanings: [String],
        priority: Int = 0,
        createdAt: Date = Date(timeIntervalSince1970: 1_780_000_000),
        in context: ModelContext
    ) -> WordRecord {
        let word = WordRecord(term: term, createdAt: createdAt)
        context.insert(word)
        for meaning in meanings {
            word.appendMeaning(MeaningRecord(text: meaning))
        }
        let state = ReviewStateRecord()
        state.activePriority = priority
        word.reviewState = state
        return word
    }

    @discardableResult
    private func insertAid(
        for word: WordRecord,
        version: Int = MemoryAidPromptBuilder.version,
        in context: ModelContext
    ) -> MemoryAidCacheRecord {
        let record = MemoryAidCacheRecord(
            wordID: word.id,
            modelRaw: MemoryAidModel.defaultModel.rawValue,
            promptVersion: version,
            contentSignature: MemoryAidQualityGate.contentSignature(for: word),
            markdown: "이전 내용"
        )
        context.insert(record)
        return record
    }

    private func aid(_ word: WordRecord, meanings: [String]) -> MemoryAidResultFile.Aid {
        .init(id: word.id, term: word.term, meanings: meanings, markdown: Self.markdown)
    }

    private func file(_ aids: [MemoryAidResultFile.Aid]) throws -> Data {
        try JSONEncoder().encode(MemoryAidResultFile(author: author, aids: aids))
    }
}
