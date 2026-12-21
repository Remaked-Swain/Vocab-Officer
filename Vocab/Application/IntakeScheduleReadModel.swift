import Foundation
import SwiftData

struct IntakeScheduleSnapshot: Sendable, Equatable {
    let input: IntakeScheduleInput
    let schedule: IntakeSchedule
}

/// macOS only (intake exists there alone), so it stays out of the iOS target's
/// explicitly listed shared read model.
extension VocabLibraryReadModel {
    /// Recent days of completed tests that estimate daily question volume.
    static let intakeObservationDays = 7

    /// Gathers intake advice inputs with bounded fetches: the newest word,
    /// a count of its registration day, the observation window's sessions and
    /// the consolidating words (the maintenance pool), never attempt history.
    @concurrent
    static func intakeSchedule(
        targetExamDays: [String],
        now: Date,
        in container: ModelContainer
    ) async throws -> IntakeScheduleSnapshot {
        let context = ModelContext(container)
        let calendar = StudyCalendar()
        let todayStart = calendar.startOfDay(for: now)
        let (lastIntakeDay, lastIntakeWordCount) = try lastIntake(asOf: now, calendar: calendar, in: context)
        let (completedQuestionCount, completedSessionCount, observedDayCount) = try recentQuestionVolume(
            now: now,
            todayStart: todayStart,
            calendar: calendar,
            in: context
        )
        let input = IntakeScheduleInput(
            today: calendar.dayKey(for: now),
            lastIntakeDay: lastIntakeDay,
            lastIntakeWordCount: lastIntakeWordCount,
            completedQuestionCount: completedQuestionCount,
            completedSessionCount: completedSessionCount,
            observedDayCount: observedDayCount,
            dueMaintenanceCount: try LearningCoordinator(context: context).dueMaintenanceCount(asOf: now),
            targetExamDays: targetExamDays
        )
        return IntakeScheduleSnapshot(input: input, schedule: IntakeSchedulePolicy().schedule(for: input))
    }

    private static func lastIntake(
        asOf now: Date,
        calendar: StudyCalendar,
        in context: ModelContext
    ) throws -> (day: String?, wordCount: Int) {
        var newestDescriptor = FetchDescriptor<WordRecord>(
            predicate: #Predicate { $0.deletedAt == nil && $0.createdAt <= now },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        newestDescriptor.fetchLimit = 1
        guard let newest = try context.fetch(newestDescriptor).first else { return (nil, 0) }
        let dayStart = calendar.startOfDay(for: newest.createdAt)
        let nextDayStart = calendar.date(byAddingDays: 1, to: dayStart) ?? now
        let wordCount = try context.fetchCount(FetchDescriptor<WordRecord>(
            predicate: #Predicate { word in
                word.deletedAt == nil && word.createdAt >= dayStart && word.createdAt < nextDayStart
            }
        ))
        return (calendar.dayKey(for: dayStart), wordCount)
    }

    /// Questions answered in the window (words per completed session, summed),
    /// the sessions completed and the days it covers (shorter while the test
    /// history is younger). Sessions stamped after `now` (synced clock skew)
    /// are left out.
    private static func recentQuestionVolume(
        now: Date,
        todayStart: Date,
        calendar: StudyCalendar,
        in context: ModelContext
    ) throws -> (questionCount: Int, sessionCount: Int, dayCount: Int) {
        var earliestDescriptor = FetchDescriptor<TestSessionRecord>(
            predicate: #Predicate { $0.deletedAt == nil && $0.completedAt != nil },
            sortBy: [SortDescriptor(\.completedAt)]
        )
        earliestDescriptor.fetchLimit = 1
        guard let earliest = try context.fetch(earliestDescriptor).first?.completedAt else { return (0, 0, 0) }
        let windowStart = calendar.date(byAddingDays: 1 - intakeObservationDays, to: todayStart) ?? todayStart
        let distantPast = Date.distantPast
        let windowSessions = try context.fetch(FetchDescriptor<TestSessionRecord>(
            predicate: #Predicate { session in
                session.deletedAt == nil
                    && (session.completedAt ?? distantPast) >= windowStart
                    && (session.completedAt ?? distantPast) <= now
            }
        ))
        let questionCount = windowSessions.reduce(0) { $0 + $1.wordIDs.count }
        let dayCount = min(intakeObservationDays, calendar.days(from: earliest, to: todayStart) + 1)
        return (questionCount, windowSessions.count, dayCount)
    }
}
