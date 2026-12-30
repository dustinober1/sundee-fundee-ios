import XCTest
@testable import SundeeFundeeKit

final class MissedWorkoutRecoveryServiceTests: XCTestCase {

    // MARK: - Helpers

    private func makeSession(
        day: Int,
        name: String = "Session",
        focus: String = "Strength",
        minutes: Int = 60,
        priority: ScheduleReshuffler.SessionPriority = .accessory
    ) -> ScheduleReshuffler.PlannedSession {
        ScheduleReshuffler.PlannedSession(
            dayOfWeek: day,
            sessionName: name,
            focus: focus,
            estimatedMinutes: minutes,
            priority: priority
        )
    }

    private var standardPlan: [ScheduleReshuffler.PlannedSession] {
        [
            makeSession(day: 1, name: "Push", focus: "Upper", priority: .compound),
            makeSession(day: 3, name: "Cardio", focus: "Conditioning", minutes: 30, priority: .conditioning),
            makeSession(day: 5, name: "Squat", focus: "Lower", priority: .compound),
        ]
    }

    // MARK: - No Missed Days

    func testRecoveryPlan_NoMissedDays_ReturnsNil() {
        let plan = standardPlan
        let result = MissedWorkoutRecoveryService.recoveryPlan(
            weeklyPlan: plan,
            completedDays: [1],
            missedDays: [],
            currentDay: 3
        )
        XCTAssertNil(result, "Should return nil when no workouts are missed")
    }

    // MARK: - Missed Compound Day Moved to Next Available Day

    func testRecoveryPlan_MissedCompoundDay_MovedToNextAvailableDay() {
        let plan = standardPlan
        let result = MissedWorkoutRecoveryService.recoveryPlan(
            weeklyPlan: plan,
            completedDays: [],
            missedDays: [1],
            currentDay: 2
        )

        XCTAssertNotNil(result, "Should return a recovery plan when workouts are missed")

        let rescheduledPush = result?.result.rescheduledSessions.first { $0.sessionName == "Push" }
        XCTAssertNotNil(rescheduledPush, "Missed Push session should be rescheduled")
        XCTAssertGreaterThanOrEqual(
            rescheduledPush?.dayOfWeek ?? 0, 2,
            "Rescheduled Push should land on or after current day"
        )
        XCTAssertTrue(result?.result.droppedSessions.isEmpty ?? false, "Nothing should be dropped with plenty of capacity")
    }

    // MARK: - Conditioning Dropped Before Compound When Capacity Is Tight

    func testRecoveryPlan_ConditioningDroppedBeforeCompound_WhenCapacityTight() {
        // Only day 7 remains with a 50-min session already there. Max sessions per day = 2.
        // Day 7 already has 1 session, so only 1 slot remains.
        // Missed: a 60-min compound + a 30-min conditioning. Compound is placed first
        // (higher priority) and fills the last slot. Conditioning is dropped.
        let plan = [
            makeSession(day: 1, name: "Heavy Deadlift", focus: "Lower", minutes: 60, priority: .compound),
            makeSession(day: 2, name: "LISS Cardio", focus: "Conditioning", minutes: 30, priority: .conditioning),
            makeSession(day: 7, name: "Sunday Mobility", focus: "Recovery", minutes: 50, priority: .accessory),
        ]
        let result = MissedWorkoutRecoveryService.recoveryPlan(
            weeklyPlan: plan,
            completedDays: [3, 4, 5, 6],
            missedDays: [1, 2],
            currentDay: 7
        )

        XCTAssertNotNil(result)

        let droppedNames = result?.result.droppedSessions.map(\.sessionName) ?? []
        let keptNames = result?.result.rescheduledSessions.map(\.sessionName) ?? []

        XCTAssertTrue(
            droppedNames.contains("LISS Cardio"),
            "Conditioning should be dropped before compound work"
        )
        XCTAssertTrue(
            keptNames.contains("Heavy Deadlift"),
            "Compound session should be kept over conditioning"
        )
    }

