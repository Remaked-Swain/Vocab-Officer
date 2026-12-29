import Foundation

public struct AnswerJudge: Sendable {
    public init() {}

    public func evaluate(
        answer: String,
        for word: Word,
        direction: Direction
    ) -> AnswerEvaluation {
        let entered = Self.normalized(answer)
        let expected = acceptedAnswers(for: word, direction: direction)

        guard !entered.isEmpty else {
            return AnswerEvaluation(judgement: .incorrect)
        }

        if let match = expected.first(where: { Self.normalized($0.answer) == entered }) {
            return AnswerEvaluation(
                judgement: .correct,
                matchedAnswer: match.answer,
                matchedMeaningID: match.meaningID
            )
        }

        let suggestion = expected
            .map { ($0.answer, Self.editDistance(entered, Self.normalized($0.answer))) }
            .filter { $0.1 <= suggestionDistance(for: Self.normalized($0.0)) }
            .sorted {
                if $0.1 != $1.1 {
                    return $0.1 < $1.1
                }
                return $0.0 < $1.0
            }
            .first?
            .0

        if let suggestion {
            return AnswerEvaluation(judgement: .unknown, suggestion: suggestion)
        }

        return AnswerEvaluation(judgement: .incorrect)
    }

    public func judge(
        answer: String,
        for word: Word,
        direction: Direction
    ) -> Judgement {
        evaluate(answer: answer, for: word, direction: direction).judgement
    }

    public static func normalized(_ value: String) -> String {
        let trimmedPunctuation = value.trimmingCharacters(
            in: .whitespacesAndNewlines.union(.punctuationCharacters)
        )
        let collapsedWhitespace = trimmedPunctuation
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")

        return collapsedWhitespace
            .precomposedStringWithCompatibilityMapping
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
    }

    private func acceptedAnswers(
        for word: Word,
        direction: Direction
    ) -> [(answer: String, meaningID: UUID?)] {
        switch direction {
        case .enToKo:
            return word.coreMeanings.flatMap { meaning in
                [(meaning.text, meaning.id)]
                    + meaning.aliases.map { ($0.text, meaning.id) }
            }
        case .koToEn:
            return [(word.spelling, nil)]
        }
    }

    private func suggestionDistance(for value: String) -> Int {
        value.count >= 7 ? 2 : 1
    }

    private static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        guard !left.isEmpty else { return right.count }
        guard !right.isEmpty else { return left.count }

        var previous = Array(0...right.count)
        for (leftIndex, leftCharacter) in left.enumerated() {
            var current = [leftIndex + 1]
            for (rightIndex, rightCharacter) in right.enumerated() {
                let insertion = current[rightIndex] + 1
                let deletion = previous[rightIndex + 1] + 1
                let replacement = previous[rightIndex] + (leftCharacter == rightCharacter ? 0 : 1)
                current.append(min(insertion, deletion, replacement))
            }
            previous = current
        }
        return previous[right.count]
    }
}

/// How many tests of one mode a day asks for.
public struct DailyTestTarget: Equatable, Sendable {
    public let minimum: Int
    public let recommended: Int
}

public struct DailyTestProgress: Equatable, Sendable {
    public enum Level: Equatable, Sendable {
        /// The day asks for no test of this mode.
        case untargeted
        case belowMinimum
        case minimumReached
        case recommendedReached
    }

    public let mode: TestMode
    public let completedCount: Int
    public let target: DailyTestTarget

    public var level: Level {
        if target.recommended == 0 { return .untargeted }
        if completedCount >= target.recommended { return .recommendedReached }
        return completedCount >= target.minimum ? .minimumReached : .belowMinimum
    }
}

/// The user's daily plan: 100 new words every four days, 13 tests at least
/// and 14 recommended, split by mode (#91).
public struct DailyTestTargetPolicy: Sendable {
    /// Fewer new words than this (a few added by hand) do not make an intake day.
    public static let intakeDayWordCount = 50
    private static let reviewCandidatesPerTest = 10
    private static let reviewLimitFloor = 2

    public init() {}

