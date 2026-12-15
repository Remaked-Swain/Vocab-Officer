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

    func testMaintenanceBacklogFlagsOnlyAboveTwoReviewReservations() {
        XCTAssertFalse(policy.schedule(for: input(today: "2026-12-15", dueMaintenanceCount: 20)).isMaintenanceBacklogged)
        XCTAssertTrue(policy.schedule(for: input(today: "2026-12-15", dueMaintenanceCount: 21)).isMaintenanceBacklogged)
    }

    private func input(
        today: String,
        lastIntakeDay: String? = nil,
        lastIntakeWordCount: Int = 97,
        completedQuestionCount: Int = 500,
        observedDayCount: Int = 5,
        dueMaintenanceCount: Int = 0,
        targetExamDays: [String] = []
    ) -> IntakeScheduleInput {
        IntakeScheduleInput(
            today: today,
            lastIntakeDay: lastIntakeDay,
            lastIntakeWordCount: lastIntakeWordCount,
            completedQuestionCount: completedQuestionCount,
            observedDayCount: observedDayCount,
            dueMaintenanceCount: dueMaintenanceCount,
            targetExamDays: targetExamDays
        )
    }
}
