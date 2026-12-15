import Foundation

/// What the intake schedule is computed from; gathered off the main actor.
public struct IntakeScheduleInput: Sendable, Equatable {
    public let today: String
    public let lastIntakeDay: String?
    public let lastIntakeWordCount: Int
    /// Questions answered in the observed window (words per completed
    /// session, summed).
    public let completedQuestionCount: Int
    public let observedDayCount: Int
    public let dueMaintenanceCount: Int
    public let targetExamDays: [String]

    public init(
        today: String,
        lastIntakeDay: String?,
        lastIntakeWordCount: Int,
        completedQuestionCount: Int,
        observedDayCount: Int,
        dueMaintenanceCount: Int,
        targetExamDays: [String]
    ) {
        self.today = today
        self.lastIntakeDay = lastIntakeDay
        self.lastIntakeWordCount = lastIntakeWordCount
        self.completedQuestionCount = completedQuestionCount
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
}

/// Advice only: it never blocks registration.
public struct IntakeSchedulePolicy: Sendable {
    /// Questions one word needs before the exam: first exposure, a second
    /// success day (with retries) and about two maintenance checks.
    public let questionsPerWord: Int
    public let finalIntakeLeadDays: Int
    /// More due checks than this (two full Review reservations) means the
    /// library is not keeping up.
    public let maintenanceBacklogThreshold: Int
    public let studyCalendar: StudyCalendar

    public init(
        questionsPerWord: Int = 5,
        finalIntakeLeadDays: Int = 21,
        maintenanceBacklogThreshold: Int = 20,
        studyCalendar: StudyCalendar = StudyCalendar()
    ) {
        precondition(questionsPerWord > 0)
        precondition(finalIntakeLeadDays >= 0)
        precondition(maintenanceBacklogThreshold >= 0)
        self.questionsPerWord = questionsPerWord
        self.finalIntakeLeadDays = finalIntakeLeadDays
        self.maintenanceBacklogThreshold = maintenanceBacklogThreshold
        self.studyCalendar = studyCalendar
    }

    public func schedule(for input: IntakeScheduleInput) -> IntakeSchedule {
        let nextExamDay = input.targetExamDays.filter { $0 >= input.today }.min()
        let finalIntakeDay = nextExamDay.flatMap { shiftedDay($0, by: -finalIntakeLeadDays) }
        let intervalDays = intervalDays(for: input)
        let recommendedIntakeDay = recommendedDay(for: input, intervalDays: intervalDays)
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
            isMaintenanceBacklogged: input.dueMaintenanceCount > maintenanceBacklogThreshold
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

    private func recommendedDay(for input: IntakeScheduleInput, intervalDays: Int?) -> String? {
        guard let lastIntakeDay = input.lastIntakeDay, let intervalDays else { return nil }
        return shiftedDay(lastIntakeDay, by: intervalDays)
    }

    private func shiftedDay(_ dayKey: String, by days: Int) -> String? {
        guard let date = studyCalendar.date(forDayKey: dayKey),
              let shifted = studyCalendar.date(byAddingDays: days, to: date) else { return nil }
        return studyCalendar.dayKey(for: shifted)
    }
}
