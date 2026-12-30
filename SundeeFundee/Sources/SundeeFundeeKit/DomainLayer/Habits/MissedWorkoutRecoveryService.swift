import Foundation

// MARK: - MissedWorkoutRecoveryPlan

/// A user-facing recovery plan produced when workouts have been missed.
///
/// Wraps the raw `ScheduleReshuffler.ReshuffleResult` with presentable
/// copy for the dashboard card.
public struct MissedWorkoutRecoveryPlan: Sendable, Equatable {
    /// The raw reshuffle result from `ScheduleReshuffler`.
    public let result: ScheduleReshuffler.ReshuffleResult

    /// A short note about what was missed. Nothing is rescheduled for the
    /// user, so the wording must not claim that it was.
    public let userSummary: String

    public init(
        result: ScheduleReshuffler.ReshuffleResult,
        userSummary: String
    ) {
        self.result = result
        self.userSummary = userSummary
    }
}

// MARK: - MissedWorkoutRecoveryService

/// Pure domain service that detects missed workouts and produces a
/// recovery plan by delegating to `ScheduleReshuffler`.
///
/// Returns `nil` when no recovery is needed (no missed days).
public enum MissedWorkoutRecoveryService {
    /// Finds planned days earlier this week with no finished workout and
    /// produces a recovery plan for them.
    ///
    /// Days are compared by their position in the user's own week (1 = the
    /// week's first day), so "earlier this week" is right whether the week
    /// starts on Sunday or Monday.
    ///
    /// - Parameters:
    ///   - preferredWeekdays: `Calendar` weekday numbers (1 = Sunday,
    ///     7 = Saturday), as saved in `WeeklyTrainingPlan`.
    ///   - startedOn: When the user started using the app. That day and any
    ///     day before it can't be missed.
    public static func recoveryPlan(
        preferredWeekdays: [Int],
        workouts: [Workout],
        startedOn: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> MissedWorkoutRecoveryPlan? {
        func positionInWeek(_ weekday: Int) -> Int {
            (weekday - calendar.firstWeekday + 7) % 7 + 1
        }

        let today = positionInWeek(calendar.component(.weekday, from: now))
        let plannedDays = Set(preferredWeekdays.filter { (1...7).contains($0) }.map(positionInWeek))
        let completedDays = Set(
            WeeklyPlanService.completedWorkouts(in: workouts, weekContaining: now, calendar: calendar)
                .compactMap(\.completedAt)
                .map { positionInWeek(calendar.component(.weekday, from: $0)) }
        )

        let lastExcusedDay: Int
        if let week = calendar.dateInterval(of: .weekOfYear, for: now), startedOn >= week.start {
            lastExcusedDay = startedOn < week.end
                ? positionInWeek(calendar.component(.weekday, from: startedOn))
                : 7
        } else {
            lastExcusedDay = 0
        }

        return recoveryPlan(
            weeklyPlan: plannedDays.sorted().map { day in
                ScheduleReshuffler.PlannedSession(
                    dayOfWeek: day,
                    sessionName: "Workout",
                    focus: "Strength",
                    estimatedMinutes: 45,
                    priority: .compound
                )
            },
            completedDays: completedDays,
            missedDays: plannedDays.filter {
                $0 > lastExcusedDay && $0 < today && !completedDays.contains($0)
            },
            currentDay: today
        )
    }

    /// Produces a recovery plan for missed workout sessions.
    ///
    /// - Parameters:
    ///   - weeklyPlan: The originally planned sessions for the week.
    ///   - completedDays: Set of weekday numbers (1 = Mon, 7 = Sun) already completed.
    ///   - missedDays: Set of weekday numbers where sessions were missed.
    ///   - currentDay: The current weekday number (1-7).
    /// - Returns: A `MissedWorkoutRecoveryPlan` when recovery is needed, or `nil`.
    public static func recoveryPlan(
        weeklyPlan: [ScheduleReshuffler.PlannedSession],
        completedDays: Set<Int>,
        missedDays: Set<Int>,
        currentDay: Int
    ) -> MissedWorkoutRecoveryPlan? {
        guard !missedDays.isEmpty else { return nil }

        let reshuffleResult = ScheduleReshuffler.reshuffle(
            plan: weeklyPlan,
            completedDays: completedDays,
            missedDays: missedDays,
            currentDay: currentDay
        )

        return MissedWorkoutRecoveryPlan(
            result: reshuffleResult,
            userSummary: userSummary(missedCount: missedDays.count)
        )
    }

    // MARK: - Private

    private static func userSummary(missedCount: Int) -> String {
        let (workouts, them) = missedCount == 1 ? ("workout", "it") : ("workouts", "them")
        return "You missed \(missedCount) planned \(workouts) this week. "
            + "Fit \(them) in when you can, or carry on with your next one."
    }
}
