import Foundation
import SwiftData
import XCTest
@testable import Vocab

@MainActor
final class LearningCoordinatorTests: XCTestCase {

    func testMeaningSplitterPreservesCommaInsideParentheses() {
        let values = MeaningTextSplitter.split("(배, 기차에) 타다, 내리다，갈아타다")

        XCTAssertEqual(values, ["(배, 기차에) 타다", "내리다", "갈아타다"])
    }

    func testMeaningSplitterPreservesAcademicFieldCommaInsideParentheses() {
        XCTAssertEqual(MeaningTextSplitter.split("(수학, 화학) 공식"), ["(수학, 화학) 공식"])
        XCTAssertEqual(MeaningTextSplitter.split("(수학, 화학) 공식, 방식"), ["(수학, 화학) 공식", "방식"])
    }

    func testRegistrationIgnoresUntouchedRowsOfTheIntakeTable() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        var rows = (0..<20).map { _ in WordDraft() }
        rows[3] = WordDraft(term: "single", meanings: "하나의")
        rows[7] = WordDraft(term: "  ", meanings: " ")

        let result = try coordinator.registerWordsWithSummary(rows, date: testDate)

        XCTAssertEqual(result.words.map(\.term), ["single"])
        XCTAssertThrowsError(try coordinator.registerWordsWithSummary([WordDraft()], date: testDate)) {
            guard case LearningError.termRequired = $0 else { return XCTFail("unexpected \($0)") }
        }
        XCTAssertThrowsError(try coordinator.registerWordsWithSummary([WordDraft(term: "", meanings: "뜻만")], date: testDate)) {
            guard case LearningError.termRequired = $0 else { return XCTFail("unexpected \($0)") }
        }
    }

    func testDailySetPreservesParenthesizedCommaMeaning() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        var values = drafts(count: 100, prefix: "entry")
        values[0] = WordDraft(term: "board", meanings: "(배, 기차에) 타다, 탑승하다")

        try coordinator.saveDailySet(values, date: testDate)

        let word = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first { $0.term == "board" })
        XCTAssertEqual(Set(word.allMeanings.map(\.text)), ["(배, 기차에) 타다", "탑승하다"])
    }

    func testSOTEditPreservesParenthesizedCommaMeaning() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "entry"), date: testDate)
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first { $0.term == "entry-0" })

        try coordinator.updateWord(word, term: "entry-0", meaningsText: "기존뜻, (배, 기차에) 타다")

        XCTAssertEqual(Set(word.allMeanings.map(\.text)), ["기존뜻", "(배, 기차에) 타다"])
    }

    func testLooseWordPreservesParenthesizedCommaMeaning() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)

        let word = try coordinator.addLooseWord(term: "board", meaningsText: "(배, 기차에) 타다, 탑승하다", date: testDate)

        XCTAssertEqual(Set(word.allMeanings.map(\.text)), ["(배, 기차에) 타다", "탑승하다"])
    }

    func testPasteParserPreservesHyphenatedTermAndMultipleMeanings() throws {
        let drafts = try DailyIntakePasteParser.parse(
            """
            ```markdown
            0001-well-known-널리 알려진
            0526-teenager-10대
            10001-long-term-장기간의
            sample\t표본, 예시
            ```
            """
        )

        XCTAssertEqual(drafts.count, 4)
        XCTAssertEqual(drafts[0].term, "well-known")
        XCTAssertEqual(drafts[0].meanings, "널리 알려진")
        XCTAssertEqual(drafts[1].term, "teenager")
        XCTAssertEqual(drafts[1].meanings, "10대")
        XCTAssertEqual(drafts[2].term, "long-term")
        XCTAssertEqual(drafts[2].meanings, "장기간의")
        XCTAssertEqual(drafts[3].term, "sample")
        XCTAssertEqual(drafts[3].meanings, "표본, 예시")
    }

    func testPasteParserAcceptsFullwidthParenthesizedMeaningStart() throws {
        let drafts = try DailyIntakePasteParser.parse("0001-board-（배, 기차에） 타다")

        XCTAssertEqual(drafts.count, 1)
        XCTAssertEqual(drafts[0].term, "board")
        XCTAssertEqual(drafts[0].meanings, "（배, 기차에） 타다")
        XCTAssertEqual(MeaningTextSplitter.split(drafts[0].meanings), ["（배, 기차에） 타다"])
    }

    func testPasteParserHandlesLargePastedTextWithHyphenatedTerms() throws {
        let input = (0..<10_000).map { index in
            String(format: "%04d-long-term-%d-뜻%d, 추가뜻%d", index + 1, index, index, index)
        }.joined(separator: "\n")

        let drafts = try DailyIntakePasteParser.parse(input)

        XCTAssertEqual(drafts.count, 10_000)
        XCTAssertEqual(drafts[0].term, "long-term-0")
        XCTAssertEqual(drafts[9_999].term, "long-term-9999")
        XCTAssertEqual(drafts[9_999].meanings, "뜻9999, 추가뜻9999")
    }

    func testPasteParserHandlesLongInputWithFiveDigitNumbersAndParenthesizedCommas() throws {
        let input = (10_001...12_000).map { number in
            "\(number)-formula-\(number)-(수학, 화학) 공식, 방식"
        }.joined(separator: "\n")

        let drafts = try DailyIntakePasteParser.parse(input)

        XCTAssertEqual(drafts.count, 2_000)
        XCTAssertEqual(drafts.first?.term, "formula-10001")
        XCTAssertEqual(drafts.first?.meanings, "(수학, 화학) 공식, 방식")
        XCTAssertEqual(MeaningTextSplitter.split(drafts[0].meanings), ["(수학, 화학) 공식", "방식"])
        XCTAssertEqual(drafts.last?.term, "formula-12000")
    }

    func testPasteParserHundredLineP95MeetsTarget() throws {
        try requirePerformanceTests()
        let input = (0..<100).map { index in
            String(format: "%04d-long-term-%d-(수학, 화학) 공식, 뜻%d", index + 1, index, index)
        }.joined(separator: "\n")

        let p95 = try percentile95(iterations: 200) {
            let drafts = try DailyIntakePasteParser.parse(input)
            XCTAssertEqual(drafts.count, 100)
        }

        print("PERF paste_parser_100_line_p95_ms=\(p95 * 1000)")
        XCTAssertLessThanOrEqual(p95, 0.010)
    }

    func testGenerateSessionLargeFixtureFillsSessionAndReportsP95() throws {
        try requirePerformanceTests()
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try insertSessionPerformanceFixture(context: context, wordCount: 10_000, sessionCount: 10_000, date: testDate)

        let p95 = try percentile95(iterations: 40) {
            let generated = try coordinator.generateSession(mode: .mixed, direction: .enToKo, date: testDate)
            XCTAssertEqual(generated.1.count, 20)
        }

        // Measurement only: the user withdrew the agent-set 300 ms target (#47).
        print("PERF generate_session_mixed_10000_words_10000_sessions_p95_ms=\(p95 * 1000)")
    }

    func testVocabularyRegistrationScalingAtProductionMultiples() throws {
        try requirePerformanceTests()
        for wordCount in [3_379, 6_758, 13_516] {
            let context = try makeContext()
            for index in 0..<wordCount {
                context.insert(WordRecord(term: "fixture-\(index)", createdAt: testDate))
            }
            try context.save()
            let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
            let startedAt = CFAbsoluteTimeGetCurrent()

            try coordinator.registerWords([
                WordDraft(term: "fixture-\(wordCount / 2)", meanings: "검증 뜻"),
                WordDraft(term: "new-at-\(wordCount)", meanings: "신규 뜻")
            ], date: testDate)

            let elapsed = CFAbsoluteTimeGetCurrent() - startedAt
            print("PERF register_words_library_\(wordCount)_ms=\(elapsed * 1_000)")
            XCTAssertLessThan(elapsed, 1.0)
        }
    }

    func testPasteParserRejectsMalformedRow() {
        XCTAssertThrowsError(try DailyIntakePasteParser.parse("형식이 없는 단어 행"))
    }

    func testDailySetAllowsPartialSaveAndCompletesAtOneHundredWords() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)

        let partial = try coordinator.saveDailySet(drafts(count: 99), date: testDate)

        XCTAssertEqual(partial.allItems.count, 99)
        XCTAssertFalse(partial.isComplete)
        XCTAssertNil(partial.completedAt)

        let completed = try coordinator.saveDailySet(drafts(count: 1, prefix: "completion"), date: testDate)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WordRecord>()).count, 100)
        XCTAssertEqual(try context.fetch(FetchDescriptor<DailySetRecord>()).count, 1)
        XCTAssertEqual(completed.allItems.count, 100)
        XCTAssertTrue(completed.isComplete)
        XCTAssertNotNil(completed.completedAt)
    }

    func testDailySetRejectsInputBeyondRemainingCapacity() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 99), date: testDate)

        XCTAssertThrowsError(
            try coordinator.saveDailySet(drafts(count: 2, prefix: "overflow"), date: testDate)
        ) { error in
            guard case LearningError.dailySetExceeds100(let remaining) = error else {
                return XCTFail("Expected remaining-capacity error, got \(error)")
            }
            XCTAssertEqual(remaining, 1)
        }

        let set = try XCTUnwrap(context.fetch(FetchDescriptor<DailySetRecord>()).first)
        XCTAssertEqual(set.allItems.count, 99)
    }

    func testRepeatedHeadwordsReuseSingleWordAndMergeNewMeanings() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let nextDate = ISO8601DateFormatter().date(from: "2026-05-26T01:00:00Z")!
        var firstDay = drafts(count: 100, prefix: "day1")
        firstDay[0] = WordDraft(term: "shared", meanings: "기존뜻")
        var secondDay = drafts(count: 100, prefix: "day2")
        secondDay[10] = WordDraft(term: "shared", meanings: "기존뜻, 새뜻")
        secondDay[11] = WordDraft(term: "SHARED", meanings: "또다른뜻")

        try coordinator.saveDailySet(firstDay, date: testDate)
        try coordinator.saveDailySet(secondDay, date: nextDate)

        let words = try context.fetch(FetchDescriptor<WordRecord>())
        let shared = try XCTUnwrap(words.first { $0.normalizedTerm == "shared" })
        XCTAssertEqual(words.count, 198)
        XCTAssertEqual(Set(shared.allMeanings.map(\.text)), ["기존뜻", "새뜻", "또다른뜻"])

        let secondSet = try XCTUnwrap(context.fetch(FetchDescriptor<DailySetRecord>()).first { $0.seoulDay == "2026-05-26" })
        XCTAssertEqual(secondSet.allItems.count, 100)
        XCTAssertEqual(secondSet.allItems.filter { $0.wordID == shared.id }.count, 2)

        let generated = try coordinator.generateSession(mode: .set, direction: .enToKo, setID: secondSet.id, date: nextDate)
        XCTAssertEqual(generated.1.count, 20)
        XCTAssertEqual(Set(generated.1.map(\.word.id)).count, generated.1.count)
    }

    func testSameDayRegistrationJoinsUnifiedTodayRotation() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.registerWords(drafts(count: 100), date: testDate)

        let bonus = try coordinator.registerWords([
            WordDraft(term: "bonus", meanings: "보충뜻")
        ], date: testDate)[0]

        XCTAssertEqual(try context.fetch(FetchDescriptor<WordRecord>()).count, 101)
        XCTAssertTrue(try context.fetch(FetchDescriptor<DailySetRecord>()).isEmpty)
        XCTAssertEqual(bonus.registrationDay, SeoulCalendar.day(for: testDate))

        var presentedIDs = Set<UUID>()
        for _ in 0..<6 {
            let generated = try coordinator.generateSession(
                mode: .today,
                direction: .enToKo,
                date: testDate
            )
            presentedIDs.formUnion(generated.1.map(\.word.id))
        }
        XCTAssertTrue(presentedIDs.contains(bonus.id))
    }

    func testLooseWordCanBeTestedWithoutDailySet() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let loose = try coordinator.addLooseWord(term: "bonus", meaningsText: "보충뜻", date: testDate)

        let generated = try coordinator.generateSession(mode: .loose, direction: .enToKo, date: testDate)

        XCTAssertEqual(generated.1.map(\.word.id), [loose.id])
        XCTAssertTrue(generated.0.wasReduced)
        XCTAssertEqual(generated.0.modeRaw, SessionMode.loose.rawValue)
    }

    func testLooseWordsCanBeBatchSavedAndMergeDuplicateMeanings() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        _ = try coordinator.addLooseWord(term: "alpha", meaningsText: "기존뜻", date: testDate)

        let saved = try coordinator.addLooseWords([
            WordDraft(term: "ALPHA", meanings: "기존뜻, 새뜻"),
            WordDraft(term: "beta", meanings: "두번째뜻")
        ], date: testDate)

        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WordRecord>()).count, 2)
        let alpha = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first { $0.normalizedTerm == "alpha" })
        XCTAssertEqual(Set(alpha.activeMeanings.map(\.text)), ["기존뜻", "새뜻"])
        XCTAssertTrue(try context.fetch(FetchDescriptor<DailySetItemRecord>()).isEmpty)
    }

    func testVocabularyRegistrationAcceptsMoreThanOneHundredWithoutCreatingSetRecords() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)

        let saved = try coordinator.registerWords(drafts(count: 137), date: testDate)

        XCTAssertEqual(saved.count, 137)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 137)
        XCTAssertTrue(try context.fetch(FetchDescriptor<DailySetRecord>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<DailySetItemRecord>()).isEmpty)
    }

    func testVocabularyRegistrationSummaryExplainsWhyOneHundredRowsCreateNinetyEightWords() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.registerWords([
            WordDraft(term: "lot", meanings: "많음"),
            WordDraft(term: "perspiration", meanings: "땀")
        ], date: testDate)
        let laterDate = testDate.addingTimeInterval(86_400)
        var intake = drafts(count: 98, prefix: "new")
        intake.append(WordDraft(term: "LOT", meanings: "많음, 몫, 운명"))
        intake.append(WordDraft(term: "perspiration", meanings: "땀, 노력"))

        let result = try coordinator.registerWordsWithSummary(intake, date: laterDate)

        XCTAssertEqual(result.inputRowCount, 100)
        XCTAssertEqual(result.words.count, 100)
        XCTAssertEqual(result.createdHeadwordCount, 98)
        XCTAssertEqual(result.matchedExistingHeadwordCount, 2)
        XCTAssertEqual(result.duplicateInputRowCount, 0)
        XCTAssertEqual(result.meaningsAddedToExistingHeadwords, 3)
        XCTAssertEqual(
            VocabularyRegistrationFeedback.successMessage(for: result),
            "입력 100개를 모두 처리했습니다. 신규 표제어 98개 · 기존 표제어와 통합 2개 · 기존 표제어에 새 뜻 추가 3개. 기존 표제어는 최초 등록일에 유지되며, 이번 저장으로 현재 등록일 그룹에 신규 98개가 추가됩니다."
        )
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 100)
        XCTAssertEqual(
            try context.fetch(FetchDescriptor<WordRecord>()).filter {
                $0.registrationDay == SeoulCalendar.day(for: laterDate)
            }.count,
            98
        )
    }

    func testVocabularyRegistrationSummaryCountsRepeatedInputRows() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)

        let result = try coordinator.registerWordsWithSummary([
            WordDraft(term: "alpha", meanings: "첫 뜻"),
            WordDraft(term: "ALPHA", meanings: "둘째 뜻"),
            WordDraft(term: "beta", meanings: "세번째 뜻")
        ], date: testDate)

        XCTAssertEqual(result.inputRowCount, 3)
        XCTAssertEqual(result.words.count, 2)
        XCTAssertEqual(result.createdHeadwordCount, 2)
        XCTAssertEqual(result.matchedExistingHeadwordCount, 0)
        XCTAssertEqual(result.duplicateInputRowCount, 1)
        XCTAssertEqual(result.meaningsAddedToExistingHeadwords, 0)
        XCTAssertEqual(
            VocabularyRegistrationFeedback.successMessage(for: result),
            "입력 3개를 모두 처리했습니다. 신규 표제어 2개 · 입력 내 중복 행 통합 1개. 기존 표제어는 최초 등록일에 유지되며, 이번 저장으로 현재 등록일 그룹에 신규 2개가 추가됩니다."
        )
    }

    func testDuplicateRegistrationPreservesFirstDateRevisionAndStatusEvenForNewMeaning() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let original = try coordinator.registerWords([
            WordDraft(term: "formula", meanings: "공식")
        ], date: testDate)[0]
        original.statusRaw = "mastered"
        try context.save()
        let revisionBoundary = original.updatedAt
        let laterDate = testDate.addingTimeInterval(86_400 * 10)

        _ = try coordinator.registerWords([
            WordDraft(term: "FORMULA", meanings: "공식")
        ], date: laterDate)

        XCTAssertEqual(original.statusRaw, "mastered")
        XCTAssertEqual(original.createdAt, testDate)
        XCTAssertEqual(original.updatedAt, revisionBoundary)

        _ = try coordinator.registerWords([
            WordDraft(term: "formula", meanings: "공식, 방식")
        ], date: laterDate)

        XCTAssertEqual(original.statusRaw, "mastered")
        XCTAssertEqual(original.createdAt, testDate)
        XCTAssertEqual(original.updatedAt, revisionBoundary)
        XCTAssertEqual(Set(original.activeMeanings.map(\.text)), ["공식", "방식"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 1)
    }

    func testTodaySessionUsesMostRecentRegistrationDayWithoutLegacySet() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.registerWords(drafts(count: 20, prefix: "older"), date: testDate)
        let latestDate = testDate.addingTimeInterval(86_400)
        try coordinator.registerWords(drafts(count: 20, prefix: "latest"), date: latestDate)

        let result = try coordinator.generateSession(
            mode: .today,
            direction: .enToKo,
            date: latestDate
        )

        XCTAssertEqual(result.1.count, 20)
        XCTAssertTrue(result.1.allSatisfy { $0.word.term.hasPrefix("latest-") })
        XCTAssertTrue(try context.fetch(FetchDescriptor<DailySetRecord>()).isEmpty)
    }

    func testMeaningUnionMergeKeepsConsolidationEvidenceAfterAttemptReplay() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let word = try coordinator.registerWords([
            WordDraft(term: "durable", meanings: "지속적인")
        ], date: testDate)[0]
        let originalMeaningID = try XCTUnwrap(word.activeMeanings.first?.id)
        let answerDays = (1...2).map { dayOffset in
            let answeredAt = testDate.addingTimeInterval(86_400 * Double(dayOffset))
            appendCorrectEnToKoAttempt(to: word, answer: "지속적인", meaningID: originalMeaningID, at: answeredAt, context: context)
            return SeoulCalendar.day(for: answeredAt)
        }
        XCTAssertTrue(coordinator.recomputeReviewState(for: word).isEmpty)
        XCTAssertEqual(word.statusRaw, VocabularyLearningStatus.consolidating.rawValue)
        let revisionBoundary = word.updatedAt

        let mergeDate = testDate.addingTimeInterval(86_400 * 3)
        let summary = try coordinator.registerWordsWithSummary([
            WordDraft(term: "durable", meanings: "지속적인, 내구성 있는")
        ], date: mergeDate)
        XCTAssertTrue(coordinator.recomputeReviewState(for: word).isEmpty)

        XCTAssertEqual(summary.meaningsAddedToExistingHeadwords, 1)
        XCTAssertEqual(word.updatedAt, revisionBoundary)
        XCTAssertEqual(word.statusRaw, VocabularyLearningStatus.consolidating.rawValue)
        let originalMeaning = try XCTUnwrap(word.activeMeanings.first { $0.id == originalMeaningID })
        let addedMeaning = try XCTUnwrap(word.activeMeanings.first { $0.id != originalMeaningID })
        XCTAssertEqual(originalMeaning.successDays, answerDays)
        XCTAssertTrue(addedMeaning.successDays.isEmpty)

        let addedMeaningAnsweredAt = testDate.addingTimeInterval(86_400 * 4)
        appendCorrectEnToKoAttempt(to: word, answer: "내구성 있는", meaningID: addedMeaning.id, at: addedMeaningAnsweredAt, context: context)
        XCTAssertTrue(coordinator.recomputeReviewState(for: word).isEmpty)

        XCTAssertEqual(addedMeaning.successDays, [SeoulCalendar.day(for: addedMeaningAnsweredAt)])
        XCTAssertEqual(originalMeaning.successDays, answerDays)
        XCTAssertEqual(word.statusRaw, VocabularyLearningStatus.consolidating.rawValue)
    }

    func testSOTMeaningEditStillInvalidatesEarlierEvidence() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let word = try coordinator.registerWords([
            WordDraft(term: "revision", meanings: "개정")
        ], date: testDate)[0]
        let meaningID = try XCTUnwrap(word.activeMeanings.first?.id)
        for dayOffset in 1...2 {
            let answeredAt = testDate.addingTimeInterval(86_400 * Double(dayOffset))
            appendCorrectEnToKoAttempt(to: word, answer: "개정", meaningID: meaningID, at: answeredAt, context: context)
        }
        XCTAssertTrue(coordinator.recomputeReviewState(for: word).isEmpty)
        XCTAssertEqual(word.statusRaw, VocabularyLearningStatus.consolidating.rawValue)
        let previousBoundary = word.updatedAt

        try coordinator.updateWord(word, term: "revision", meaningsText: "수정판")
        XCTAssertTrue(coordinator.recomputeReviewState(for: word).isEmpty)

        XCTAssertGreaterThan(word.updatedAt, previousBoundary)
        XCTAssertEqual(word.statusRaw, VocabularyLearningStatus.active.rawValue)
        XCTAssertTrue(word.activeMeanings.allSatisfy(\.successDays.isEmpty))
    }

    func testMixedSessionExcludesFutureRegisteredWordsWithoutLegacySets() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.registerWords(drafts(count: 30, prefix: "eligible"), date: testDate)
        let futureDate = testDate.addingTimeInterval(86_400 * 10)
        let futureWords = try coordinator.registerWords(drafts(count: 30, prefix: "future"), date: futureDate)
        for word in futureWords {
            word.reviewState?.failureCheck = 3
            word.reviewState?.activePriority = 3
        }
        try context.save()

        let result = try coordinator.generateSession(
            mode: .mixed,
            direction: .enToKo,
            date: testDate
        )

        XCTAssertEqual(result.1.count, 20)
        XCTAssertTrue(result.1.allSatisfy { $0.word.term.hasPrefix("eligible-") })
    }

    func testLooseWordBatchValidationIsAtomic() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)

        XCTAssertThrowsError(try coordinator.addLooseWords([
            WordDraft(term: "valid", meanings: "정상"),
            WordDraft(term: "invalid", meanings: "")
        ], date: testDate))

        XCTAssertTrue(try context.fetch(FetchDescriptor<WordRecord>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<MeaningRecord>()).isEmpty)
    }

    func testLooseSessionExcludesSetWordsAndPrioritizesUnseenWords() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let looseWords = try (0..<21).map { index in
            try coordinator.addLooseWord(term: "loose-\(index)", meaningsText: "낱개뜻-\(index)", date: testDate)
        }

        let first = try coordinator.generateSession(mode: .loose, direction: .enToKo, date: testDate)
        let firstIDs = Set(first.1.map(\.word.id))
        let unseenID = try XCTUnwrap(looseWords.first { !firstIDs.contains($0.id) }?.id)
        let second = try coordinator.generateSession(mode: .loose, direction: .enToKo, date: testDate)

        XCTAssertEqual(first.1.count, 20)
        XCTAssertEqual(firstIDs.count, 20)
        XCTAssertTrue(first.1.allSatisfy { $0.word.term.hasPrefix("loose-") })
        XCTAssertEqual(second.1.count, 20)
        XCTAssertTrue(second.1.contains { $0.word.id == unseenID })
        XCTAssertTrue(second.1.allSatisfy { $0.word.term.hasPrefix("loose-") })
    }

    func testEmptyLoosePoolDoesNotPersistSession() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)

        XCTAssertThrowsError(
            try coordinator.generateSession(mode: .loose, direction: .enToKo, date: testDate)
        )
        XCTAssertTrue(try context.fetch(FetchDescriptor<TestSessionRecord>()).isEmpty)
    }

    func testLooseDuplicateHeadwordMergesMeaningsWithoutAddingSetItem() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let existing = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first { $0.term == "term-0" })
        let beforeItemCount = try context.fetch(FetchDescriptor<DailySetItemRecord>()).count

        let result = try coordinator.addLooseWord(term: "TERM-0", meaningsText: "뜻-0, 보충뜻", date: testDate)

        XCTAssertEqual(result.id, existing.id)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WordRecord>()).count, 100)
        XCTAssertEqual(try context.fetch(FetchDescriptor<DailySetItemRecord>()).count, beforeItemCount)
        XCTAssertEqual(Set(existing.allMeanings.map(\.text)), ["뜻-0", "보충뜻"])
    }

    func testMultipleChoiceSessionBuildsFourUniqueChoicesAndJudgesBothDirections() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)

        let enToKo = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate, format: .multipleChoice)

        XCTAssertEqual(enToKo.0.questionFormatRaw, QuestionFormat.multipleChoice.rawValue)
        XCTAssertEqual(enToKo.1.count, 20)
        let first = try XCTUnwrap(enToKo.1.first)
        XCTAssertEqual(first.format, .multipleChoice)
        XCTAssertEqual(first.choices.count, 4)
        XCTAssertEqual(first.choices.filter(\.isCorrect).count, 1)
        XCTAssertEqual(Set(first.choices.map(\.label)).count, 4)
        let correct = try XCTUnwrap(first.choices.first(where: \.isCorrect))
        let wrong = try XCTUnwrap(first.choices.first(where: { !$0.isCorrect }))
        XCTAssertEqual(coordinator.judge(answer: correct.id.uuidString, for: first).automaticResult, .correct)
        XCTAssertEqual(coordinator.judge(answer: wrong.id.uuidString, for: first).automaticResult, .incorrect)

        let koToEn = try coordinator.generateSession(mode: .today, direction: .koToEn, date: testDate, format: .multipleChoice)
        let koToEnQuestion = try XCTUnwrap(koToEn.1.first)
        XCTAssertEqual(koToEnQuestion.choices.filter(\.isCorrect).first?.label, koToEnQuestion.word.term)
        XCTAssertEqual(coordinator.judge(answer: try XCTUnwrap(koToEnQuestion.choices.first(where: \.isCorrect)).id.uuidString, for: koToEnQuestion).automaticResult, .correct)
    }

    func testKoreanToEnglishPromptRotatesAcrossCoreMeaningsBetweenSessions() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let word = try coordinator.addLooseWord(term: "board", meaningsText: "판자, 탑승하다, 위원회", date: testDate)
        let meaningTexts = Set(word.activeMeanings.map(\.text))
        XCTAssertEqual(meaningTexts.count, 3)

        var shown = Set<String>()
        for _ in 0..<40 {
            let (_, questions) = try coordinator.generateSession(mode: .today, direction: .koToEn, date: testDate)
            let question = try XCTUnwrap(questions.first)
            XCTAssertTrue(meaningTexts.contains(question.prompt))
            shown.insert(question.prompt)
        }

        XCTAssertEqual(shown, meaningTexts)
    }

    func testKoreanToEnglishPromptIsStableForSeedAndSkipsBlankAndNonCoreMeanings() throws {
        let word = WordRecord(term: "board", createdAt: testDate)
        word.appendMeaning(MeaningRecord(text: "판자"))
        word.appendMeaning(MeaningRecord(text: "   "))
        word.appendMeaning(MeaningRecord(text: "보충", isCore: false))

        for seed in UInt64(0)..<8 {
            XCTAssertEqual(word.koreanPromptMeaning(seed: seed)?.text, "판자")
        }
        let question = SessionQuestion(word: word, direction: .koToEn, format: .typed, index: 0, choices: [], promptSeed: 5)
        XCTAssertEqual(question.prompt, "판자")
        XCTAssertNil(WordRecord(term: "empty", createdAt: testDate).koreanPromptMeaning(seed: 1))
    }

    func testMultipleChoiceDistractorsVaryBetweenSessions() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)

        let first = try XCTUnwrap(coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate, format: .multipleChoice).1.first)
        let second = try XCTUnwrap(coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate, format: .multipleChoice).1.first)
        let firstDistractors = Set(first.choices.filter { !$0.isCorrect }.map(\.label))
        let secondDistractors = Set(second.choices.filter { !$0.isCorrect }.map(\.label))

        XCTAssertNotEqual(firstDistractors, secondDistractors)
    }

    func testMultipleChoiceSessionSkipsQuestionsWhenDistractorsAreInsufficient() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        _ = try coordinator.addLooseWord(term: "alpha", meaningsText: "공통뜻", date: testDate)
        _ = try coordinator.addLooseWord(term: "beta", meaningsText: "공통뜻", date: testDate)
        _ = try coordinator.addLooseWord(term: "gamma", meaningsText: "다른뜻", date: testDate)

        XCTAssertThrowsError(
            try coordinator.generateSession(mode: .loose, direction: .enToKo, date: testDate, format: .multipleChoice)
        )
        XCTAssertTrue(try context.fetch(FetchDescriptor<TestSessionRecord>()).isEmpty)
    }

    func testMultipleChoiceCorrectRelievesReviewAndAddsMasterySuccessDay() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let generated = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate, format: .multipleChoice)
        let question = try XCTUnwrap(generated.1.first)
        question.word.reviewState?.activePriority = 1
        let correct = try XCTUnwrap(question.choices.first(where: \.isCorrect))

        try coordinator.commit(
            answer: correct.id.uuidString,
            result: .correct,
            automatic: .correct,
            matchedMeaningID: correct.matchedMeaningID,
            question: question,
            session: generated.0,
            date: testDate
        )

        XCTAssertEqual(question.word.reviewState?.enToKoStreak, 1)
        XCTAssertEqual(question.word.activeMeanings.flatMap(\.successDays), [SeoulCalendar.day(for: testDate)])
        let attempt = try XCTUnwrap(context.fetch(FetchDescriptor<AttemptRecord>()).first)
        XCTAssertEqual(attempt.questionFormatRaw, QuestionFormat.multipleChoice.rawValue)
        XCTAssertEqual(attempt.submittedAnswer, correct.label)
    }

    func testMultipleChoiceEnglishToKoreanOnlyReachesConsolidationAcrossTwoDays() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        let meaning = try XCTUnwrap(word.activeMeanings.first)

        for dayOffset in 0..<2 {
            let answeredAt = testDate.addingTimeInterval(TimeInterval(dayOffset) * 86_400)
            let attempt = AttemptRecord(
                directionRaw: PracticeDirection.enToKo.rawValue,
                modeRaw: SessionMode.mixed.rawValue,
                sessionID: UUID(),
                questionIndex: 0,
                seoulDay: SeoulCalendar.day(for: answeredAt),
                prompt: word.term,
                submittedAnswer: meaning.text,
                automaticJudgementRaw: FinalResult.correct.rawValue,
                finalJudgementRaw: FinalResult.correct.rawValue,
                matchedMeaningID: meaning.id,
                answeredAt: answeredAt,
                questionFormatRaw: QuestionFormat.multipleChoice.rawValue
            )
            attempt.word = word
            word.appendAttempt(attempt)
            context.insert(attempt)
        }

        XCTAssertTrue(coordinator.recomputeReviewState(for: word).isEmpty)
        XCTAssertEqual(word.statusRaw, VocabularyLearningStatus.consolidating.rawValue)
        XCTAssertEqual(Set(meaning.successDays).count, 2)
        XCTAssertTrue(word.reviewState?.koToEnSuccessDays.isEmpty == true)
    }

    func testReviewSessionRevalidatesMasteredWordAndWrongAnswerReactivatesIt() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        let meaning = try XCTUnwrap(word.activeMeanings.first)
        let masteredAt = testDate.addingTimeInterval(-40 * 86_400)
        meaning.successDays = [
            SeoulCalendar.day(for: masteredAt.addingTimeInterval(-2 * 86_400)),
            SeoulCalendar.day(for: masteredAt.addingTimeInterval(-86_400)),
            SeoulCalendar.day(for: masteredAt)
        ]
        word.learningStatus = .consolidating
        word.reviewState?.lastTestedAt = masteredAt

        let generated = try coordinator.generateSession(
            mode: .review,
            direction: .enToKo,
            date: testDate
        )
        let question = try XCTUnwrap(generated.1.first { $0.word.id == word.id })
        try coordinator.commit(
            answer: "오답",
            result: .incorrect,
            automatic: .incorrect,
            matchedMeaningID: nil,
            question: question,
            session: generated.0,
            date: testDate
        )

        XCTAssertEqual(word.statusRaw, "active")
        XCTAssertGreaterThanOrEqual(word.reviewState?.activePriority ?? 0, 1)
        XCTAssertEqual(word.reviewState?.latestWrongAt, testDate)
    }

    func testReviewSessionUsesOldestDueMasteredWordsUpToCeiling() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let masteredWords = Array(try context.fetch(FetchDescriptor<WordRecord>()).prefix(12))
        try makeDueForMaintenance(masteredWords)
        try context.save()

        let generated = try coordinator.generateSession(mode: .review, direction: .enToKo, date: testDate)
        let masteredIDs = Set(masteredWords.map(\.id))
        let selectedMasteredIDs = generated.1.map(\.word.id).filter(masteredIDs.contains)
        let expectedOldestIDs = Set(masteredWords.suffix(10).map(\.id))

        XCTAssertEqual(selectedMasteredIDs.count, 10)
        XCTAssertEqual(Set(selectedMasteredIDs), expectedOldestIDs)
    }

    func testReviewSessionRaisesMaintenanceToCeilingForLargeBacklog() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let dueWords = Array(try context.fetch(FetchDescriptor<WordRecord>()).prefix(20))
        try makeDueForMaintenance(dueWords)
        try context.save()

        let generated = try coordinator.generateSession(mode: .review, direction: .enToKo, date: testDate)
        let dueIDs = Set(dueWords.map(\.id))

        XCTAssertEqual(generated.1.count, 20)
        XCTAssertEqual(generated.1.filter { dueIDs.contains($0.word.id) }.count, 10)
    }

    func testReviewSessionHonorsReservedMaintenanceWhenActiveReviewIsFull() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let words = try context.fetch(FetchDescriptor<WordRecord>())
        let dueWords = Array(words.prefix(20))
        let reviewWords = Array(words.dropFirst(20).prefix(20))
        try makeDueForMaintenance(dueWords)
        for word in reviewWords {
            word.reviewState?.failureCheck = 1
            word.reviewState?.activePriority = 1
        }
        try context.save()

        let generated = try coordinator.generateSession(mode: .review, direction: .enToKo, date: testDate)
        let dueIDs = Set(dueWords.map(\.id))
        let reviewIDs = Set(reviewWords.map(\.id))

        XCTAssertEqual(generated.1.count, 20)
        XCTAssertEqual(generated.1.filter { dueIDs.contains($0.word.id) }.count, 10)
        XCTAssertEqual(generated.1.filter { reviewIDs.contains($0.word.id) }.count, 10)
    }

    func testReviewSessionBackfillsLeftoverSlotsWithDueMaintenance() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 12), date: testDate)
        let dueWords = Array(try context.fetch(FetchDescriptor<WordRecord>()).prefix(8))
        try makeDueForMaintenance(dueWords)
        try context.save()

        let generated = try coordinator.generateSession(mode: .review, direction: .enToKo, date: testDate)
        let dueIDs = Set(dueWords.map(\.id))

        XCTAssertEqual(generated.1.count, 12)
        XCTAssertEqual(generated.1.filter { dueIDs.contains($0.word.id) }.count, 8)
    }

    private func makeDueForMaintenance(_ words: [WordRecord]) throws {
        for (index, word) in words.enumerated() {
            let lastTestedAt = testDate.addingTimeInterval(-TimeInterval(20 + index) * 86_400)
            word.statusRaw = "mastered"
            word.reviewState?.lastTestedAt = lastTestedAt
            let meaning = try XCTUnwrap(word.activeMeanings.first)
            meaning.successDays = (1...3).map { offset in
                SeoulCalendar.day(for: lastTestedAt.addingTimeInterval(-TimeInterval(offset) * 86_400))
            }
        }
    }

    func testMixedSessionCapsMaintenanceAtTwoWords() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let masteredWords = Array(try context.fetch(FetchDescriptor<WordRecord>()).prefix(5))

        for (index, word) in masteredWords.enumerated() {
            let lastTestedAt = testDate.addingTimeInterval(-TimeInterval(20 + index) * 86_400)
            word.statusRaw = "mastered"
            word.reviewState?.lastTestedAt = lastTestedAt
            let meaning = try XCTUnwrap(word.activeMeanings.first)
            meaning.successDays = (1...3).map { offset in
                SeoulCalendar.day(for: lastTestedAt.addingTimeInterval(-TimeInterval(offset) * 86_400))
            }
        }
        try context.save()

        let generated = try coordinator.generateSession(mode: .mixed, direction: .enToKo, date: testDate)
        let masteredIDs = Set(masteredWords.map(\.id))

        XCTAssertEqual(generated.1.count, 20)
        XCTAssertEqual(generated.1.filter { masteredIDs.contains($0.word.id) }.count, 2)
        XCTAssertEqual(generated.1.filter { $0.word.statusRaw == "active" }.count, 18)
    }

    func testMixedSessionIncludesPromotionDueWordDespiteUnseenBroadPool() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let firstSuccessDate = testDate.addingTimeInterval(-86_400)
        try coordinator.saveDailySet(drafts(count: 100), date: firstSuccessDate)
        let promotionWord = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        let meaning = try XCTUnwrap(promotionWord.activeMeanings.first)
        meaning.successDays = [SeoulCalendar.day(for: firstSuccessDate)]
        promotionWord.reviewState?.presentationCount = 1
        promotionWord.reviewState?.lastPresentedAt = firstSuccessDate
        try context.save()

        let generated = try coordinator.generateSession(
            mode: .mixed,
            direction: .enToKo,
            date: testDate
        )

        XCTAssertTrue(generated.1.contains { $0.word.id == promotionWord.id })
        XCTAssertEqual(generated.1.count, 20)
    }

    func testMaintenanceIntervalRestartsFromPostFailureEvidence() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let registrationDate = testDate.addingTimeInterval(-40 * 86_400)
        try coordinator.saveDailySet(drafts(count: 100), date: registrationDate)
        let relearnedWord = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        let meaning = try XCTUnwrap(relearnedWord.activeMeanings.first)
        let failureDate = testDate.addingTimeInterval(-10 * 86_400)
        let lastSuccessDate = testDate.addingTimeInterval(-8 * 86_400)
        meaning.successDays = [
            -35, -34, -33, -32, -31, -9, -8
        ].map { offset in
            SeoulCalendar.day(for: testDate.addingTimeInterval(TimeInterval(offset) * 86_400))
        }
        relearnedWord.statusRaw = "mastered"
        relearnedWord.reviewState?.latestWrongAt = failureDate
        relearnedWord.reviewState?.lastTestedAt = lastSuccessDate
        try context.save()

        let generated = try coordinator.generateSession(
            mode: .review,
            direction: .enToKo,
            date: testDate
        )

        XCTAssertTrue(generated.1.contains { $0.word.id == relearnedWord.id })
    }

    func testFourMixedSessionsRotateEightyUniqueWordsAcrossTheLibrary() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let previousDate = testDate.addingTimeInterval(-86_400)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "previous"), date: previousDate)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "today"), date: testDate)

        for index in 0..<10 {
            let word = try coordinator.addLooseWord(
                term: "review-\(index)",
                meaningsText: "복습뜻-\(index)",
                date: previousDate
            )
            word.reviewState?.failureCheck = index < 5 ? 3 : 1
            word.reviewState?.activePriority = index < 5 ? 3 : 1
        }
        try context.save()

        var presentedIDs = Set<UUID>()
        for _ in 0..<4 {
            let generated = try coordinator.generateSession(mode: .mixed, direction: .enToKo, date: testDate)
            let sessionIDs = Set(generated.1.map(\.word.id))

            XCTAssertEqual(generated.1.count, 20)
            XCTAssertTrue(presentedIDs.isDisjoint(with: sessionIDs))
            XCTAssertLessThanOrEqual(
                generated.1.filter { $0.word.term.hasPrefix("review-") }.count,
                4
            )
            presentedIDs.formUnion(sessionIDs)
        }
        XCTAssertEqual(presentedIDs.count, 80)
    }

    func testMixedRotationContinuesAcrossSeoulDateBoundary() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let previousDate = testDate.addingTimeInterval(-86_400)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "previous"), date: previousDate)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "today"), date: testDate)

        var firstDayIDs = Set<UUID>()
        for _ in 0..<4 {
            let generated = try coordinator.generateSession(mode: .mixed, direction: .enToKo, date: testDate)
            firstDayIDs.formUnion(generated.1.map(\.word.id))
        }

        let nextDay = testDate.addingTimeInterval(86_400)
        let nextDaySession = try coordinator.generateSession(mode: .mixed, direction: .enToKo, date: nextDay)

        XCTAssertEqual(firstDayIDs.count, 80)
        XCTAssertTrue(firstDayIDs.isDisjoint(with: Set(nextDaySession.1.map(\.word.id))))
    }

    func testTodaySessionPrioritizesWordsNotPreviouslyPresentedThatDay() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)

        let first = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate).0
        let second = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate).0

        XCTAssertEqual(first.wordIDs.count, 20)
        XCTAssertEqual(second.wordIDs.count, 20)
        XCTAssertTrue(Set(first.wordIDs).isDisjoint(with: Set(second.wordIDs)))
    }

    func testGenerateSessionCompactsExpiredSessionsBeforeExposureStats() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let words = try context.fetch(FetchDescriptor<WordRecord>())
        let targetDate = ISO8601DateFormatter().date(from: "2027-01-25T01:00:00Z")!
        context.insert(TestSessionRecord(
            directionRaw: PracticeDirection.enToKo.rawValue,
            modeRaw: SessionMode.today.rawValue,
            seoulDay: "2026-05-25",
            wordIDs: Array(words.prefix(20).map(\.id)),
            wasReduced: false,
            startedAt: targetDate.addingTimeInterval(-220 * 86_400)
        ))
        try context.save()

        let generated = try coordinator.generateSession(mode: .today, direction: .enToKo, date: targetDate)

        XCTAssertEqual(generated.1.count, 20)
        let sessions = try context.fetch(FetchDescriptor<TestSessionRecord>())
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.id, generated.0.id)
    }

    func testReviewSessionPrefersLessPresentedWordsWithinSamePriority() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let words = try context.fetch(FetchDescriptor<WordRecord>())
        for word in words {
            let state = word.reviewState ?? ReviewStateRecord()
            state.failureCheck = 1
            state.activePriority = 1
            word.reviewState = state
        }
        let previouslyPresentedIDs = Array(words.prefix(20).map(\.id))
        context.insert(TestSessionRecord(directionRaw: PracticeDirection.enToKo.rawValue, modeRaw: SessionMode.review.rawValue, seoulDay: "2026-05-24", wordIDs: previouslyPresentedIDs, wasReduced: false, startedAt: testDate.addingTimeInterval(-86_400)))
        try context.save()

        let generated = try coordinator.generateSession(mode: .review, direction: .enToKo, date: testDate)

        XCTAssertEqual(generated.1.count, 20)
        XCTAssertTrue(Set(generated.1.map(\.word.id)).isDisjoint(with: Set(previouslyPresentedIDs)))
    }

    func testSecondReviewOnSameDayDefersTodaysWordsAndCapsTopPriorityTier() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 60), date: testDate)
        let words = try context.fetch(FetchDescriptor<WordRecord>()).sorted { $0.normalizedTerm < $1.normalizedTerm }
        for (index, word) in words.enumerated() {
            let state = word.reviewState ?? ReviewStateRecord()
            state.failureCheck = index < 30 ? 3 : 1
            state.activePriority = index < 30 ? 3 : 1
            word.reviewState = state
        }
        let topTierIDs = Set(words.prefix(30).map(\.id))
        let presentedTodayIDs = Array(words.prefix(10).map(\.id))
        context.insert(TestSessionRecord(directionRaw: PracticeDirection.enToKo.rawValue, modeRaw: SessionMode.review.rawValue, seoulDay: "2026-05-25", wordIDs: presentedTodayIDs, wasReduced: false, startedAt: testDate.addingTimeInterval(-60)))
        try context.save()

        let generated = try coordinator.generateSession(mode: .review, direction: .enToKo, date: testDate)
        let selectedIDs = generated.1.map(\.word.id)

        // 20 unseen top-tier words exist, so before #64 the session held no
        // lower-tier word; now the 14 review slots hold 8 top + 6 lower and
        // the leftover 6 slots continue with the remaining top tier.
        XCTAssertEqual(selectedIDs.count, 20)
        XCTAssertTrue(Set(selectedIDs).isDisjoint(with: Set(presentedTodayIDs)))
        XCTAssertEqual(selectedIDs.filter { !topTierIDs.contains($0) }.count, 6)
    }

    func testReviewSessionCapsInitialFailuresThenUsesPreviousSetBeforeRemainingFailures() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let previousDate = ISO8601DateFormatter().date(from: "2026-05-24T01:00:00Z")!
        try coordinator.saveDailySet(drafts(count: 100, prefix: "previous"), date: previousDate)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "today"), date: testDate)

        let previousWords = try context.fetch(FetchDescriptor<WordRecord>())
            .filter { $0.term.hasPrefix("previous-") }
        for word in previousWords.dropFirst(2) {
            word.statusRaw = "mastered"
        }
        for index in 0..<18 {
            let word = try coordinator.addLooseWord(
                term: "failure-\(index)",
                meaningsText: "실패뜻-\(index)",
                date: testDate
            )
            word.reviewState?.failureCheck = 1
            word.reviewState?.activePriority = 1
        }
        try context.save()

        let generated = try coordinator.generateSession(mode: .review, direction: .enToKo, date: testDate)
        let terms = generated.1.map(\.word.term)

        XCTAssertEqual(terms.count, 20)
        XCTAssertTrue(terms.prefix(14).allSatisfy { $0.hasPrefix("failure-") })
        XCTAssertTrue(terms[14..<16].allSatisfy { $0.hasPrefix("previous-") })
        XCTAssertTrue(terms.suffix(4).allSatisfy { $0.hasPrefix("failure-") })
        XCTAssertFalse(terms.contains { $0.hasPrefix("today-") })
    }

    func testReviewSessionUsesLatestSetAsPreviousSetWhenTodaySetIsMissing() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let olderDate = ISO8601DateFormatter().date(from: "2026-05-24T01:00:00Z")!
        let latestDate = ISO8601DateFormatter().date(from: "2026-05-26T01:00:00Z")!
        let targetDate = ISO8601DateFormatter().date(from: "2026-05-27T01:00:00Z")!
        try coordinator.saveDailySet(drafts(count: 100, prefix: "older"), date: olderDate)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "latest"), date: latestDate)
        for index in 0..<14 {
            let word = try coordinator.addLooseWord(
                term: "failure-\(index)",
                meaningsText: "실패뜻-\(index)",
                date: targetDate
            )
            word.reviewState?.failureCheck = 1
            word.reviewState?.activePriority = 1
        }
        try context.save()

        let generated = try coordinator.generateSession(mode: .review, direction: .enToKo, date: targetDate)
        let terms = generated.1.map(\.word.term)

        XCTAssertEqual(terms.count, 20)
        XCTAssertTrue(terms.prefix(14).allSatisfy { $0.hasPrefix("failure-") })
        XCTAssertTrue(terms.suffix(6).allSatisfy { $0.hasPrefix("latest-") })
        XCTAssertFalse(terms.contains { $0.hasPrefix("older-") })
    }

    func testReviewSessionLimitsPreviousSetToSixWhenFailurePoolIsSmall() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let previousDate = ISO8601DateFormatter().date(from: "2026-05-24T01:00:00Z")!
        try coordinator.saveDailySet(drafts(count: 100, prefix: "previous"), date: previousDate)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "today"), date: testDate)
        for index in 0..<3 {
            let word = try coordinator.addLooseWord(
                term: "failure-\(index)",
                meaningsText: "실패뜻-\(index)",
                date: testDate
            )
            word.reviewState?.failureCheck = 1
            word.reviewState?.activePriority = 1
        }
        try context.save()

        let generated = try coordinator.generateSession(mode: .review, direction: .enToKo, date: testDate)
        let terms = generated.1.map(\.word.term)

        XCTAssertEqual(terms.count, 20)
        XCTAssertEqual(terms.filter { $0.hasPrefix("failure-") }.count, 3)
        XCTAssertEqual(terms.filter { $0.hasPrefix("previous-") }.count, 6)
        XCTAssertEqual(terms.filter { $0.hasPrefix("today-") }.count, 11)
        XCTAssertEqual(Set(generated.1.map(\.word.id)).count, 20)
    }

    func testReviewSessionIgnoresFutureSetsWhenTodaySetIsMissing() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let pastDate = ISO8601DateFormatter().date(from: "2026-05-26T01:00:00Z")!
        let targetDate = ISO8601DateFormatter().date(from: "2026-05-27T01:00:00Z")!
        let futureDate = ISO8601DateFormatter().date(from: "2026-05-28T01:00:00Z")!
        try coordinator.saveDailySet(drafts(count: 100, prefix: "past"), date: pastDate)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "future"), date: futureDate)

        let generated = try coordinator.generateSession(mode: .review, direction: .enToKo, date: targetDate)

        XCTAssertEqual(generated.1.count, 20)
        XCTAssertTrue(generated.1.allSatisfy { $0.word.term.hasPrefix("past-") })
    }

    func testMixedSessionIgnoresFutureSetsInHistoricalBacklog() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let olderDate = ISO8601DateFormatter().date(from: "2026-05-25T01:00:00Z")!
        let latestPastDate = ISO8601DateFormatter().date(from: "2026-05-26T01:00:00Z")!
        let targetDate = ISO8601DateFormatter().date(from: "2026-05-27T01:00:00Z")!
        let futureDate = ISO8601DateFormatter().date(from: "2026-05-28T01:00:00Z")!
        try coordinator.saveDailySet(drafts(count: 100, prefix: "older"), date: olderDate)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "latest-past"), date: latestPastDate)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "future"), date: futureDate)

        let generated = try coordinator.generateSession(mode: .mixed, direction: .enToKo, date: targetDate)
        let terms = generated.1.map(\.word.term)

        XCTAssertEqual(terms.count, 20)
        XCTAssertEqual(Set(generated.1.map(\.word.id)).count, 20)
        XCTAssertFalse(terms.contains { $0.hasPrefix("future-") })
    }

    func testMixedSessionCapsActiveReviewAndFillsBroadRotation() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let nextDate = ISO8601DateFormatter().date(from: "2026-05-26T01:00:00Z")!
        try coordinator.saveDailySet(drafts(count: 100, prefix: "older"), date: testDate)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "today"), date: nextDate)
        let words = try context.fetch(FetchDescriptor<WordRecord>())
        let todayIDs = Set(try XCTUnwrap(context.fetch(FetchDescriptor<DailySetRecord>()).first { $0.seoulDay == "2026-05-26" }).allItems.map(\.wordID))
        for word in words.filter({ todayIDs.contains($0.id) }).prefix(8) {
            let state = word.reviewState ?? ReviewStateRecord()
            state.failureCheck = 1
            state.activePriority = 1
            word.reviewState = state
        }

        let generated = try coordinator.generateSession(mode: .mixed, direction: .enToKo, date: nextDate)
        let selectedIDs = Set(generated.1.map(\.word.id))

        XCTAssertEqual(generated.1.count, 20)
        XCTAssertEqual(generated.1.filter { ($0.word.reviewState?.activePriority ?? 0) > 0 }.count, 4)
        XCTAssertEqual(selectedIDs.count, 20)
    }

    func testOlderUntestedSetCanBeSelectedAfterNewerSetExists() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let nextDate = ISO8601DateFormatter().date(from: "2026-05-26T01:00:00Z")!
        let followingDate = ISO8601DateFormatter().date(from: "2026-05-27T01:00:00Z")!
        try coordinator.saveDailySet(drafts(count: 100, prefix: "older"), date: testDate)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "newer"), date: nextDate)
        let olderSet = try XCTUnwrap(context.fetch(FetchDescriptor<DailySetRecord>()).first { $0.seoulDay == "2026-05-25" })

        let generated = try coordinator.generateSession(mode: .set, direction: .enToKo, setID: olderSet.id, date: nextDate)
        let second = try coordinator.generateSession(mode: .set, direction: .enToKo, setID: olderSet.id, date: followingDate)

        XCTAssertEqual(generated.1.count, 20)
        XCTAssertTrue(generated.1.allSatisfy { $0.word.term.hasPrefix("older-") })
        XCTAssertEqual(second.1.count, 20)
        XCTAssertTrue(Set(generated.1.map(\.word.id)).isDisjoint(with: Set(second.1.map(\.word.id))))
    }

    func testEmptyReviewPoolCombinesPreviousAndLatestRegistrationDays() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let olderDate = ISO8601DateFormatter().date(from: "2026-05-24T01:00:00Z")!
        try coordinator.registerWords(drafts(count: 100, prefix: "older"), date: olderDate)
        try coordinator.registerWords(drafts(count: 100, prefix: "latest"), date: testDate)

        let generated = try coordinator.generateSession(mode: .review, direction: .enToKo, date: testDate.addingTimeInterval(86_400))
        let terms = generated.1.map(\.word.term)

        XCTAssertEqual(terms.count, 20)
        XCTAssertTrue(terms.prefix(6).allSatisfy { $0.hasPrefix("older-") })
        XCTAssertTrue(terms.suffix(14).allSatisfy { $0.hasPrefix("latest-") })
        XCTAssertEqual(try context.fetch(FetchDescriptor<TestSessionRecord>()).count, 1)
    }

    func testRuntimeJudgeAcceptsAnyStoredKoreanMeaning() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        var values = drafts(count: 100, prefix: "entry")
        values[0] = WordDraft(term: "example", meanings: "첫 의미, 둘째 의미, 셋째 의미")
        try coordinator.saveDailySet(values, date: testDate)
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first { $0.term == "example" })
        let question = SessionQuestion(word: word, direction: .enToKo, format: .typed, index: 0, choices: [])

        let result = coordinator.judge(answer: "둘째 의미", for: question)

        XCTAssertEqual(result.automaticResult, .correct)
        XCTAssertEqual(result.matchedMeaningID, question.word.allMeanings.first { $0.text == "둘째 의미" }?.id)
    }

    func testEnglishToKoreanCorrectStreakRemovesWordFromReviewPool() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let generated = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate)
        let question = try XCTUnwrap(generated.1.first)
        let meaningID = try XCTUnwrap(question.word.allMeanings.first?.id)

        try coordinator.commit(answer: "오답", result: .incorrect, automatic: .incorrect, matchedMeaningID: nil, question: question, session: generated.0, date: testDate)
        XCTAssertEqual(question.word.reviewState?.failureCheck, 1)
        XCTAssertEqual(question.word.reviewState?.activePriority, 1)

        for offset in 1...2 {
            let correctDate = testDate.addingTimeInterval(TimeInterval(offset * 60))
            let followupSession = TestSessionRecord(
                directionRaw: PracticeDirection.enToKo.rawValue,
                modeRaw: SessionMode.review.rawValue,
                seoulDay: SeoulCalendar.day(for: correctDate),
                wordIDs: [question.word.id],
                wasReduced: true,
                startedAt: correctDate
            )
            context.insert(followupSession)
            try coordinator.commit(answer: "뜻-0", result: .correct, automatic: .correct, matchedMeaningID: meaningID, question: question, session: followupSession, date: correctDate)
        }

        XCTAssertEqual(question.word.reviewState?.failureCheck, 1)
        XCTAssertEqual(question.word.reviewState?.activePriority, 0)
        let review = try coordinator.generateSession(mode: .review, direction: .enToKo, date: testDate)
        XCTAssertFalse(review.1.contains { $0.word.id == question.word.id })
    }

    func testDelimitedLegacyMeaningCannotEarnAutomaticOrCorrectedMasteryCredit() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let generated = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate)
        let question = try XCTUnwrap(generated.1.first)
        let legacyMeaning = MeaningRecord(text: "첫 의미, 둘째 의미", isCore: true)
        legacyMeaning.word = question.word
        question.word.appendMeaning(legacyMeaning)

        XCTAssertFalse(legacyMeaning.isTrackableCoreMeaning)
        let result = coordinator.judge(answer: "첫 의미, 둘째 의미", for: question)
        XCTAssertEqual(result.automaticResult, .incorrect)

        try coordinator.commit(answer: "사용자 보정", result: .correct, automatic: .incorrect, matchedMeaningID: legacyMeaning.id, question: question, session: generated.0, correction: "oneTimeCorrection", date: testDate)

        XCTAssertTrue(legacyMeaning.successDays.isEmpty)
        XCTAssertEqual(question.word.statusRaw, "active")
    }

    func testParenthesizedCommaMeaningCanBeConfirmedForCorrectionCredit() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        var values = drafts(count: 100, prefix: "entry")
        values[0] = WordDraft(term: "formula", meanings: "(수학, 화학) 공식")
        try coordinator.saveDailySet(values, date: testDate)
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first { $0.term == "formula" })
        let meaning = try XCTUnwrap(word.allMeanings.first)
        let question = SessionQuestion(word: word, direction: .enToKo, format: .typed, index: 0, choices: [])

        XCTAssertTrue(meaning.isTrackableCoreMeaning)
        XCTAssertEqual(word.correctionCandidateMeanings.map(\.text), ["(수학, 화학) 공식"])
        XCTAssertEqual(word.defaultCorrectionMeaningID, meaning.id)
        XCTAssertEqual(coordinator.judge(answer: "(수학, 화학) 공식", for: question).automaticResult, .correct)

        let session = TestSessionRecord(directionRaw: PracticeDirection.enToKo.rawValue, modeRaw: SessionMode.today.rawValue, seoulDay: SeoulCalendar.day(for: testDate), wordIDs: [word.id], wasReduced: true)
        try coordinator.commit(answer: "사용자 보정", result: .correct, automatic: .incorrect, matchedMeaningID: meaning.id, question: question, session: session, correction: "oneTimeCorrection", date: testDate)

        XCTAssertTrue(meaning.successDays.contains(SeoulCalendar.day(for: testDate)))
    }

    func testCorrectionCandidatesFallBackToCoreMeaningWhenLegacyMeaningIsNotTrackable() throws {
        let word = WordRecord(term: "legacy")
        let legacyMeaning = MeaningRecord(text: "첫 의미, 둘째 의미", isCore: true)
        legacyMeaning.word = word
        word.appendMeaning(legacyMeaning)

        XCTAssertFalse(legacyMeaning.isTrackableCoreMeaning)
        XCTAssertEqual(word.correctionCandidateMeanings.map(\.id), [legacyMeaning.id])
        XCTAssertEqual(word.defaultCorrectionMeaningID, legacyMeaning.id)
    }

    func testInvalidMeaningInCompleteSetDoesNotPartiallyInsertWords() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        var invalidDrafts = drafts(count: 100)
        invalidDrafts[99].meanings = "  "

        XCTAssertThrowsError(try coordinator.saveDailySet(invalidDrafts, date: testDate))

        XCTAssertTrue(try context.fetch(FetchDescriptor<WordRecord>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<DailySetRecord>()).isEmpty)
    }

    func testCorrectedKoreanAnswerAdvancesOnlyConfirmedCoreMeaning() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let generated = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate)
        let question = try XCTUnwrap(generated.1.first)
        let originalMeaningID = try XCTUnwrap(question.word.allMeanings.first?.id)
        let secondMeaning = MeaningRecord(text: "추가 뜻", isCore: true)
        secondMeaning.word = question.word
        question.word.appendMeaning(secondMeaning)

        try coordinator.commit(answer: "사용자 보정", result: .correct, automatic: .incorrect, matchedMeaningID: secondMeaning.id, question: question, session: generated.0, correction: "oneTimeCorrection", date: testDate)

        XCTAssertTrue(secondMeaning.successDays.contains(SeoulCalendar.day(for: testDate)))
        XCTAssertTrue(try XCTUnwrap(question.word.allMeanings.first { $0.id == originalMeaningID }).successDays.isEmpty)
    }

    func testMasteredDeletionRecordsAggregateAndTombstonesWord() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let session = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate).0
        let deletedID = try XCTUnwrap(session.wordIDs.first)
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first { $0.id == deletedID })
        word.learningStatus = .mastered

        try coordinator.deleteMastered(word)

        XCTAssertNotNil(word.deletedAt)
        XCTAssertEqual(try context.fetch(FetchDescriptor<AnonymousAggregateRecord>()).reduce(0) { $0 + $1.deletedMasteredCount }, 1)
    }

    func testAutomaticMasteryCleanupScrubsIdentityAndCreatesResurrectionTombstones() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let word = try coordinator.registerWords([
            WordDraft(term: "retire-me", meanings: "정리할 뜻")
        ], date: testDate)[0]
        let meaning = try XCTUnwrap(word.activeMeanings.first)
        meaning.successDays = [
            "2026-06-01", "2026-06-08", "2026-06-22", "2026-07-22", "2026-08-21"
        ]
        word.learningStatus = .mastered
        let session = TestSessionRecord(
            directionRaw: PracticeDirection.enToKo.rawValue,
            modeRaw: SessionMode.mixed.rawValue,
            seoulDay: "2026-08-21",
            wordIDs: [word.id],
            wasReduced: true,
            startedAt: testDate
        )
        let dailySet = DailySetRecord(seoulDay: "2026-05-25", createdAt: testDate)
        let setItem = DailySetItemRecord(orderIndex: 0, entryKind: "legacy", wordID: word.id)
        setItem.set = dailySet
        dailySet.appendItem(setItem)
        let attempt = AttemptRecord(
            directionRaw: PracticeDirection.enToKo.rawValue,
            modeRaw: SessionMode.mixed.rawValue,
            sessionID: session.id,
            questionIndex: 0,
            seoulDay: "2026-08-21",
            prompt: word.term,
            submittedAnswer: meaning.text,
            automaticJudgementRaw: FinalResult.correct.rawValue,
            finalJudgementRaw: FinalResult.correct.rawValue,
            matchedMeaningID: meaning.id,
            answeredAt: testDate,
            questionFormatRaw: QuestionFormat.multipleChoice.rawValue
        )
        attempt.word = word
        word.appendAttempt(attempt)
        let memoryAid = MemoryAidCacheRecord(
            wordID: word.id,
            modelRaw: "test-model",
            promptVersion: 1,
            contentSignature: "signature",
            markdown: "identifying content",
            generatedAt: testDate
        )
        context.insert(session)
        context.insert(dailySet)
        context.insert(setItem)
        context.insert(attempt)
        context.insert(memoryAid)
        try context.save()

        let result = try coordinator.normalizeAndRetireMasteredWords(
            now: ISO8601DateFormatter().date(from: "2026-09-01T00:00:00Z")!
        )

        XCTAssertEqual(result, .init(normalizedLegacyCount: 0, retiredCount: 1))
        XCTAssertNotNil(word.deletedAt)
        XCTAssertTrue(word.term.isEmpty)
        XCTAssertTrue(meaning.text.isEmpty)
        XCTAssertTrue(session.wordIDs.isEmpty)
        XCTAssertNotNil(attempt.deletedAt)
        XCTAssertTrue(attempt.seoulDay.isEmpty)
        XCTAssertTrue(attempt.modeRaw.isEmpty)
        XCTAssertTrue(attempt.prompt.isEmpty)
        XCTAssertTrue(attempt.submittedAnswer.isEmpty)
        XCTAssertNotNil(memoryAid.deletedAt)
        XCTAssertTrue(memoryAid.markdown.isEmpty)
        let tombstoneTypes = Set(try context.fetch(FetchDescriptor<RecordTombstone>()).map(\.recordType))
        XCTAssertTrue(["WordRecord", "MeaningRecord", "DailySetItemRecord", "AttemptRecord", "ReviewStateRecord", "MemoryAidCacheRecord"].allSatisfy(tombstoneTypes.contains))
        XCTAssertEqual(try context.fetch(FetchDescriptor<AnonymousAggregateRecord>()).reduce(0) { $0 + $1.deletedMasteredCount }, 1)

        context.delete(session)
        try context.save()
        let snapshot = try VocabSyncSnapshotService.exportSnapshot(context: context)
        let restored = try makeContext()
        try VocabSyncSnapshotService.replaceLocalStore(
            with: snapshot,
            context: restored,
            syncMode: .localOnly
        )
        let restoredAttempt = try XCTUnwrap(restored.fetch(FetchDescriptor<AttemptRecord>()).first)
        XCTAssertNotNil(restoredAttempt.deletedAt)
        XCTAssertTrue(restoredAttempt.prompt.isEmpty)
    }

    func testLegacyMasteredValueMigratesToConsolidationWithoutDeletion() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let word = try coordinator.registerWords([
            WordDraft(term: "legacy", meanings: "기존 값")
        ], date: testDate)[0]
        word.statusRaw = "mastered"
        word.activeMeanings[0].successDays = [
            "2026-06-01", "2026-06-08", "2026-06-22", "2026-07-22", "2026-08-21"
        ]
        try context.save()

        let result = try coordinator.normalizeAndRetireMasteredWords(
            now: ISO8601DateFormatter().date(from: "2026-09-01T00:00:00Z")!
        )

        XCTAssertEqual(result, .init(normalizedLegacyCount: 1, retiredCount: 0))
        XCTAssertEqual(word.learningStatus, .consolidating)
        XCTAssertNil(word.deletedAt)
        XCTAssertEqual(word.term, "legacy")
    }

    func testCleanupScrubsDetachedPreviouslyTombstonedMeaning() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let deletedAt = ISO8601DateFormatter().date(from: "2026-08-01T00:00:00Z")!
        let detached = MeaningRecord(text: "과거 식별 뜻", aliases: ["과거 별칭"])
        detached.deletedAt = deletedAt
        context.insert(detached)
        context.insert(RecordTombstone(
            recordID: detached.id,
            recordType: "MeaningRecord",
            deletedAt: deletedAt
        ))
        try context.save()

        _ = try coordinator.normalizeAndRetireMasteredWords(
            now: ISO8601DateFormatter().date(from: "2026-09-01T00:00:00Z")!
        )

        XCTAssertTrue(detached.text.isEmpty)
        XCTAssertTrue(detached.normalizedText.isEmpty)
        XCTAssertTrue(detached.aliases.isEmpty)
        XCTAssertGreaterThan(detached.updatedAt, deletedAt)
    }

    func testDirectWordDeletionScrubsIdentifyingLearningFacts() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let generated = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate)
        let question = try XCTUnwrap(generated.1.first)

        try coordinator.commit(answer: "오답", result: .incorrect, automatic: .incorrect, matchedMeaningID: nil, question: question, session: generated.0, date: testDate)
        try coordinator.deleteWords([question.word])

        XCTAssertNotNil(question.word.deletedAt)
        XCTAssertTrue(try context.fetch(FetchDescriptor<DailySetItemRecord>()).contains { $0.wordID == question.word.id && $0.deletedAt != nil })
        XCTAssertFalse(try context.fetch(FetchDescriptor<TestSessionRecord>()).flatMap(\.wordIDs).contains(question.word.id))
        let attempt = try XCTUnwrap(context.fetch(FetchDescriptor<AttemptRecord>()).first)
        XCTAssertNotNil(attempt.deletedAt)
        XCTAssertTrue(attempt.prompt.isEmpty)
        XCTAssertTrue(attempt.submittedAnswer.isEmpty)
    }

    func testDiscardDailySetDeletesOnlyWordsUniqueToThatSet() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let nextDate = ISO8601DateFormatter().date(from: "2026-05-26T01:00:00Z")!
        var firstDay = drafts(count: 100, prefix: "day1")
        firstDay[0] = WordDraft(term: "shared", meanings: "공유뜻")
        var secondDay = drafts(count: 100, prefix: "day2")
        secondDay[0] = WordDraft(term: "shared", meanings: "공유뜻, 추가뜻")
        try coordinator.saveDailySet(firstDay, date: testDate)
        try coordinator.saveDailySet(secondDay, date: nextDate)
        let discardedSet = try XCTUnwrap(context.fetch(FetchDescriptor<DailySetRecord>()).first { $0.seoulDay == "2026-05-26" })
        let shared = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first { $0.term == "shared" })

        try coordinator.discardDailySet(discardedSet)

        XCTAssertNotNil(try context.fetch(FetchDescriptor<DailySetRecord>()).first { $0.seoulDay == "2026-05-26" }?.deletedAt)
        XCTAssertNotNil(try context.fetch(FetchDescriptor<WordRecord>()).first { $0.id == shared.id })
        XCTAssertTrue(try context.fetch(FetchDescriptor<WordRecord>()).filter { $0.term.hasPrefix("day2-") }.allSatisfy { $0.deletedAt != nil })
        XCTAssertEqual(try context.fetch(FetchDescriptor<DailySetRecord>()).first { $0.deletedAt == nil }?.allItems.filter { $0.deletedAt == nil }.count, 100)
    }


    func testTodaySessionFallsBackToLatestSetWhenTodaySetIsMissing() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let olderDate = ISO8601DateFormatter().date(from: "2026-05-24T01:00:00Z")!
        let latestDate = ISO8601DateFormatter().date(from: "2026-05-26T01:00:00Z")!
        let targetDate = ISO8601DateFormatter().date(from: "2026-05-27T01:00:00Z")!
        try coordinator.saveDailySet(drafts(count: 100, prefix: "older"), date: olderDate)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "latest"), date: latestDate)

        let generated = try coordinator.generateSession(mode: .today, direction: .enToKo, date: targetDate)

        XCTAssertEqual(generated.1.count, 20)
        XCTAssertTrue(generated.1.allSatisfy { $0.word.term.hasPrefix("latest-") })
    }

    func testSOTWordEditUpdatesCanonicalWordWithoutCreatingDuplicate() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100, prefix: "entry"), date: testDate)
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first { $0.term == "entry-0" })
        let originalID = word.id
        let linkedItem = try XCTUnwrap(context.fetch(FetchDescriptor<DailySetItemRecord>()).first { $0.wordID == originalID })
        let duplicateMeaning = MeaningRecord(text: "뜻-0")
        duplicateMeaning.word = word
        word.appendMeaning(duplicateMeaning)
        try context.save()

        try coordinator.updateWord(word, term: "corrected", meaningsText: "수정뜻, 추가뜻")

        XCTAssertEqual(word.id, originalID)
        XCTAssertEqual(word.term, "corrected")
        XCTAssertEqual(word.normalizedTerm, "corrected")
        XCTAssertEqual(linkedItem.wordID, originalID)
        XCTAssertEqual(Set(word.allMeanings.map(\.text)), ["수정뜻", "추가뜻"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<WordRecord>()).filter { $0.normalizedTerm == "corrected" }.count, 1)
    }

    func testEditingMasteredWordInvalidatesCandidateCaches() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let word = try coordinator.addLooseWord(term: "cached", meaningsText: "캐시", date: testDate)
        let lastTestedAt = testDate.addingTimeInterval(-20 * 86_400)
        word.statusRaw = "mastered"
        word.reviewState?.lastTestedAt = lastTestedAt
        let meaning = try XCTUnwrap(word.activeMeanings.first)
        meaning.successDays = (1...3).map { offset in
            SeoulCalendar.day(for: lastTestedAt.addingTimeInterval(-TimeInterval(offset) * 86_400))
        }
        try context.save()

        let maintenance = try coordinator.generateSession(mode: .review, direction: .enToKo, date: testDate)
        XCTAssertEqual(maintenance.1.map(\.word.id), [word.id])

        try coordinator.updateWord(word, term: "cached", meaningsText: "캐시, 임시 저장")
        let loose = try coordinator.generateSession(mode: .loose, direction: .enToKo, date: testDate)

        XCTAssertEqual(loose.1.map(\.word.id), [word.id])
        XCTAssertEqual(word.statusRaw, "active")
    }

    func testCommitIsAppendOnlyAndDeduplicatesSessionQuestionLogicalKey() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let generated = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate)
        let question = try XCTUnwrap(generated.1.first)

        try coordinator.commit(answer: "오답", result: .incorrect, automatic: .incorrect, matchedMeaningID: nil, question: question, session: generated.0, date: testDate)
        try coordinator.commit(answer: "다른 답", result: .correct, automatic: .correct, matchedMeaningID: question.word.allMeanings.first?.id, question: question, session: generated.0, date: testDate.addingTimeInterval(1))

        let attempts = try context.fetch(FetchDescriptor<AttemptRecord>())
        XCTAssertEqual(attempts.count, 1)
        XCTAssertEqual(attempts.first?.finalJudgementRaw, FinalResult.incorrect.rawValue)
    }

    func testReviewStateCanBeRecomputedFromAttemptFacts() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let generated = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate)
        let question = try XCTUnwrap(generated.1.first)
        try coordinator.commit(answer: "오답", result: .incorrect, automatic: .incorrect, matchedMeaningID: nil, question: question, session: generated.0, date: testDate)
        question.word.reviewState?.failureCheck = 0
        question.word.reviewState?.activePriority = 0

        coordinator.recomputeReviewState(for: question.word)

        XCTAssertEqual(question.word.reviewState?.failureCheck, 1)
        XCTAssertEqual(question.word.reviewState?.activePriority, 1)
        XCTAssertEqual(question.word.reviewState?.latestWrongDirection, PracticeDirection.enToKo.rawValue)
    }

    func testRecomputedPriorityRisesOncePerDayRegardlessOfFailureHistory() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 10), date: testDate)
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        let failures = try ["2026-05-20T00:00:00Z", "2026-05-20T01:00:00Z", "2026-05-21T00:00:00Z"].map {
            try XCTUnwrap(ISO8601DateFormatter().date(from: $0))
        }
        for (index, answeredAt) in failures.enumerated() {
            let attempt = AttemptRecord(directionRaw: PracticeDirection.enToKo.rawValue, modeRaw: SessionMode.review.rawValue, sessionID: UUID(), questionIndex: index, seoulDay: SeoulCalendar.day(for: answeredAt), prompt: "failure-\(index)", submittedAnswer: "오답", automaticJudgementRaw: FinalResult.incorrect.rawValue, finalJudgementRaw: FinalResult.incorrect.rawValue, matchedMeaningID: nil, answeredAt: answeredAt)
            attempt.word = word
            word.appendAttempt(attempt)
            context.insert(attempt)
        }
        try context.save()

        coordinator.recomputeReviewState(for: word)

        XCTAssertEqual(word.reviewState?.failureCheck, 3)
        XCTAssertEqual(word.reviewState?.activePriority, 2)
    }

    func testCompactionEventuallyRemovesOldAttemptsAndSessions() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 100), date: testDate)
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        let now = ISO8601DateFormatter().date(from: "2027-06-01T01:00:00Z")!
        for index in 0..<45 {
            let answeredAt = now.addingTimeInterval(-Double(500 + index) * 86_400)
            let attempt = AttemptRecord(directionRaw: PracticeDirection.enToKo.rawValue, modeRaw: SessionMode.today.rawValue, sessionID: UUID(), questionIndex: index, seoulDay: SeoulCalendar.day(for: answeredAt), prompt: "old-correct-\(index)", submittedAnswer: "답", automaticJudgementRaw: FinalResult.correct.rawValue, finalJudgementRaw: FinalResult.correct.rawValue, matchedMeaningID: nil, answeredAt: answeredAt)
            attempt.word = word
            word.appendAttempt(attempt)
            context.insert(attempt)
        }
        let failedAt = now.addingTimeInterval(-700 * 86_400)
        let oldFailure = AttemptRecord(directionRaw: PracticeDirection.enToKo.rawValue, modeRaw: SessionMode.today.rawValue, sessionID: UUID(), questionIndex: 99, seoulDay: SeoulCalendar.day(for: failedAt), prompt: "expired-failure", submittedAnswer: "오답", automaticJudgementRaw: FinalResult.incorrect.rawValue, finalJudgementRaw: FinalResult.incorrect.rawValue, matchedMeaningID: nil, answeredAt: failedAt)
        oldFailure.word = word
        word.appendAttempt(oldFailure)
        context.insert(oldFailure)
        context.insert(TestSessionRecord(directionRaw: PracticeDirection.enToKo.rawValue, modeRaw: SessionMode.today.rawValue, seoulDay: "2026-01-01", wordIDs: [word.id], wasReduced: true, startedAt: now.addingTimeInterval(-220 * 86_400)))
        context.insert(TestSessionRecord(directionRaw: PracticeDirection.enToKo.rawValue, modeRaw: SessionMode.today.rawValue, seoulDay: "2027-05-01", wordIDs: [word.id], wasReduced: true, startedAt: now.addingTimeInterval(-30 * 86_400)))
        try context.save()

        try coordinator.compactLearningHistory(now: now)

        let attempts = try context.fetch(FetchDescriptor<AttemptRecord>())
        XCTAssertEqual(attempts.count, LearningHistoryRetentionPolicy.recentAttemptLimitPerWord)
        XCTAssertFalse(attempts.contains { $0.prompt == "expired-failure" })
        let sessions = try context.fetch(FetchDescriptor<TestSessionRecord>())
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.seoulDay, "2027-05-01")
    }

    private func requirePerformanceTests() throws {
        let bundlePath = Bundle.main.bundlePath
        guard bundlePath.contains("/performance-build/") else {
            throw XCTSkip("Run via script/measure_intake_performance.sh.")
        }
    }

    private func percentile95(iterations: Int, operation: () throws -> Void) throws -> TimeInterval {
        var durations: [TimeInterval] = []
        durations.reserveCapacity(iterations)
        for _ in 0..<iterations {
            let started = ContinuousClock.now
            try operation()
            let duration = started.duration(to: .now)
            durations.append(Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1_000_000_000_000_000_000)
        }
        durations.sort()
        let index = max(0, min(durations.count - 1, Int((Double(durations.count) * 0.95).rounded(.up)) - 1))
        return durations[index]
    }

    private func insertSessionPerformanceFixture(context: ModelContext, wordCount: Int, sessionCount: Int, date: Date) throws {
        var words: [WordRecord] = []
        words.reserveCapacity(wordCount)

        for index in 0..<wordCount {
            let word = WordRecord(term: "perf-\(index)", createdAt: date)
            let state = ReviewStateRecord()
            if index.isMultiple(of: 7) {
                state.failureCheck = 1
                state.activePriority = 1
            }
            word.reviewState = state
            context.insert(word)
            for meaningIndex in 0..<3 {
                let meaning = MeaningRecord(text: "성능뜻-\(index)-\(meaningIndex)")
                meaning.word = word
                word.appendMeaning(meaning)
                context.insert(meaning)
            }
            words.append(word)
        }

        for setIndex in 0..<(wordCount / 100) {
            let setDate = date.addingTimeInterval(-Double(wordCount / 100 - setIndex) * 86_400)
            let set = DailySetRecord(seoulDay: SeoulCalendar.day(for: setDate), createdAt: setDate)
            for offset in 0..<100 {
                let word = words[setIndex * 100 + offset]
                let item = DailySetItemRecord(orderIndex: offset, entryKind: "newHeadword", wordID: word.id)
                item.set = set
                set.appendItem(item)
                context.insert(item)
            }
            set.completedAt = setDate
            context.insert(set)
        }

        for sessionIndex in 0..<sessionCount {
            let start = (sessionIndex * 17) % max(wordCount - 20, 1)
            let ids = words[start..<(start + 20)].map(\.id)
            let startedAt = date.addingTimeInterval(-Double(sessionIndex % 30) * 60)
            for word in words[start..<(start + 20)] {
                guard let state = word.reviewState else { continue }
                state.presentationCount = (state.presentationCount ?? 0) + 1
                if (state.lastPresentedAt ?? .distantPast) < startedAt {
                    state.lastPresentedAt = startedAt
                }
            }
            context.insert(TestSessionRecord(
                directionRaw: PracticeDirection.enToKo.rawValue,
                modeRaw: SessionMode.mixed.rawValue,
                seoulDay: SeoulCalendar.day(for: startedAt),
                wordIDs: ids,
                wasReduced: false,
                startedAt: startedAt
            ))
        }
        try context.save()
    }

    func testDailyTestProgressCountsEachModeAndResetsAtSeoulMidnight() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        // Seoul midnight on 2026-05-25.
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-05-24T15:00:00Z"))
        let nextMidnight = midnight.addingTimeInterval(86_400)

        @discardableResult
        func insertSession(
            id: UUID = UUID(),
            mode: SessionMode = .mixed,
            direction: PracticeDirection = .enToKo,
            format: QuestionFormat = .typed,
            completedAt: Date?
        ) -> TestSessionRecord {
            let startedAt = (completedAt ?? midnight).addingTimeInterval(-60)
            let session = TestSessionRecord(
                id: id,
                directionRaw: direction.rawValue,
                modeRaw: mode.rawValue,
                seoulDay: SeoulCalendar.day(for: startedAt),
                wordIDs: [],
                wasReduced: true,
                startedAt: startedAt,
                questionFormatRaw: format.rawValue
            )
            session.completedAt = completedAt
            context.insert(session)
            return session
        }

        insertSession(completedAt: midnight.addingTimeInterval(-1))
        insertSession(completedAt: nil)
        let deleted = insertSession(completedAt: midnight.addingTimeInterval(10))
        deleted.deletedAt = midnight.addingTimeInterval(20)
        // Started before midnight, finished exactly at it.
        insertSession(completedAt: midnight)
        let duplicated = insertSession(
            mode: .review,
            direction: .koToEn,
            format: .multipleChoice,
            completedAt: nextMidnight.addingTimeInterval(-1)
        )
        insertSession(id: duplicated.id, mode: .review, completedAt: duplicated.completedAt)
        insertSession(mode: .today, completedAt: midnight.addingTimeInterval(30))
        insertSession(mode: .today, format: .multipleChoice, completedAt: midnight.addingTimeInterval(40))
        try context.save()

        /// Completed tests as [신규, 복습, 혼합].
        func counts(_ date: Date) throws -> [Int] {
            let progress = try coordinator.dailyTestProgress(onDayOf: date)
            XCTAssertEqual(progress.map(\.mode), [.today, .review, .mixed])
            return progress.map(\.completedCount)
        }
        XCTAssertEqual(try counts(midnight), [2, 1, 1])
        XCTAssertEqual(try counts(nextMidnight.addingTimeInterval(-1)), [2, 1, 1])
        XCTAssertEqual(try counts(nextMidnight), [0, 0, 0])

        let session = insertSession(completedAt: nil)
        try coordinator.completeSession(session, date: nextMidnight)
        XCTAssertEqual(try counts(nextMidnight), [0, 0, 1])
        // A retried completion of the same test is still one test.
        try coordinator.completeSession(session, date: nextMidnight.addingTimeInterval(5))
        XCTAssertEqual(try counts(nextMidnight), [0, 0, 1])
    }

    func testDailyTestTargetsFollowTodaysNewWordsAndReviewCandidates() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-05-24T15:00:00Z"))
        let nextMidnight = midnight.addingTimeInterval(86_400)

        func insertWord(_ term: String, createdAt: Date, priority: Int) -> WordRecord {
            let word = WordRecord(term: term, createdAt: createdAt)
            context.insert(word)
            let state = ReviewStateRecord()
            state.activePriority = priority
            context.insert(state)
            word.reviewState = state
            return word
        }
        func targets(_ date: Date) throws -> [DailyTestTarget] {
            try coordinator.dailyTestProgress(onDayOf: date).map(\.target)
        }

        for index in 0..<50 {
            _ = insertWord("new\(index)", createdAt: midnight, priority: index < 41 ? 1 : 0)
        }
        // Neither a deleted nor a consolidating word is a review candidate.
        for index in 0..<10 {
            let word = insertWord("old\(index)", createdAt: midnight.addingTimeInterval(-1), priority: 1)
            if index.isMultiple(of: 2) {
                word.deletedAt = midnight
            } else {
                word.learningStatus = .consolidating
            }
        }
        try context.save()

        // 41 candidates allow 5 review tests; Mixed takes the rest.
        XCTAssertEqual(try targets(midnight), [
            DailyTestTarget(minimum: 5, recommended: 5),
            DailyTestTarget(minimum: 5, recommended: 5),
            DailyTestTarget(minimum: 3, recommended: 4)
        ])
        XCTAssertEqual(try targets(nextMidnight), [
            DailyTestTarget(minimum: 0, recommended: 0),
            DailyTestTarget(minimum: 5, recommended: 5),
            DailyTestTarget(minimum: 8, recommended: 9)
        ])
    }

    func testDailyTestTargetsStayFixedUntilNewWordsAreRegistered() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-05-24T15:00:00Z"))
        let yesterday = midnight.addingTimeInterval(-3_600)
        let nextMidnight = midnight.addingTimeInterval(86_400)
        let words = try coordinator.registerWords(drafts(count: 60), date: yesterday.addingTimeInterval(-86_400))

        /// Answers each word once in its own finished test.
        func answer(_ words: ArraySlice<WordRecord>, _ result: FinalResult, at date: Date) throws {
            let session = TestSessionRecord(
                directionRaw: PracticeDirection.enToKo.rawValue,
                modeRaw: SessionMode.review.rawValue,
                seoulDay: SeoulCalendar.day(for: date),
                wordIDs: words.map(\.id),
                wasReduced: false,
                startedAt: date,
                questionFormatRaw: QuestionFormat.typed.rawValue
            )
            context.insert(session)
            for (index, word) in words.enumerated() {
                let question = SessionQuestion(
                    word: word, direction: .enToKo, format: .typed, index: index, choices: []
                )
                try coordinator.commit(
                    answer: "",
                    result: result,
                    automatic: result,
                    matchedMeaningID: word.activeMeanings.first?.id,
                    question: question,
                    session: session,
                    date: date
                )
            }
            try coordinator.completeSession(session, date: date)
        }
        /// Recommended tests as [신규, 복습, 혼합].
        func recommended(_ date: Date) throws -> [Int] {
            try coordinator.dailyTestProgress(onDayOf: date).map(\.target.recommended)
        }
        func liveCandidateCount() -> Int {
            words.filter { $0.learningStatus == .active && ($0.reviewState?.activePriority ?? 0) > 0 }.count
        }

        // Two earlier success days put the last 10 words in 장기정착.
        for date in [yesterday.addingTimeInterval(-86_400), yesterday] {
            try answer(words[50..<60], .correct, at: date)
        }
        XCTAssertTrue(words[50..<60].allSatisfy { $0.learningStatus == .consolidating })
        try answer(words[0..<40], .incorrect, at: yesterday)
        XCTAssertEqual(try recommended(midnight), [0, 4, 10])

        // Clearing 30 candidates leaves the day's targets as they were.
        try answer(words[0..<30], .correct, at: midnight.addingTimeInterval(60))
        try answer(words[0..<30], .correct, at: midnight.addingTimeInterval(120))
        XCTAssertEqual(liveCandidateCount(), 10)
        XCTAssertEqual(try recommended(midnight.addingTimeInterval(180)), [0, 4, 10])

        // So does failing 20 other words, 장기정착 ones included.
        try answer(words[40..<60], .incorrect, at: midnight.addingTimeInterval(240))
        XCTAssertEqual(liveCandidateCount(), 30)
        XCTAssertEqual(try recommended(midnight.addingTimeInterval(300)), [0, 4, 10])

        for index in 0..<50 {
            context.insert(WordRecord(term: "added\(index)", createdAt: midnight.addingTimeInterval(360)))
        }
        try context.save()
        XCTAssertEqual(try recommended(midnight.addingTimeInterval(420)), [5, 4, 5])

        // The next day starts from the 30 candidates left.
        XCTAssertEqual(try recommended(nextMidnight), [0, 3, 11])
    }

    func testCompletingReviewedTestSavesEveryAnswerAtCompletionTimeOnOneSeoulDay() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 3), date: testDate)
        let (session, questions) = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate)
        let correctQuestion = try XCTUnwrap(questions.first)
        let missedQuestion = try XCTUnwrap(questions.dropFirst().first)
        let correctMeaning = try XCTUnwrap(correctQuestion.word.activeMeanings.first)
        let correct = PendingSessionAnswer(
            question: correctQuestion,
            answer: correctMeaning.text,
            judgement: coordinator.judge(answer: correctMeaning.text, for: correctQuestion)
        )
        var upgraded = PendingSessionAnswer(
            question: missedQuestion,
            answer: "비슷한 뜻",
            judgement: coordinator.judge(answer: "비슷한 뜻", for: missedQuestion)
        )
        upgraded.finalResult = .correct
        // 00:30 in Seoul on the next day: the test started before midnight.
        let completion = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-05-25T15:30:00Z"))

        try coordinator.completeSession(session, answers: [correct, upgraded], date: completion)

        let attempts = try context.fetch(FetchDescriptor<AttemptRecord>()).filter { $0.sessionID == session.id }
        XCTAssertEqual(attempts.count, 2)
        XCTAssertEqual(Set(attempts.map(\.answeredAt)), [completion])
        XCTAssertEqual(Set(attempts.map(\.seoulDay)), [SeoulCalendar.day(for: completion)])
        XCTAssertNotEqual(SeoulCalendar.day(for: completion), SeoulCalendar.day(for: testDate))
        XCTAssertEqual(session.completedAt, completion)
        let upgradedAttempt = try XCTUnwrap(attempts.first { $0.questionIndex == missedQuestion.index })
        XCTAssertEqual(upgradedAttempt.automaticJudgementRaw, FinalResult.incorrect.rawValue)
        XCTAssertEqual(upgradedAttempt.finalJudgementRaw, FinalResult.correct.rawValue)
        XCTAssertEqual(upgradedAttempt.correctionRaw, "oneTimeCorrection")
        XCTAssertEqual(upgradedAttempt.matchedMeaningID, missedQuestion.word.defaultCorrectionMeaningID)
        let correctAttempt = try XCTUnwrap(attempts.first { $0.questionIndex == correctQuestion.index })
        XCTAssertNil(correctAttempt.correctionRaw)
        XCTAssertEqual(correctAttempt.matchedMeaningID, correctMeaning.id)
        XCTAssertEqual(missedQuestion.word.reviewState?.failureCheck, 0)
    }

    func testCompletingReviewWithUnconfirmedUpgradeSavesNothing() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 2), date: testDate)
        let (session, questions) = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate)
        let question = try XCTUnwrap(questions.first)
        var upgraded = PendingSessionAnswer(question: question, answer: "틀림", judgement: coordinator.judge(answer: "틀림", for: question))
        upgraded.finalResult = .correct
        upgraded.correctedMeaningID = nil

        XCTAssertThrowsError(try coordinator.completeSession(session, answers: [upgraded], date: testDate)) { error in
            guard case LearningError.correctedMeaningRequired = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertTrue(try context.fetch(FetchDescriptor<AttemptRecord>()).filter { $0.sessionID == session.id }.isEmpty)
        XCTAssertNil(session.completedAt)
    }

    func testFailedReviewSaveLeavesNothingPendingAndRetryRecordsEditedAnswer() throws {
        struct InjectedSaveFailure: Error {}
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 2), date: testDate)
        let (session, questions) = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate)
        let question = try XCTUnwrap(questions.first)
        var answer = PendingSessionAnswer(question: question, answer: "허용할 답", judgement: coordinator.judge(answer: "허용할 답", for: question))
        answer.addsAcceptedAlias = true
        let meaning = try XCTUnwrap(question.word.activeMeanings.first { $0.id == answer.correctedMeaningID })
        let aliasesBefore = meaning.aliases

        coordinator.saveContext = { _ in throw InjectedSaveFailure() }
        answer.finalResult = .correct
        XCTAssertThrowsError(try coordinator.completeSession(session, answers: [answer], date: testDate))

        XCTAssertFalse(context.hasChanges)
        XCTAssertTrue(try context.fetch(FetchDescriptor<AttemptRecord>()).filter { $0.sessionID == session.id }.isEmpty)
        XCTAssertNil(session.completedAt)
        XCTAssertEqual(meaning.aliases, aliasesBefore)

        // The user reverts the upgrade in the review, then retries.
        coordinator.saveContext = { try $0.save() }
        answer.finalResult = .incorrect
        try coordinator.completeSession(session, answers: [answer], date: testDate)

        let attempts = try context.fetch(FetchDescriptor<AttemptRecord>()).filter { $0.sessionID == session.id }
        XCTAssertEqual(attempts.map(\.finalJudgementRaw), [FinalResult.incorrect.rawValue])
        XCTAssertEqual(meaning.aliases, aliasesBefore)
        XCTAssertEqual(session.completedAt, testDate)
    }

    func testRetriedReviewCompletionNeverDuplicatesAttemptsOrApprovedAnswers() throws {
        let context = try makeContext()
        let coordinator = LearningCoordinator(context: context, syncMode: .localOnly)
        try coordinator.saveDailySet(drafts(count: 2), date: testDate)
        let (session, questions) = try coordinator.generateSession(mode: .today, direction: .enToKo, date: testDate)
        let question = try XCTUnwrap(questions.first)
        var upgraded = PendingSessionAnswer(question: question, answer: "허용할 답", judgement: coordinator.judge(answer: "허용할 답", for: question))
        upgraded.finalResult = .correct
        upgraded.addsAcceptedAlias = true
        let meaning = try XCTUnwrap(question.word.activeMeanings.first { $0.id == upgraded.correctedMeaningID })

        try coordinator.completeSession(session, answers: [upgraded], date: testDate)
        try coordinator.completeSession(session, answers: [upgraded], date: testDate.addingTimeInterval(5))

        let attempts = try context.fetch(FetchDescriptor<AttemptRecord>()).filter { $0.sessionID == session.id }
        XCTAssertEqual(attempts.count, 1)
        XCTAssertEqual(attempts.first?.correctionRaw, "acceptedAlias")
        XCTAssertEqual(meaning.aliases.filter { $0 == "허용할 답" }.count, 1)
    }

    private var testDate: Date {
        ISO8601DateFormatter().date(from: "2026-05-25T01:00:00Z")!
    }

    private func appendCorrectEnToKoAttempt(
        to word: WordRecord,
        answer: String,
        meaningID: UUID,
        at answeredAt: Date,
        context: ModelContext
    ) {
        let attempt = AttemptRecord(
            directionRaw: PracticeDirection.enToKo.rawValue,
            modeRaw: SessionMode.mixed.rawValue,
            sessionID: UUID(),
            questionIndex: 0,
            seoulDay: SeoulCalendar.day(for: answeredAt),
            prompt: word.term,
            submittedAnswer: answer,
            automaticJudgementRaw: FinalResult.correct.rawValue,
            finalJudgementRaw: FinalResult.correct.rawValue,
            matchedMeaningID: meaningID,
            answeredAt: answeredAt
        )
        attempt.word = word
        word.appendAttempt(attempt)
        context.insert(attempt)
    }

    private func drafts(count: Int, prefix: String = "term") -> [WordDraft] {
        (0..<count).map { WordDraft(term: "\(prefix)-\($0)", meanings: "뜻-\($0)") }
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
            AnonymousAggregateRecord.self,
            MemoryAidCacheRecord.self,
            RecordTombstone.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return ModelContext(try ModelContainer(for: schema, configurations: [configuration]))
    }
}
