import SwiftUI

// MARK: - ExerciseTechniqueSheet

/// In-workout sheet displaying setup cues, common mistakes, and regressions for the current exercise.
@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
public struct ExerciseTechniqueSheet: View {
    @Environment(\.dismiss) private var dismiss
    let exerciseName: String

    public init(exerciseName: String) {
        self.exerciseName = exerciseName
    }

    private var cue: ExerciseTechniqueCue? {
        ExerciseTechniqueLibrary.cue(for: exerciseName)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
                    if let cue {
                        // Header
                        ArtDecoCard {
                            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                                Text("MOVEMENT GUIDE")
                                    .font(AppTheme.Typography.labelSmall)
                                    .tracking(2)
                                    .foregroundColor(AppTheme.Accent.gold)

                                Text(cue.exerciseName)
                                    .font(AppTheme.Typography.displayMedium)
                                    .foregroundColor(AppTheme.Text.primary)
                            }
                        }

                        // Setup Cues
                        ArtDecoCard {
                            VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                                HStack(spacing: AppTheme.Spacing.xs) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(AppTheme.Recovery.green)
                                    Text("Key Setup Cues")
                                        .font(AppTheme.Typography.headlineMedium)
                                        .foregroundColor(AppTheme.Text.primary)
                                }
                                .padding(.bottom, AppTheme.Spacing.xs)

                                ForEach(Array(cue.setupCues.enumerated()), id: \.offset) { idx, item in
                                    HStack(alignment: .top, spacing: AppTheme.Spacing.sm) {
                                        Text("\(idx + 1).")
                                            .font(AppTheme.Typography.monoMedium)
                                            .foregroundColor(AppTheme.Accent.gold)
                                            .frame(width: 20, alignment: .leading)
                                        Text(item)
                                            .font(AppTheme.Typography.bodyMedium)
                                            .foregroundColor(AppTheme.Text.primary)
                                    }
                                }
                            }
                        }

                        // Common Mistakes
                        if !cue.commonMistakes.isEmpty {
                            ArtDecoCard {
                                VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                                    HStack(spacing: AppTheme.Spacing.xs) {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .foregroundColor(AppTheme.Accent.orange)
                                        Text("Common Mistakes")
                                            .font(AppTheme.Typography.headlineMedium)
                                            .foregroundColor(AppTheme.Text.primary)
                                    }
                                    .padding(.bottom, AppTheme.Spacing.xs)

                                    ForEach(cue.commonMistakes, id: \.self) { mistake in
                                        HStack(alignment: .top, spacing: AppTheme.Spacing.sm) {
                                            Image(systemName: "xmark")
                                                .font(.caption.bold())
                                                .foregroundColor(AppTheme.Accent.orange)
                                                .padding(.top, 3)
                                            Text(mistake)
                                                .font(AppTheme.Typography.bodyMedium)
                                                .foregroundColor(AppTheme.Text.secondary)
                                        }
                                    }
                                }
                            }
                        }

                        // Regression
                        if let regression = cue.regression {
                            ArtDecoCard {
                                VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                                    HStack(spacing: AppTheme.Spacing.xs) {
                                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                                            .foregroundColor(AppTheme.Accent.gold)
                                        Text("Regression / Alternative")
                                            .font(AppTheme.Typography.headlineSmall)
                                            .foregroundColor(AppTheme.Text.primary)
                                    }
                                    Text(regression)
                                        .font(AppTheme.Typography.bodyMedium)
                                        .foregroundColor(AppTheme.Text.secondary)
                                }
                            }
                        }
                    } else {
                        EmptyStateView(
                            icon: "info.circle",
                            title: exerciseName,
                            subtitle: "No specific form cues available for this movement. Focus on controlled tempo, steady breathing, and full range of motion.",
                            actionLabel: "Got It",
                            action: { dismiss() }
                        )
                    }
                }
                .padding(AppTheme.Spacing.lg)
            }
            .artDecoBackground()
            .navigationTitle("Technique Cues")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
