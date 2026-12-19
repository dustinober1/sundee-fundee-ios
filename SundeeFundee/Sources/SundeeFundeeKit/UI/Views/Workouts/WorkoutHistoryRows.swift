import SwiftUI

// MARK: - WorkoutRow

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
struct WorkoutRow: View {
    let workout: WorkoutListItem

    var body: some View {
        ArtDecoCard {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                HStack {
                    Text(workout.name)
                        .font(AppTheme.Typography.headlineMedium)
                        .foregroundColor(AppTheme.Text.primary)

                    Spacer()

                    if workout.isComplete {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(AppTheme.Accent.gold)
                            .accessibilityLabel("Completed")
                    }
                }

                Text(workout.date, style: .date)
                    .font(AppTheme.Typography.bodySmall)
                    .foregroundColor(AppTheme.Text.secondary)

                if let duration = workout.duration {
                    HStack(spacing: AppTheme.Spacing.xs) {
                        Image(systemName: "clock")
                            .font(.caption)
                            .accessibilityHidden(true)

                        Text("\(duration) min")
                            .font(AppTheme.Typography.bodySmall)
                    }
                    .foregroundColor(AppTheme.Text.secondary)
                    .accessibilityElement(children: .combine)
                }

                if !workout.exercises.isEmpty {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        Text("Exercises")
                            .font(AppTheme.Typography.labelMedium)
                            .foregroundColor(AppTheme.Text.secondary)

                        ForEach(workout.exercises.prefix(3), id: \.self) { exercise in
                            HStack(spacing: AppTheme.Spacing.sm) {
                                Circle()
                                    .fill(AppTheme.Accent.gold.opacity(0.5))
                                    .frame(width: 4, height: 4)
                                    .accessibilityHidden(true)

                                Text(exercise)
                                    .font(AppTheme.Typography.bodySmall)
                                    .foregroundColor(AppTheme.Text.primary)
                            }
                        }

                        if workout.exercises.count > 3 {
                            Text("+ \(workout.exercises.count - 3) more")
                                .font(AppTheme.Typography.bodySmall)
                                .foregroundColor(AppTheme.Accent.gold)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - WorkoutRowContent (for List rows)

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
struct WorkoutRowContent: View {
    let workout: WorkoutListItem

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            HStack {
                Text(workout.name)
                    .font(AppTheme.Typography.headlineMedium)
                    .foregroundColor(AppTheme.Text.primary)

                Spacer()

                if workout.isComplete {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(AppTheme.Accent.gold)
                        .accessibilityLabel("Completed")
                }
            }

            Text(workout.date, style: .date)
                .font(AppTheme.Typography.bodySmall)
                .foregroundColor(AppTheme.Text.secondary)

            if case let .benchmark(_, _, scoreText) = workout.source {
                Label(scoreText, systemImage: "trophy.fill")
                    .font(AppTheme.Typography.bodySmall)
                    .foregroundColor(AppTheme.Accent.gold)
                    .accessibilityLabel("Benchmark score \(scoreText)")
            }

            if let duration = workout.duration {
                HStack(spacing: AppTheme.Spacing.xs) {
                    Image(systemName: "clock")
                        .font(.caption)
                        .accessibilityHidden(true)
                    Text("\(duration) min")
                        .font(AppTheme.Typography.bodySmall)
                }
                .foregroundColor(AppTheme.Text.secondary)
                .accessibilityElement(children: .combine)
            }

            if !workout.exercises.isEmpty {
                HStack(spacing: AppTheme.Spacing.xs) {
                    ForEach(workout.exercises.prefix(3), id: \.self) { exercise in
                        Text(exercise)
                            .font(AppTheme.Typography.labelMedium)
                            .foregroundColor(AppTheme.Accent.gold)
                            .padding(.horizontal, AppTheme.Spacing.sm)
                            .padding(.vertical, 2)
                            .background(AppTheme.Accent.goldLight)
                            .cornerRadius(AppTheme.CornerRadius.small)
                    }

                    if workout.exercises.count > 3 {
                        Text("+\(workout.exercises.count - 3)")
                            .font(AppTheme.Typography.labelMedium)
                            .foregroundColor(AppTheme.Text.secondary)
                    }
                }
            }
        }
        .padding(.vertical, AppTheme.Spacing.xs)
    }
}

// MARK: - WorkoutListItem

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
enum WorkoutHistorySource: Equatable, Sendable {
    case workout(workoutId: String)
    case benchmark(resultId: String, benchmarkId: String, scoreText: String)

    var isWorkout: Bool {
        if case .workout = self { return true }
        return false
    }

    var isBenchmark: Bool {
        if case .benchmark = self { return true }
        return false
    }
}

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
enum WorkoutHistoryFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case strength = "Strength"
    case activeRecovery = "Active Recovery"
    case benchmarks = "Benchmarks"

    var id: String { rawValue }
}

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
struct WorkoutListItem: Identifiable {
    let id: String
    let name: String
    let date: Date
    let duration: Int?
    let exercises: [String]
    let isComplete: Bool
    let source: WorkoutHistorySource
    let isRedoable: Bool
    let kind: WorkoutKind?

    init(
        id: String,
        name: String,
        date: Date,
        duration: Int?,
        exercises: [String],
        isComplete: Bool,
        source: WorkoutHistorySource,
        isRedoable: Bool,
        kind: WorkoutKind? = nil
    ) {
        self.id = id
        self.name = name
        self.date = date
        self.duration = duration
        self.exercises = exercises
        self.isComplete = isComplete
        self.source = source
        self.isRedoable = isRedoable
        self.kind = kind
    }
}
