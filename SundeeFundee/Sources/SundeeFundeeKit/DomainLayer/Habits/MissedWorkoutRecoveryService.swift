import Foundation

// MARK: - MissedWorkoutRecoveryPlan

/// A user-facing recovery plan produced when workouts have been missed.
///
/// Wraps the raw `ScheduleReshuffler.ReshuffleResult` with presentable
/// copy for the dashboard card.
public struct MissedWorkoutRecoveryPlan: Sendable, Equatable {
    /// The raw reshuffle result from `ScheduleReshuffler`.
    public let result: ScheduleReshuffler.ReshuffleResult

    /// A human-readable summary for the recovery card body.
    public let userSummary: String

    /// The title for the primary action button.
    public let actionTitle: String

    public init(
        result: ScheduleReshuffler.ReshuffleResult,
        userSummary: String,
        actionTitle: String
    ) {
        self.result = result
        self.userSummary = userSummary
        self.actionTitle = actionTitle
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
    /// - Parameter preferredWeekdays: `Calendar` weekday numbers (1 = Sunday,
    ///   7 = Saturday), as saved in `WeeklyTrainingPlan`.
    public static func recoveryPlan(
        preferredWeekdays: [Int],
        workouts: [Workout],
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
            missedDays: plannedDays.filter { $0 < today && !completedDays.contains($0) },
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

        let droppedCount = reshuffleResult.droppedSessions.count
        // Count only the missed sessions that moved, not ones already planned.
        let rescheduledCount = weeklyPlan.filter { missedDays.contains($0.dayOfWeek) }.count - droppedCount

        let userSummary = buildUserSummary(
            rescheduledCount: rescheduledCount,
            droppedCount: droppedCount,
            missedCount: missedDays.count
        )

        let actionTitle = droppedCount > 0
            ? "Apply new week"
            : "Recover this week"

        return MissedWorkoutRecoveryPlan(
            result: reshuffleResult,
            userSummary: userSummary,
            actionTitle: actionTitle
        )
    }

    // MARK: - Private

    private static func buildUserSummary(
        rescheduledCount: Int,
        droppedCount: Int,
        missedCount: Int
    ) -> String {
        var parts: [String] = []

        if rescheduledCount > 0 {
            let sessionWord = rescheduledCount == 1 ? "workout" : "workouts"
            parts.append("Rescheduled \(rescheduledCount) \(sessionWord)")
        }

        if droppedCount > 0 {
            let sessionWord = droppedCount == 1 ? "session" : "sessions"
            parts.append("dropped \(droppedCount) \(sessionWord)")
        }

        if parts.isEmpty {
            return "You missed \(missedCount) \(missedCount == 1 ? "workout" : "workouts") but no changes were needed."
        }

        let summary = parts.joined(separator: ", ")
        return summary.prefix(1).uppercased() + summary.dropFirst()
    }
}