    // MARK: - User Summary Content

    func testRecoveryPlan_SummaryCountsMissedWorkoutsWithoutClaimingToMoveThem() {
        let one = MissedWorkoutRecoveryService.recoveryPlan(
            weeklyPlan: standardPlan, completedDays: [], missedDays: [1], currentDay: 2
        )
        let two = MissedWorkoutRecoveryService.recoveryPlan(
            weeklyPlan: standardPlan, completedDays: [], missedDays: [1, 3], currentDay: 4
        )

        XCTAssertEqual(
            one?.userSummary,
            "You missed 1 planned workout this week. Fit it in when you can, or carry on with your next one."
        )
        XCTAssertEqual(
            two?.userSummary,
            "You missed 2 planned workouts this week. Fit them in when you can, or carry on with your next one."
        )
    }

    // MARK: - Preserves ScheduleReshuffler Behavior

    func testRecoveryPlan_DelegatesToScheduleReshuffler_MatchingResults() {
        let plan = standardPlan
        let completedDays: Set<Int> = [5]
        let missedDays: Set<Int> = [1]
        let currentDay = 3

        let directResult = ScheduleReshuffler.reshuffle(
            plan: plan,
            completedDays: completedDays,
            missedDays: missedDays,
            currentDay: currentDay
        )

        let wrappedResult = MissedWorkoutRecoveryService.recoveryPlan(
            weeklyPlan: plan,
            completedDays: completedDays,
            missedDays: missedDays,
            currentDay: currentDay
        )

        XCTAssertNotNil(wrappedResult)
        XCTAssertEqual(
            wrappedResult?.result,
            directResult,
            "MissedWorkoutRecoveryService should delegate to ScheduleReshuffler without changing its output"
        )
    }

    func testRecoveryPlan_MultipleMissedDays_DelegatesCorrectly() {
        let plan = [
            makeSession(day: 1, name: "Push", focus: "Upper", priority: .compound),
            makeSession(day: 2, name: "Pull", focus: "Upper", priority: .compound),
            makeSession(day: 3, name: "Cardio", focus: "Conditioning", minutes: 30, priority: .conditioning),
            makeSession(day: 5, name: "Legs", focus: "Lower", priority: .compound),
        ]

        let completedDays: Set<Int> = []
        let missedDays: Set<Int> = [1, 2, 3]
        let currentDay = 4

        let directResult = ScheduleReshuffler.reshuffle(
            plan: plan,
            completedDays: completedDays,
            missedDays: missedDays,
            currentDay: currentDay
        )

        let wrappedResult = MissedWorkoutRecoveryService.recoveryPlan(
            weeklyPlan: plan,
            completedDays: completedDays,
            missedDays: missedDays,
            currentDay: currentDay
        )

        XCTAssertEqual(wrappedResult?.result, directResult)
    }

    // MARK: - Empty Plan Edge Case

    func testRecoveryPlan_EmptyPlan_NoMissed_ReturnsNil() {
        let result = MissedWorkoutRecoveryService.recoveryPlan(
            weeklyPlan: [],
            completedDays: [],
            missedDays: [],
            currentDay: 1
        )
        XCTAssertNil(result)
    }

    // MARK: - Calendar Weekdays

    private let mondayWednesdayFriday = [2, 4, 6]

    private func calendar(firstWeekday: Int) throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    /// Noon on a day in May 2026. The 17th is a Sunday, the 18th a Monday.
    private func may(_ day: Int) throws -> Date {
        try XCTUnwrap(calendar(firstWeekday: 1).date(
            from: DateComponents(year: 2026, month: 5, day: day, hour: 12)
        ))
    }

    private func workout(on date: Date) -> Workout {
        Workout(id: UUID().uuidString, date: date, name: "Done", exercises: [], completedAt: date)
    }

