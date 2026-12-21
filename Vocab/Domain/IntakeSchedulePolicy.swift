import Foundation

/// What the intake schedule is computed from; gathered off the main actor.
public struct IntakeScheduleInput: Sendable, Equatable {
    public let today: String
    public let lastIntakeDay: String?
    public let lastIntakeWordCount: Int
    /// Questions answered in the observed window (words per completed
    /// session, summed).
    public let completedQuestionCount: Int
    /// Sessions completed in the observed window.
    public let completedSessionCount: Int
    public let observedDayCount: Int
    public let dueMaintenanceCount: Int
    public let targetExamDays: [String]

    public init(
        today: String,
        lastIntakeDay: String?,
        lastIntakeWordCount: Int,
        completedQuestionCount: Int,
        completedSessionCount: Int,
        observedDayCount: Int,
        dueMaintenanceCount: Int,
        targetExamDays: [String]
    ) {
        self.today = today
        self.lastIntakeDay = lastIntakeDay
        self.lastIntakeWordCount = lastIntakeWordCount
        self.completedQuestionCount = completedQuestionCount
        self.completedSessionCount = completedSessionCount
        self.observedDayCount = observedDayCount
        self.dueMaintenanceCount = dueMaintenanceCount
        self.targetExamDays = targetExamDays
    }
}

public struct IntakeSchedule: Sendable, Equatable {
    public let nextExamDay: String?
    /// The last day an intake can still finish its second success and first
    /// maintenance check before the exam.
    public let finalIntakeDay: String?
    public let intervalDays: Int?
    public let recommendedIntakeDay: String?
    /// Today is past the final intake day.
    public let isIntakeClosed: Bool
    /// Still open, but the next recommended day falls after the final intake
    /// day, so the batch added by then is the last one.
    public let isNextIntakeAfterFinalDay: Bool
    public let isMaintenanceBacklogged: Bool
    /// Review sessions that answer every due maintenance check, at most: the
    /// reservation alone, which shrinks with the backlog.
    public let maintenanceReviewSessionCount: Int
    /// The fewest such sessions: every one filled to the maintenance ceiling
    /// by spare slots.
    public let maintenanceMinimumReviewSessionCount: Int
    /// Days the most sessions take at the recent daily session pace; `nil`
    /// without completed sessions in the window.
    public let maintenanceClearingDays: Int?
}

/// Advice only: it never blocks registration. Maintenance intervals and the
/// mastery bar are never relaxed to make room for intake; intake follows
/// how fast the due checks are actually answered.
public struct IntakeSchedulePolicy: Sendable {
    /// Questions one word needs before the exam: first exposure, a second
    /// success day (with retries) and about two maintenance checks.
    public let questionsPerWord: Int
    public let finalIntakeLeadDays: Int
    /// A backlog that takes longer than this at the recent session pace is
    /// not being kept up with.
    public let maintenanceBacklogToleranceDays: Int
    /// Fallback without a recent session pace: more due checks than this (two
    /// full Review reservations) count as a backlog.
    public let maintenanceBacklogThreshold: Int
    public let maintenancePolicy: MasteryMaintenancePolicy
    public let studyCalendar: StudyCalendar

    public init(
        questionsPerWord: Int = 5,
        finalIntakeLeadDays: Int = 21,
        maintenanceBacklogToleranceDays: Int = 2,
        maintenanceBacklogThreshold: Int = 20,
        maintenancePolicy: MasteryMaintenancePolicy = MasteryMaintenancePolicy(),
        studyCalendar: StudyCalendar = StudyCalendar()
    ) {
        precondition(questionsPerWord > 0)
        precondition(finalIntakeLeadDays >= 0)
        precondition(maintenanceBacklogToleranceDays >= 0)
        precondition(maintenanceBacklogThreshold >= 0)
        self.questionsPerWord = questionsPerWord
        self.finalIntakeLeadDays = finalIntakeLeadDays
        self.maintenanceBacklogToleranceDays = maintenanceBacklogToleranceDays
        self.maintenanceBacklogThreshold = maintenanceBacklogThreshold
        self.maintenancePolicy = maintenancePolicy
        self.studyCalendar = studyCalendar
    }

