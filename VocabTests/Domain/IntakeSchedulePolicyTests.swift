import XCTest
@testable import Vocab

final class IntakeSchedulePolicyTests: XCTestCase {
    private let policy = IntakeSchedulePolicy()

    func testIntervalCoversLastIntakeWithRecentDailyQuestionVolume() {
        let schedule = policy.schedule(for: input(today: "2026-12-15", lastIntakeDay: "2026-12-14"))

        XCTAssertEqual(schedule.intervalDays, 5)
        XCTAssertEqual(schedule.recommendedIntakeDay, "2026-12-19")
        XCTAssertNil(schedule.nextExamDay)
        XCTAssertFalse(schedule.isIntakeClosed)
    }

    func testIntervalIsAtLeastOneDayForSmallIntake() {
        let schedule = policy.schedule(for: input(today: "2026-12-15", lastIntakeDay: "2026-12-15", lastIntakeWordCount: 3))

        XCTAssertEqual(schedule.intervalDays, 1)
        XCTAssertEqual(schedule.recommendedIntakeDay, "2026-12-16")
    }

    func testNoCompletedTestsGivesNoRecommendation() {
        let schedule = policy.schedule(for: input(
            today: "2026-12-15",
            lastIntakeDay: "2026-12-14",
            completedQuestionCount: 0
        ))

        XCTAssertNil(schedule.intervalDays)
        XCTAssertNil(schedule.recommendedIntakeDay)
        XCTAssertFalse(schedule.isIntakeClosed)
    }

    func testNearestUpcomingExamSetsFinalIntakeDayThreeWeeksBefore() {
        let schedule = policy.schedule(for: input(
            today: "2026-12-15",
            lastIntakeDay: "2026-12-14",
            targetExamDays: ["2027-06-01", "2026-12-01", "2027-03-14"]
        ))

        XCTAssertEqual(schedule.nextExamDay, "2027-03-14")
        XCTAssertEqual(schedule.finalIntakeDay, "2027-02-21")
        XCTAssertFalse(schedule.isIntakeClosed)
    }

    func testExamTodayStillCountsAsNextExam() {
        let schedule = policy.schedule(for: input(
            today: "2027-03-14",
            lastIntakeDay: "2027-02-01",
            targetExamDays: ["2027-03-14", "2027-06-01"]
        ))

        XCTAssertEqual(schedule.nextExamDay, "2027-03-14")
        XCTAssertTrue(schedule.isIntakeClosed)
    }

    func testRecommendedDayAfterFinalDayMarksLastBatchWhileStillOpen() {
        let schedule = policy.schedule(for: input(
            today: "2027-02-18",
            lastIntakeDay: "2027-02-17",
            targetExamDays: ["2027-03-14"]
        ))

        XCTAssertEqual(schedule.recommendedIntakeDay, "2027-02-22")
        XCTAssertFalse(schedule.isIntakeClosed)
        XCTAssertTrue(schedule.isNextIntakeAfterFinalDay)
    }

    func testIntakeStaysOpenOnFinalIntakeDay() {
        let schedule = policy.schedule(for: input(
            today: "2027-02-21",
            lastIntakeDay: "2027-02-10",
            targetExamDays: ["2027-03-14"]
        ))

        XCTAssertFalse(schedule.isIntakeClosed)
        XCTAssertFalse(schedule.isNextIntakeAfterFinalDay)
    }

    func testIntakeClosesTheDayAfterFinalIntakeDay() {
        let schedule = policy.schedule(for: input(
            today: "2027-02-22",
            lastIntakeDay: "2027-02-10",
            targetExamDays: ["2027-03-14"]
        ))

        XCTAssertTrue(schedule.isIntakeClosed)
        XCTAssertFalse(schedule.isNextIntakeAfterFinalDay)
    }

