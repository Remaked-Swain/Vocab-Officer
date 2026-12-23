import Foundation
import SwiftData
import XCTest
@testable import Vocab

@MainActor
final class SharedPresentationTests: XCTestCase {
    func testTallyCountsEachQuestionOnceAndRoundsCorrectPercentage() {
        var tally = TestSessionTally()
        XCTAssertEqual(tally.total, 0)
        XCTAssertEqual(tally.correctPercentage, 0)

        tally.record(.correct, forQuestionAt: 0)
        tally.record(.incorrect, forQuestionAt: 1)
        tally.record(.correct, forQuestionAt: 2)
        // A retried completion re-records the same question without double counting.
        tally.record(.correct, forQuestionAt: 2)

        XCTAssertEqual(tally.total, 3)
        XCTAssertEqual(tally.count(of: .correct), 2)
        XCTAssertEqual(tally.count(of: .incorrect), 1)
        XCTAssertEqual(tally.count(of: .unknown), 0)
        XCTAssertEqual(tally.correctPercentage, 67)
    }

    func testChoiceAppearanceRevealsCorrectAndSelectedWrongOnlyAfterJudgement() {
        let correct = MultipleChoiceOption(id: UUID(), label: "사과", isCorrect: true, matchedMeaningID: nil)
        let wrong = MultipleChoiceOption(id: UUID(), label: "배", isCorrect: false, matchedMeaningID: nil)
        let other = MultipleChoiceOption(id: UUID(), label: "포도", isCorrect: false, matchedMeaningID: nil)
        let selected = wrong.id.uuidString

        XCTAssertEqual(ChoiceOptionAppearance.resolve(option: correct, selectedAnswer: selected, isJudged: false), .idle)
        XCTAssertEqual(ChoiceOptionAppearance.resolve(option: wrong, selectedAnswer: selected, isJudged: false), .selected)

        XCTAssertEqual(ChoiceOptionAppearance.resolve(option: correct, selectedAnswer: selected, isJudged: true), .revealedCorrect)
        XCTAssertEqual(ChoiceOptionAppearance.resolve(option: wrong, selectedAnswer: selected, isJudged: true), .selectedIncorrect)
        XCTAssertEqual(ChoiceOptionAppearance.resolve(option: other, selectedAnswer: selected, isJudged: true), .dimmed)
    }

    func testAutoAdvanceAcknowledgesCorrectBrieflyAndLeavesTimeToReadMisses() throws {
        let correct = try XCTUnwrap(TestAutoAdvancePolicy.countdown(for: .correct, isVoiceOverEnabled: false))
        let incorrect = try XCTUnwrap(TestAutoAdvancePolicy.countdown(for: .incorrect, isVoiceOverEnabled: false))
        let unknown = try XCTUnwrap(TestAutoAdvancePolicy.countdown(for: .unknown, isVoiceOverEnabled: false))

        XCTAssertEqual(correct.delay, .milliseconds(800))
        XCTAssertEqual(correct.seconds, 0.8, accuracy: 0.000_001)
        XCTAssertEqual(correct.staticDescription, "곧 다음 문항")
        XCTAssertEqual(incorrect.delay, .seconds(4))
        XCTAssertEqual(incorrect.staticDescription, "4초 후 다음 문항")
        XCTAssertEqual(unknown.delay, incorrect.delay)
        // Each countdown is a distinct run, so a new judgement restarts the timer.
        XCTAssertNotEqual(correct.id, TestAutoAdvancePolicy.countdown(for: .correct, isVoiceOverEnabled: false)?.id)
    }

    func testAutoAdvanceNeverCountsDownUnderVoiceOver() {
        for result in FinalResult.judgementOrder {
            XCTAssertNil(TestAutoAdvancePolicy.countdown(for: result, isVoiceOverEnabled: true))
        }
    }

    func testReviewMeaningsStartHiddenAndRevealOneOrAll() {
        let (first, second, later) = (UUID(), UUID(), UUID())
        var reveal = MeaningRevealState()
        XCTAssertFalse(reveal.isRevealed(first))

        reveal.toggle(first)
        XCTAssertTrue(reveal.isRevealed(first))
        XCTAssertFalse(reveal.isRevealed(second))

        // "All" covers cards opened before it and cards that arrive after it.
        reveal.setAll(revealed: true)
        XCTAssertTrue([first, second, later].allSatisfy(reveal.isRevealed))
        reveal.toggle(second)
        XCTAssertFalse(reveal.isRevealed(second))
        XCTAssertTrue(reveal.isRevealed(first))

        reveal.setAll(revealed: false)
        XCTAssertFalse([first, second, later].contains(where: reveal.isRevealed))
    }