    public func schedule(for input: IntakeScheduleInput) -> IntakeSchedule {
        let nextExamDay = input.targetExamDays.filter { $0 >= input.today }.min()
        let finalIntakeDay = nextExamDay.flatMap { shiftedDay($0, by: -finalIntakeLeadDays) }
        let intervalDays = intervalDays(for: input)
        let reviewSessionCount = maintenanceReviewSessionCount(dueCount: input.dueMaintenanceCount)
        let clearingDays = clearingDays(reviewSessionCount: reviewSessionCount, input: input)
        let isMaintenanceBacklogged = clearingDays.map { $0 > maintenanceBacklogToleranceDays }
            ?? (input.dueMaintenanceCount > maintenanceBacklogThreshold)
        let recommendedIntakeDay = recommendedDay(
            for: input,
            intervalDays: intervalDays,
            backlogClearingDays: isMaintenanceBacklogged ? clearingDays : nil
        )
        let isIntakeClosed = finalIntakeDay.map { input.today > $0 } ?? false
        let isNextIntakeAfterFinalDay = !isIntakeClosed
            && finalIntakeDay.map { finalDay in (recommendedIntakeDay ?? input.today) > finalDay } ?? false
        return IntakeSchedule(
            nextExamDay: nextExamDay,
            finalIntakeDay: finalIntakeDay,
            intervalDays: intervalDays,
            recommendedIntakeDay: recommendedIntakeDay,
            isIntakeClosed: isIntakeClosed,
            isNextIntakeAfterFinalDay: isNextIntakeAfterFinalDay,
            isMaintenanceBacklogged: isMaintenanceBacklogged,
            maintenanceReviewSessionCount: reviewSessionCount,
            maintenanceMinimumReviewSessionCount: (input.dueMaintenanceCount + maintenancePolicy.reviewQuestionCeiling - 1)
                / maintenancePolicy.reviewQuestionCeiling,
            maintenanceClearingDays: clearingDays
        )
    }

    /// Days the recent daily question volume needs to carry the last intake.
    private func intervalDays(for input: IntakeScheduleInput) -> Int? {
        guard input.lastIntakeWordCount > 0,
              input.observedDayCount > 0,
              input.completedQuestionCount > 0 else { return nil }
        let demand = input.lastIntakeWordCount * questionsPerWord * input.observedDayCount
        let interval = (demand + input.completedQuestionCount - 1) / input.completedQuestionCount
        return max(1, interval)
    }

    /// Replays the Review reservation, which every answered check leaves (a
    /// pass schedules the next interval, a failure returns the word to
    /// active), so it shares the session rule instead of copying its numbers.
    /// Bound: O(due ÷ base quota) iterations.
    private func maintenanceReviewSessionCount(dueCount: Int) -> Int {
        var remaining = dueCount
        var sessionCount = 0
        while remaining > 0 {
            remaining -= maintenancePolicy.reviewReservedQuestions(dueCount: remaining)
            sessionCount += 1
        }
        return sessionCount
    }

    private func clearingDays(reviewSessionCount: Int, input: IntakeScheduleInput) -> Int? {
        guard input.completedSessionCount > 0, input.observedDayCount > 0 else { return nil }
        let sessionDays = reviewSessionCount * input.observedDayCount
        return (sessionDays + input.completedSessionCount - 1) / input.completedSessionCount
    }

    /// A backlog pushes the next intake past the days it takes to clear.
    private func recommendedDay(
        for input: IntakeScheduleInput,
        intervalDays: Int?,
        backlogClearingDays: Int?
    ) -> String? {
        guard let lastIntakeDay = input.lastIntakeDay,
              let intervalDays,
              let intervalDay = shiftedDay(lastIntakeDay, by: intervalDays) else { return nil }
        guard let backlogClearingDays,
              let clearedDay = shiftedDay(input.today, by: backlogClearingDays) else { return intervalDay }
        return max(intervalDay, clearedDay)
    }

    private func shiftedDay(_ dayKey: String, by days: Int) -> String? {
        guard let date = studyCalendar.date(forDayKey: dayKey),
              let shifted = studyCalendar.date(byAddingDays: days, to: date) else { return nil }
        return studyCalendar.dayKey(for: shifted)
    }
}