    public func target(for mode: TestMode, newWordCount: Int, reviewCandidateCount: Int) -> DailyTestTarget {
        let isIntakeDay = newWordCount >= Self.intakeDayWordCount
        let review = isIntakeDay
            ? DailyTestTarget(minimum: 7, recommended: 8)
            : DailyTestTarget(minimum: 11, recommended: 12)
        // Review tests beyond the candidates only repeat words, so Mixed takes the rest.
        let reviewLimit = max(
            Self.reviewLimitFloor,
            (reviewCandidateCount + Self.reviewCandidatesPerTest - 1) / Self.reviewCandidatesPerTest
        )
        switch mode {
        case .today:
            let count = isIntakeDay ? 5 : 0
            return DailyTestTarget(minimum: count, recommended: count)
        case .review:
            return DailyTestTarget(
                minimum: min(review.minimum, reviewLimit),
                recommended: min(review.recommended, reviewLimit)
            )
        case .mixed:
            let count = isIntakeDay ? 1 : 2
            return DailyTestTarget(
                minimum: count + max(0, review.minimum - reviewLimit),
                recommended: count + max(0, review.recommended - reviewLimit)
            )
        }
    }
}

public struct StudyCalendar: Sendable {
    public let timeZone: TimeZone

    public init(timeZone: TimeZone = TimeZone(identifier: "Asia/Seoul")!) {
        self.timeZone = timeZone
    }