    func testWeekdays_TrainingOnPlannedDays_IsNotMissed() throws {
        for firstWeekday in [1, 2] {
            let calendar = try calendar(firstWeekday: firstWeekday)
            let done = [workout(on: try may(18)), workout(on: try may(20))]
            // Checked on Thursday and Friday, after Monday and Wednesday sessions.
            for day in [21, 22] {
                XCTAssertNil(MissedWorkoutRecoveryService.recoveryPlan(
                    preferredWeekdays: mondayWednesdayFriday,
                    workouts: done,
                    startedOn: try may(1),
                    now: try may(day),
                    calendar: calendar
                ), "Week starting on \(firstWeekday), May \(day)")
            }
        }
    }

    func testWeekdays_MissedMonday_IsFoundOnTuesdayAndCountedOnce() throws {
        for firstWeekday in [1, 2] {
            let calendar = try calendar(firstWeekday: firstWeekday)
            XCTAssertNil(MissedWorkoutRecoveryService.recoveryPlan(
                preferredWeekdays: mondayWednesdayFriday,
                workouts: [],
                startedOn: try may(1),
                now: try may(18),
                calendar: calendar
            ), "Monday isn't over yet")

            let plan = MissedWorkoutRecoveryService.recoveryPlan(
                preferredWeekdays: mondayWednesdayFriday,
                workouts: [],
                startedOn: try may(1),
                now: try may(19),
                calendar: calendar
            )
            XCTAssertEqual(plan?.userSummary.hasPrefix("You missed 1 planned workout "), true)
        }
    }

    func testWeekdays_SundayStartsOrEndsTheWeek() throws {
        // Week starts Sunday: nothing planned has come up yet.
        XCTAssertNil(MissedWorkoutRecoveryService.recoveryPlan(
            preferredWeekdays: mondayWednesdayFriday,
            workouts: [],
            startedOn: try may(1),
            now: try may(17),
            calendar: try calendar(firstWeekday: 1)
        ))
        // Week starts Monday: Sunday is the last day, so all three were missed.
        XCTAssertEqual(MissedWorkoutRecoveryService.recoveryPlan(
            preferredWeekdays: mondayWednesdayFriday,
            workouts: [],
            startedOn: try may(1),
            now: try may(17),
            calendar: try calendar(firstWeekday: 2)
        )?.userSummary.hasPrefix("You missed 3 planned workouts "), true)
    }

    func testWeekdays_PlannedSundayIsMissedOnMondayWhenWeekStartsSunday() throws {
        XCTAssertNotNil(MissedWorkoutRecoveryService.recoveryPlan(
            preferredWeekdays: [1],
            workouts: [],
            startedOn: try may(1),
            now: try may(18),
            calendar: try calendar(firstWeekday: 1)
        ))
    }

    // MARK: - New Users

    func testNewUser_DaysUpToTheirFirstDayAreNotMissed() throws {
        for firstWeekday in [1, 2] {
            let calendar = try calendar(firstWeekday: firstWeekday)
            func plan(startedOn: Int, today: Int) throws -> MissedWorkoutRecoveryPlan? {
                MissedWorkoutRecoveryService.recoveryPlan(
                    preferredWeekdays: mondayWednesdayFriday,
                    workouts: [],
                    startedOn: try may(startedOn),
                    now: try may(today),
                    calendar: calendar
                )
            }

            // Started Thursday: Monday and Wednesday were before their time.
            XCTAssertNil(try plan(startedOn: 21, today: 21))
            XCTAssertNil(try plan(startedOn: 21, today: 22))
            // Friday was theirs, so it counts once it has passed.
            XCTAssertEqual(
                try plan(startedOn: 21, today: 23)?.userSummary.hasPrefix("You missed 1 planned workout "),
                true
            )
            // Started on a planned day: that first day doesn't count either.
            XCTAssertNil(try plan(startedOn: 18, today: 19))
            // Started in an earlier week: everything counts.
            XCTAssertEqual(
                try plan(startedOn: 14, today: 21)?.userSummary.hasPrefix("You missed 2 planned workouts "),
                true
            )
        }
    }
}