    func testMaintenanceSessionCountsBracketReviewReservationReplay() {
        let none = policy.schedule(for: input(today: "2026-12-15"))
        // Reservation alone: 10 → 6 → 4 → 1.
        let small = policy.schedule(for: input(today: "2026-12-15", dueMaintenanceCount: 21))
        // Reservation alone: 10 → 10 → 5 → 4 → 1.
        let medium = policy.schedule(for: input(today: "2026-12-15", dueMaintenanceCount: 30))

        XCTAssertEqual(none.maintenanceReviewSessionCount, 0)
        XCTAssertEqual(none.maintenanceMinimumReviewSessionCount, 0)
        XCTAssertEqual(small.maintenanceReviewSessionCount, 4)
        XCTAssertEqual(small.maintenanceMinimumReviewSessionCount, 3)
        XCTAssertEqual(medium.maintenanceReviewSessionCount, 5)
        XCTAssertEqual(medium.maintenanceMinimumReviewSessionCount, 3)
    }

    func testBacklogFlagsOnlyBeyondTwoDaysAtRecentSessionPace() {
        // Five sessions a day: 80 due take at most ten sessions (two days), 90 take eleven.
        let kept = policy.schedule(for: input(today: "2026-12-15", dueMaintenanceCount: 80))
        let behind = policy.schedule(for: input(today: "2026-12-15", dueMaintenanceCount: 90))

        XCTAssertEqual(kept.maintenanceClearingDays, 2)
        XCTAssertFalse(kept.isMaintenanceBacklogged)
        XCTAssertEqual(behind.maintenanceReviewSessionCount, 11)
        XCTAssertEqual(behind.maintenanceClearingDays, 3)
        XCTAssertTrue(behind.isMaintenanceBacklogged)
    }

    func testBacklogPushesRecommendedDayPastItsClearingDays() {
        // One session a day: 50 due take at most seven days, past the five-day interval day.
        let schedule = policy.schedule(for: input(
            today: "2026-12-15",
            lastIntakeDay: "2026-12-14",
            completedSessionCount: 5,
            dueMaintenanceCount: 50
        ))

        XCTAssertEqual(schedule.intervalDays, 5)
        XCTAssertTrue(schedule.isMaintenanceBacklogged)
        XCTAssertEqual(schedule.maintenanceClearingDays, 7)
        XCTAssertEqual(schedule.recommendedIntakeDay, "2026-12-22")
    }

    func testKeptUpMaintenanceLeavesRecommendedDayOnInterval() {
        let schedule = policy.schedule(for: input(
            today: "2026-12-15",
            lastIntakeDay: "2026-12-14",
            dueMaintenanceCount: 30
        ))

        XCTAssertFalse(schedule.isMaintenanceBacklogged)
        XCTAssertEqual(schedule.recommendedIntakeDay, "2026-12-19")
    }

    func testWithoutSessionPaceBacklogFallsBackToTwoReviewReservations() {
        let kept = policy.schedule(for: input(
            today: "2026-12-15",
            completedQuestionCount: 0,
            completedSessionCount: 0,
            dueMaintenanceCount: 20
        ))
        let behind = policy.schedule(for: input(
            today: "2026-12-15",
            completedQuestionCount: 0,
            completedSessionCount: 0,
            dueMaintenanceCount: 21
        ))

        XCTAssertNil(kept.maintenanceClearingDays)
        XCTAssertFalse(kept.isMaintenanceBacklogged)
        XCTAssertTrue(behind.isMaintenanceBacklogged)
    }

    private func input(
        today: String,
        lastIntakeDay: String? = nil,
        lastIntakeWordCount: Int = 97,
        completedQuestionCount: Int = 500,
        completedSessionCount: Int = 25,
        observedDayCount: Int = 5,
        dueMaintenanceCount: Int = 0,
        targetExamDays: [String] = []
    ) -> IntakeScheduleInput {
        IntakeScheduleInput(
            today: today,
            lastIntakeDay: lastIntakeDay,
            lastIntakeWordCount: lastIntakeWordCount,
            completedQuestionCount: completedQuestionCount,
            completedSessionCount: completedSessionCount,
            observedDayCount: observedDayCount,
            dueMaintenanceCount: dueMaintenanceCount,
            targetExamDays: targetExamDays
        )
    }
}