    public func startOfDay(for date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    public func isSameDay(_ lhs: Date, _ rhs: Date) -> Bool {
        calendar.isDate(lhs, inSameDayAs: rhs)
    }

    public func dayKey(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    public func date(byAddingDays days: Int, to date: Date) -> Date? {
        calendar.date(byAdding: .day, value: days, to: startOfDay(for: date))
    }

    public func date(forDayKey dayKey: String) -> Date? {
        let values = dayKey.split(separator: "-").compactMap { Int($0) }
        guard values.count == 3 else { return nil }
        return calendar.date(
            from: DateComponents(year: values[0], month: values[1], day: values[2])
        )
    }

    public func days(from startDate: Date, to endDate: Date) -> Int {
        calendar.dateComponents(
            [.day],
            from: startOfDay(for: startDate),
            to: startOfDay(for: endDate)
        ).day ?? 0
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        return calendar
    }
}

/// How a wrong or unknown answer moves review priority. The failure count is
/// lifetime history; letting it set priority made any slip on a once-hard word
/// jump straight to the maximum, so a failure raises priority one step, once
/// per Seoul day.
public struct ReviewPriorityPolicy: Sendable {
    public let maximumPriority: Int
    public let studyCalendar: StudyCalendar

    public init(maximumPriority: Int = 3, studyCalendar: StudyCalendar = StudyCalendar()) {
        precondition(maximumPriority > 0)
        self.maximumPriority = maximumPriority
        self.studyCalendar = studyCalendar
    }

    /// A repeat failure on the same day keeps the word under review without
    /// raising it again.
    public func priorityAfterFailure(_ priority: Int, at date: Date, previousFailureAt: Date?) -> Int {
        if let previousFailureAt, studyCalendar.isSameDay(previousFailureAt, date) {
            return max(priority, 1)
        }
        return min(priority + 1, maximumPriority)
    }
}

public struct ProgressPolicy: Sendable {
    public let studyCalendar: StudyCalendar
    public let successDayRequirement: Int
    public let maximumFailureCheck: Int

    public init(
        studyCalendar: StudyCalendar = StudyCalendar(),
        successDayRequirement: Int = 5,
        maximumFailureCheck: Int = 3
    ) {
        precondition(successDayRequirement > 0)
        precondition(maximumFailureCheck > 0)
        self.studyCalendar = studyCalendar
        self.successDayRequirement = successDayRequirement
        self.maximumFailureCheck = maximumFailureCheck
    }

    private var priorityPolicy: ReviewPriorityPolicy {
        ReviewPriorityPolicy(studyCalendar: studyCalendar)
    }

    public func state(
        for word: Word,
        attempts: [Attempt],
        asOf date: Date? = nil
    ) -> ReviewState {
        var state = ReviewState()
        let chronologicalAttempts = attempts.sorted {
            if $0.occurredAt != $1.occurredAt {
                return $0.occurredAt < $1.occurredAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }

        for attempt in chronologicalAttempts {
            state.lastAttemptAt = attempt.occurredAt

            switch attempt.judgement {
            case .incorrect, .unknown:
                state.failureCheck = min(state.failureCheck + 1, maximumFailureCheck)
                state.activePriority = priorityPolicy.priorityAfterFailure(
                    state.activePriority,
                    at: attempt.occurredAt,
                    previousFailureAt: state.latestWrongAt
                )
                state.latestWrongDirection = attempt.direction
                state.latestWrongAt = attempt.occurredAt
                if attempt.direction == .enToKo {
                    state.enToKoStreak = 0
                } else {
                    state.koToEnStreak = 0
                }
            case .correct:
                let day = studyCalendar.dayKey(for: attempt.occurredAt)
                switch attempt.direction {
                case .enToKo:
                    state.enToKoStreak += 1
                    if let meaningID = attempt.matchedMeaningID,
                       word.coreMeanings.contains(where: { $0.id == meaningID }) {
                        state.coreMeaningSuccessDays[meaningID, default: []].insert(day)
                    }
                case .koToEn:
                    state.koToEnStreak += 1
                    state.koToEnSuccessDays.insert(day)
                }
                if state.enToKoStreak >= 2 && state.koToEnStreak >= 2 {
                    state.activePriority = max(state.activePriority - 1, 0)
                    state.enToKoStreak = 0
                    state.koToEnStreak = 0
                } else if state.enToKoStreak >= 2 {
                    state.activePriority = max(state.activePriority - 1, 0)
                    state.enToKoStreak = 0
                }
            }
        }

        let evaluationDate = date ?? chronologicalAttempts.last?.occurredAt ?? word.createdAt
        if masterySatisfied(state: state) {
            state.masteredOn = studyCalendar.startOfDay(for: evaluationDate)
        }

        return state
    }

    public func progress(
        for word: Word,
        attempts: [Attempt],
        asOf date: Date? = nil
    ) -> WordProgress {
        WordProgress(
            word: word,
            attempts: attempts,
            reviewState: state(for: word, attempts: attempts, asOf: date)
        )
    }

    public func recording(_ attempt: Attempt, in progress: WordProgress) -> WordProgress {
        precondition(attempt.wordID == progress.word.id, "Attempt must belong to the progress word.")
        let attempts = progress.attempts + [attempt]
        return self.progress(for: progress.word, attempts: attempts)
    }

    public func isMastered(_ progress: WordProgress) -> Bool {
        progress.reviewState.isMastered
    }

    private func masterySatisfied(state: ReviewState) -> Bool {
        var verifiedSuccessDays = state.koToEnSuccessDays
        for successDays in state.coreMeaningSuccessDays.values {
            verifiedSuccessDays.formUnion(successDays)
        }
        return MasteryPolicy(
            studyCalendar: studyCalendar,
            successDayRequirement: successDayRequirement
        ).isSatisfied(
            verifiedSuccessDays: verifiedSuccessDays,
            latestWrongAt: state.latestWrongAt
        )
    }
}

public struct MasteryPolicy: Sendable {
    public let studyCalendar: StudyCalendar
    public let successDayRequirement: Int
    public let minimumEvidenceSpanDays: Int
    public let minimumFinalIntervalDays: Int

    public init(
        studyCalendar: StudyCalendar = StudyCalendar(),
        successDayRequirement: Int = 5,
        minimumEvidenceSpanDays: Int = 45,
        minimumFinalIntervalDays: Int = 30
    ) {
        precondition(successDayRequirement > 0)
        precondition(minimumEvidenceSpanDays > 0)
        precondition(minimumFinalIntervalDays > 0)
        self.studyCalendar = studyCalendar
        self.successDayRequirement = successDayRequirement
        self.minimumEvidenceSpanDays = minimumEvidenceSpanDays
        self.minimumFinalIntervalDays = minimumFinalIntervalDays
    }

    public func isSatisfied(
        verifiedSuccessDays: Set<String>,
        latestWrongAt: Date?
    ) -> Bool {
        let eligibleDays = successDaysAfterLatestFailure(
            verifiedSuccessDays,
            latestWrongAt: latestWrongAt
        ).sorted()
        guard eligibleDays.count >= successDayRequirement,
              let firstDay = eligibleDays.first,
              let finalDay = eligibleDays.last,
              let previousDay = eligibleDays.dropLast().last,
              let firstDate = studyCalendar.date(forDayKey: firstDay),
              let previousDate = studyCalendar.date(forDayKey: previousDay),
              let finalDate = studyCalendar.date(forDayKey: finalDay) else { return false }
        return studyCalendar.days(from: firstDate, to: finalDate) >= minimumEvidenceSpanDays
            && studyCalendar.days(from: previousDate, to: finalDate) >= minimumFinalIntervalDays
    }

    private func successDaysAfterLatestFailure(
        _ successDays: Set<String>,
        latestWrongAt: Date?
    ) -> Set<String> {
        guard let latestWrongAt else { return successDays }
        let latestWrongDay = studyCalendar.dayKey(for: latestWrongAt)
        return successDays.filter { $0 > latestWrongDay }
    }
}

public struct ConsolidationPolicy: Sendable {
    public let studyCalendar: StudyCalendar
    public let successDayRequirement: Int

    public init(
        studyCalendar: StudyCalendar = StudyCalendar(),
        successDayRequirement: Int = 2
    ) {
        precondition(successDayRequirement > 0)
        self.studyCalendar = studyCalendar
        self.successDayRequirement = successDayRequirement
    }

    public func isSatisfied(
        verifiedSuccessDays: Set<String>,
        latestWrongAt: Date?
    ) -> Bool {
        guard let latestWrongAt else {
            return verifiedSuccessDays.count >= successDayRequirement
        }
        let latestWrongDay = studyCalendar.dayKey(for: latestWrongAt)
        return verifiedSuccessDays.filter { $0 > latestWrongDay }.count >= successDayRequirement
    }
}

public struct MasteryPromotionPolicy: Sendable {
    public let studyCalendar: StudyCalendar
    public let consolidationPolicy: ConsolidationPolicy

    public init(
        studyCalendar: StudyCalendar = StudyCalendar(),
        consolidationPolicy: ConsolidationPolicy = ConsolidationPolicy()
    ) {
        self.studyCalendar = studyCalendar
        self.consolidationPolicy = consolidationPolicy
    }

    public func isDue(
        verifiedSuccessDays: Set<String>,
        latestWrongAt: Date?,
        asOf date: Date
    ) -> Bool {
        let eligibleDays = successDaysAfterLatestFailure(
            verifiedSuccessDays,
            latestWrongAt: latestWrongAt
        )
        guard eligibleDays.count == consolidationPolicy.successDayRequirement - 1,
              let latestSuccessDay = eligibleDays.max() else { return false }
        return latestSuccessDay < studyCalendar.dayKey(for: date)
    }

    private func successDaysAfterLatestFailure(
        _ successDays: Set<String>,
        latestWrongAt: Date?
    ) -> Set<String> {
        guard let latestWrongAt else { return successDays }
        let latestWrongDay = studyCalendar.dayKey(for: latestWrongAt)
        return successDays.filter { $0 > latestWrongDay }
    }
}

public struct MasteryMaintenancePolicy: Sendable {
    public let reviewBaseQuestionsPerSession: Int
    /// Keeps at least half of a 20-word Review session for active words.
    public let reviewQuestionCeiling: Int
    /// A due backlog is spread so it clears within this many Review sessions.
    public let backlogClearingSessions: Int
    public let mixedMaximumQuestionsPerSession: Int
    public let studyCalendar: StudyCalendar

    public init(
        reviewBaseQuestionsPerSession: Int = 4,
        reviewQuestionCeiling: Int = 10,
        backlogClearingSessions: Int = 2,
        mixedMaximumQuestionsPerSession: Int = 2,
        studyCalendar: StudyCalendar = StudyCalendar()
    ) {
        precondition(reviewBaseQuestionsPerSession > 0)
        precondition(reviewQuestionCeiling >= reviewBaseQuestionsPerSession)
        precondition(backlogClearingSessions > 0)
        precondition(mixedMaximumQuestionsPerSession > 0)
        self.reviewBaseQuestionsPerSession = reviewBaseQuestionsPerSession
        self.reviewQuestionCeiling = reviewQuestionCeiling
        self.backlogClearingSessions = backlogClearingSessions
        self.mixedMaximumQuestionsPerSession = mixedMaximumQuestionsPerSession
        self.studyCalendar = studyCalendar
    }

    /// Review slots reserved ahead of active words: the base quota, raised in
    /// proportion to the due backlog, never above the ceiling or the backlog.
    public func reviewReservedQuestions(dueCount: Int) -> Int {
        guard dueCount > 0 else { return 0 }
        let backlogShare = (dueCount + backlogClearingSessions - 1) / backlogClearingSessions
        let quota = min(reviewQuestionCeiling, max(reviewBaseQuestionsPerSession, backlogShare))
        return min(dueCount, quota)
    }

    public func intervalDays(verifiedSuccessDayCount: Int) -> Int {
        switch verifiedSuccessDayCount {
        case ...2:
            7
        case 3:
            14
        case 4:
            30
        default:
            45
        }
    }

    public func nextRevalidationDate(
        lastTestedAt: Date?,
        verifiedSuccessDayCount: Int
    ) -> Date? {
        guard let lastTestedAt else { return .distantPast }
        return studyCalendar.date(
            byAddingDays: intervalDays(verifiedSuccessDayCount: verifiedSuccessDayCount),
            to: lastTestedAt
        )
    }

    public func needsRevalidation(
        lastTestedAt: Date?,
        verifiedSuccessDayCount: Int,
        asOf date: Date
    ) -> Bool {
        guard let nextDate = nextRevalidationDate(
            lastTestedAt: lastTestedAt,
            verifiedSuccessDayCount: verifiedSuccessDayCount
        ) else { return false }
        return nextDate <= studyCalendar.startOfDay(for: date)
    }
}