    func testReviewReasonCountsSeoulDaysSinceTheLastMiss() throws {
        let formatter = ISO8601DateFormatter()
        // 00:30 on 23 December in Seoul.
        let now = try XCTUnwrap(formatter.date(from: "2026-12-22T15:30:00Z"))
        func reason(_ wrongAt: String?, failures: Int) throws -> String? {
            let state = ReviewStateRecord()
            state.failureCheck = failures
            state.latestWrongAt = try wrongAt.map { try XCTUnwrap(formatter.date(from: $0)) }
            let word = WordRecord(term: "apple")
            word.reviewState = state
            return WordSummary(word).reviewReasonText(now: now)
        }

        XCTAssertEqual(try reason("2026-12-22T15:10:00Z", failures: 1), "오늘 틀림 · 실패 1회")
        // 40 minutes earlier, but the previous day in Seoul.
        XCTAssertEqual(try reason("2026-12-22T14:50:00Z", failures: 1), "어제 틀림 · 실패 1회")
        XCTAssertEqual(try reason("2026-12-21T03:00:00Z", failures: 2), "2일 전 틀림 · 실패 2회")
        XCTAssertEqual(try reason("2026-12-24T03:00:00Z", failures: 0), "오늘 틀림")
        XCTAssertEqual(try reason(nil, failures: 3), "실패 3회")
        XCTAssertNil(try reason(nil, failures: 0))
    }

    func testJudgementOrderCoversEveryResultWithDistinctKoreanTitles() {
        XCTAssertEqual(FinalResult.judgementOrder, [.correct, .incorrect, .unknown])
        XCTAssertEqual(FinalResult.judgementOrder.map(\.title), ["정답", "오답", "모름"])
    }

    func testSidebarSectionsListEveryNavigationItemExactlyOnceInOrder() {
        let flattened = NavigationSection.allCases.flatMap(\.items)
        XCTAssertEqual(flattened, NavigationItem.allCases)
        XCTAssertEqual(NavigationSection.learning.items, [.test, .study, .review])
    }

    func testRegistrationGroupsAreNewestDayFirstWithWordsInRegistrationOrder() throws {
        let context = try makeContext()
        let base = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-10T03:00:00Z"))
        let later = makeWord(term: "later", createdAt: base.addingTimeInterval(60), context: context)
        let earlier = makeWord(term: "earlier", createdAt: base, context: context)
        let previousDay = makeWord(term: "older", createdAt: base.addingTimeInterval(-86_400), context: context)
        try context.save()

        let groups = RegistrationDayGroup.groups(from: [later, previousDay, earlier].map(WordSummary.init))

        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].words.map(\.term), ["earlier", "later"])
        XCTAssertEqual(groups[1].words.map(\.term), ["older"])
        XCTAssertGreaterThan(groups[0].day, groups[1].day)
    }

    func testReviewCandidatesExcludeNonActiveAndDeletedWordsAndSortByUrgency() throws {
        let context = try makeContext()
        let urgent = makeWord(term: "urgent", context: context, priority: 3, failures: 1)
        let failing = makeWord(term: "failing", context: context, priority: 1, failures: 3)
        let calm = makeWord(term: "calm", context: context, priority: 1, failures: 0)
        let settled = makeWord(term: "settled", context: context, priority: 2, failures: 0)
        settled.learningStatus = .consolidating
        let deleted = makeWord(term: "deleted", context: context, priority: 5, failures: 0)
        deleted.deletedAt = .now
        try context.save()

        let states = [calm, deleted, settled, failing, urgent].compactMap(\.reviewState)
        let candidates = ReviewCandidateList.words(from: states)

        XCTAssertEqual(candidates.map(\.term), ["urgent", "failing", "calm"])
    }

    private func makeWord(
        term: String,
        createdAt: Date = .now,
        context: ModelContext,
        priority: Int? = nil,
        failures: Int = 0
    ) -> WordRecord {
        let word = WordRecord(term: term, createdAt: createdAt)
        context.insert(word)
        if let priority {
            let state = ReviewStateRecord()
            state.activePriority = priority
            state.failureCheck = failures
            context.insert(state)
            word.reviewState = state
        }
        return word
    }

    private func makeContext() throws -> ModelContext {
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
        return ModelContext(try ModelContainer(for: schema, configurations: [configuration]))
    }
}
