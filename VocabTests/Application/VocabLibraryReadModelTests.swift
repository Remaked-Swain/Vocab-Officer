import Foundation
import SwiftData
import XCTest
@testable import Vocab

@MainActor
final class VocabLibraryReadModelTests: XCTestCase {
    func testStudyCardsGroupNondeletedWordsWithActiveMeaningsByRegistrationDay() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let base = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-10T03:00:00Z"))
        let later = makeWord("later", meanings: ["나중"], createdAt: base.addingTimeInterval(60), in: context)
        let retiredMeaning = MeaningRecord(text: "지운 뜻")
        retiredMeaning.deletedAt = base
        later.appendMeaning(retiredMeaning)
        _ = makeWord("earlier", meanings: ["먼저", "앞"], createdAt: base, in: context)
        _ = makeWord("older", meanings: ["예전"], createdAt: base.addingTimeInterval(-86_400), in: context)
        let deleted = makeWord("deleted", meanings: ["삭제"], createdAt: base, in: context)
        deleted.deletedAt = base
        try context.save()

        let snapshot = try await VocabLibraryReadModel.studyCards(in: container)

        XCTAssertEqual(snapshot.wordCount, 3)
        XCTAssertEqual(snapshot.groups.map { $0.words.map(\.term) }, [["earlier", "later"], ["older"]])
        // A to-many relationship has no stored order, so compare meaning sets.
        XCTAssertEqual(snapshot.groups[0].words.map { Set($0.meanings) }, [["먼저", "앞"], ["나중"]])
    }

    func testDailyTestProgressReadsTestsSavedByAnotherContextAndResetsNextSeoulDay() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        // One second before Seoul midnight.
        let completedAt = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-10T14:59:59Z"))
        let before = try await VocabLibraryReadModel.dailyTestProgress(asOf: completedAt, in: container)
        XCTAssertEqual(before.map(\.completedCount), [0, 0, 0])

        let session = TestSessionRecord(
            directionRaw: PracticeDirection.enToKo.rawValue,
            modeRaw: SessionMode.review.rawValue,
            seoulDay: SeoulCalendar.day(for: completedAt),
            wordIDs: [],
            wasReduced: true,
            startedAt: completedAt
        )
        session.completedAt = completedAt
        context.insert(session)
        try context.save()

        let sameDay = try await VocabLibraryReadModel.dailyTestProgress(asOf: completedAt, in: container)
        XCTAssertEqual(sameDay.map(\.mode), [.today, .review, .mixed])
        XCTAssertEqual(sameDay.map(\.completedCount), [0, 1, 0])
        let nextDay = try await VocabLibraryReadModel.dailyTestProgress(
            asOf: completedAt.addingTimeInterval(1),
            in: container
        )
        XCTAssertEqual(nextDay.map(\.completedCount), [0, 0, 0])
    }

    func testConsolidatingWordsIncludeLegacyStatusesInHeadwordOrder() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        makeWord("zeta", in: context).learningStatus = .consolidating
        makeWord("legacy", in: context).statusRaw = "mastered"
        makeWord("bridged", in: context).markLegacyMasteryAsConsolidating(at: .now)
        _ = makeWord("learning", in: context)
        makeWord("retired", in: context).learningStatus = .mastered
        let deleted = makeWord("deleted", in: context)
        deleted.learningStatus = .consolidating
        deleted.deletedAt = .now
        try context.save()

        let words = try await VocabLibraryReadModel.consolidatingWords(in: container)

        XCTAssertEqual(words.map(\.term), ["bridged", "legacy", "zeta"])
        XCTAssertTrue(words.allSatisfy { $0.status == .consolidating })
    }

    func testReviewCandidatesKeepSharedUrgencyOrderAndSkipInactiveWords() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        makeWord("calm", in: context).reviewState = makeState(priority: 1, failures: 0, in: context)
        makeWord("urgent", in: context).reviewState = makeState(priority: 3, failures: 1, in: context)
        makeWord("failing", in: context).reviewState = makeState(priority: 1, failures: 3, in: context)
        let settled = makeWord("settled", in: context)
        settled.reviewState = makeState(priority: 4, failures: 0, in: context)
        settled.learningStatus = .consolidating
        _ = makeWord("unreviewed", in: context)
        let removed = makeWord("removed", in: context)
        removed.reviewState = makeState(priority: 5, failures: 0, in: context)
        removed.deletedAt = .now
        try context.save()

        let groups = try await VocabLibraryReadModel.reviewCandidates(in: container)

        let candidates = groups.flatMap(\.words)
        XCTAssertEqual(candidates.map(\.term), ["urgent", "failing", "calm"])
        XCTAssertEqual(candidates.map(\.activePriority), [3, 1, 1])
        // Tiers run from high to low and an empty tier is left out.
        XCTAssertEqual(groups.map(\.tier), [.high, .low])
        XCTAssertEqual(groups.map { $0.words.map(\.term) }, [["urgent"], ["failing", "calm"]])
    }

    func testReviewCandidatesAboveThePriorityCapStayInTheHighTier() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        makeWord("legacy", in: context).reviewState = makeState(priority: 5, failures: 0, in: context)
        makeWord("top", in: context).reviewState = makeState(priority: 3, failures: 0, in: context)
        let middle = makeState(priority: 2, failures: 1, in: context)
        let wrongAt = Date(timeIntervalSince1970: 1_800_000_000)
        middle.latestWrongAt = wrongAt
        makeWord("middle", in: context).reviewState = middle
        try context.save()

        let groups = try await VocabLibraryReadModel.reviewCandidates(in: container)

        XCTAssertEqual(groups.map(\.tier), [.high, .medium])
        XCTAssertEqual(groups.first?.words.map(\.term), ["legacy", "top"])
        XCTAssertEqual(groups.last?.words.map(\.lastWrongAt), [wrongAt])
    }

    func testLibraryPagesBrowseByHeadwordAndKeepSearchMatchOrder() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        for term in ["delta", "alpha", "echo", "charlie", "bravo"] {
            _ = makeWord(term, meanings: ["공통 뜻"], in: context)
        }
        makeWord("ghost", meanings: ["공통 뜻"], in: context).deletedAt = .now
        try context.save()

        let browseIDs = try await VocabLibraryReadModel.librarySearchIDs(for: "  ", in: container)
        XCTAssertNil(browseIDs)
        let first = try await VocabLibraryReadModel.libraryWords(matching: nil, offset: 0, limit: 2, in: container)
        let last = try await VocabLibraryReadModel.libraryWords(matching: nil, offset: 4, limit: 2, in: container)
        XCTAssertEqual(first.map(\.term), ["alpha", "bravo"])
        XCTAssertEqual(last.map(\.term), ["echo"])

        let searchIDs = try await VocabLibraryReadModel.librarySearchIDs(for: "공통", in: container)
        let matches = try await VocabLibraryReadModel.libraryWords(
            matching: searchIDs,
            offset: 1,
            limit: 3,
            in: container
        )
        XCTAssertEqual(searchIDs?.count, 5)
        XCTAssertEqual(matches.map(\.term), ["bravo", "charlie", "delta"])
        let pastEnd = try await VocabLibraryReadModel.libraryWords(
            matching: searchIDs,
            offset: 5,
            limit: 3,
            in: container
        )
        XCTAssertTrue(pastEnd.isEmpty)
    }

    func testAttemptHistoryPagesNewestFirstAndCountsOnlyNondeletedAttempts() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<5 {
            context.insert(makeAttempt(prompt: "p\(index)", answeredAt: base.addingTimeInterval(Double(index))))
        }
        let deleted = makeAttempt(prompt: "gone", answeredAt: base.addingTimeInterval(10))
        deleted.deletedAt = base
        context.insert(deleted)
        try context.save()

        let firstPage = try await VocabLibraryReadModel.attemptHistory(offset: 0, limit: 2, in: container)
        let secondPage = try await VocabLibraryReadModel.attemptHistory(offset: 2, limit: 2, in: container)

        XCTAssertEqual(firstPage.totalCount, 5)
        XCTAssertEqual(firstPage.attempts.map(\.prompt), ["p4", "p3"])
        XCTAssertEqual(secondPage.attempts.map(\.prompt), ["p2", "p1"])
    }

    func testEachLoadReadsChangesSavedAfterAnEarlierLoad() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let word = makeWord("apple", meanings: ["사과"], in: context)
        try context.save()
        let before = try await VocabLibraryReadModel.libraryWords(matching: nil, offset: 0, limit: 10, in: container)

        word.replaceMeanings(with: [MeaningRecord(text: "능금")])
        word.learningStatus = .consolidating
        try context.save()
        let after = try await VocabLibraryReadModel.libraryWords(matching: nil, offset: 0, limit: 10, in: container)

        XCTAssertEqual(before.map(\.meaningsText), ["사과"])
        XCTAssertEqual(after.map(\.meaningsText), ["능금"])
        XCTAssertEqual(after.map(\.status), [.consolidating])
    }

    func testActiveWordLookupSkipsDeletedWords() throws {
        let context = ModelContext(try makeContainer())
        let kept = makeWord("kept", in: context)
        let deleted = makeWord("deleted", in: context)
        deleted.deletedAt = .now
        try context.save()

        XCTAssertEqual(try context.activeWord(id: kept.id)?.term, "kept")
        XCTAssertNil(try context.activeWord(id: deleted.id))
    }

    func testIntakeScheduleGathersLatestIntakeRecentVolumeAndDueMaintenance() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-15T03:00:00Z"))
        let day: TimeInterval = 86_400
        for term in ["alpha", "beta", "gamma"] {
            _ = makeWord(term, createdAt: now.addingTimeInterval(-3_600), in: context)
        }
        _ = makeWord("older", createdAt: now.addingTimeInterval(-3 * day), in: context)
        _ = makeWord("future", createdAt: now.addingTimeInterval(day), in: context)
        makeWord("due", createdAt: now.addingTimeInterval(-20 * day), in: context).learningStatus = .consolidating
        makeWord("notDue", createdAt: now.addingTimeInterval(-2 * day), in: context).learningStatus = .consolidating
        insertSession(wordCount: 20, completedAt: now.addingTimeInterval(-30 * day), in: context)
        insertSession(wordCount: 20, completedAt: now.addingTimeInterval(-day), in: context)
        insertSession(wordCount: 15, completedAt: now.addingTimeInterval(-6 * day), in: context)
        insertSession(wordCount: 20, completedAt: nil, in: context)
        insertSession(wordCount: 20, completedAt: now, in: context).deletedAt = now
        insertSession(wordCount: 20, completedAt: now.addingTimeInterval(3_600), in: context)
        try context.save()

        let snapshot = try await VocabLibraryReadModel.intakeSchedule(
            targetExamDays: ["2027-03-14"],
            now: now,
            in: container
        )

        XCTAssertEqual(snapshot.input.today, "2026-12-15")
        XCTAssertEqual(snapshot.input.lastIntakeDay, "2026-12-15")
        XCTAssertEqual(snapshot.input.lastIntakeWordCount, 3)
        XCTAssertEqual(snapshot.input.completedQuestionCount, 35)
        XCTAssertEqual(snapshot.input.observedDayCount, 7)
        XCTAssertEqual(snapshot.input.dueMaintenanceCount, 1)
        XCTAssertEqual(snapshot.schedule.nextExamDay, "2027-03-14")
        XCTAssertEqual(snapshot.schedule.finalIntakeDay, "2027-02-21")
    }

    func testIntakeScheduleWithoutHistoryHasNoRecommendation() async throws {
        let container = try makeContainer()

        let snapshot = try await VocabLibraryReadModel.intakeSchedule(targetExamDays: [], now: .now, in: container)

        XCTAssertNil(snapshot.input.lastIntakeDay)
        XCTAssertEqual(snapshot.input.observedDayCount, 0)
        XCTAssertNil(snapshot.schedule.intervalDays)
        XCTAssertFalse(snapshot.schedule.isIntakeClosed)
    }

    func testTargetExamDaysAddDropPastAndRemoveDuplicates() {
        var raw = TargetExamDays.adding("2027-03-14", to: "2026-12-01,bogus", today: "2026-12-15")
        raw = TargetExamDays.adding("2027-03-14", to: raw, today: "2026-12-15")
        raw = TargetExamDays.adding("2027-01-20", to: raw, today: "2026-12-15")

        XCTAssertEqual(raw, "2027-01-20,2027-03-14")
        XCTAssertEqual(TargetExamDays.decode(TargetExamDays.removing("2027-01-20", from: raw)), ["2027-03-14"])
    }

    @discardableResult
    private func insertSession(wordCount: Int, completedAt: Date?, in context: ModelContext) -> TestSessionRecord {
        let session = TestSessionRecord(
            directionRaw: PracticeDirection.enToKo.rawValue,
            modeRaw: SessionMode.review.rawValue,
            seoulDay: "2026-12-01",
            wordIDs: (0..<wordCount).map { _ in UUID() },
            wasReduced: false
        )
        session.completedAt = completedAt
        context.insert(session)
        return session
    }

    @discardableResult
    private func makeWord(
        _ term: String,
        meanings: [String] = ["뜻"],
        createdAt: Date = .now,
        in context: ModelContext
    ) -> WordRecord {
        let word = WordRecord(term: term, createdAt: createdAt)
        context.insert(word)
        for meaning in meanings {
            word.appendMeaning(MeaningRecord(text: meaning))
        }
        return word
    }

    private func makeState(priority: Int, failures: Int, in context: ModelContext) -> ReviewStateRecord {
        let state = ReviewStateRecord()
        state.activePriority = priority
        state.failureCheck = failures
        context.insert(state)
        return state
    }

    private func makeAttempt(prompt: String, answeredAt: Date) -> AttemptRecord {
        AttemptRecord(
            directionRaw: PracticeDirection.enToKo.rawValue,
            modeRaw: SessionMode.review.rawValue,
            sessionID: UUID(),
            questionIndex: 0,
            seoulDay: SeoulCalendar.day(for: answeredAt),
            prompt: prompt,
            submittedAnswer: "",
            automaticJudgementRaw: FinalResult.correct.rawValue,
            finalJudgementRaw: FinalResult.correct.rawValue,
            matchedMeaningID: nil,
            answeredAt: answeredAt
        )
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            WordRecord.self,
            MeaningRecord.self,
            DailySetRecord.self,
            DailySetItemRecord.self,
            TestSessionRecord.self,
            AttemptRecord.self,
            ReviewStateRecord.self,
            AnonymousAggregateRecord.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
