import SwiftUI

// MARK: - NewWorkoutView

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
struct NewWorkoutView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = NewWorkoutViewModel()

    private let onClose: (() -> Void)?
    @State private var showingAIWorkout: Bool = false
    @State private var isDismissingAIWorkout: Bool = false
    @State private var pendingCloseAfterAIDismiss: Bool = false
    @State private var activeWorkoutSession: ActiveWorkoutSessionViewModel?

    init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppTheme.Spacing.lg) {
                    // Coach Plan option
                    Picker("Load unit", selection: $viewModel.weightUnit) {
                        Text("Pounds").tag(WeightUnit.lbs)
                        Text("Kilograms").tag(WeightUnit.kg)
                    }
                    Button {
                        pendingCloseAfterAIDismiss = false
                        showingAIWorkout = true
                    } label: {
                        ArtDecoCard {
                            HStack(spacing: AppTheme.Spacing.md) {
                                Image(systemName: "sparkles")
                                    .font(.title3)
                                    .foregroundColor(AppTheme.Accent.orange)
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                                    Text("Build Coach Plan")
                                        .font(AppTheme.Typography.headlineMedium)
                                        .foregroundColor(AppTheme.Text.primary)

                                    Text("Personalized to your cycle phase and energy")
                                        .font(AppTheme.Typography.bodySmall)
                                        .foregroundColor(AppTheme.Text.secondary)
                                }

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .foregroundColor(AppTheme.Text.secondary)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    // Divider
                    HStack {
                        Rectangle()
                            .fill(AppTheme.Accent.gold.opacity(0.3))
                            .frame(height: 1)
                        Text("or build your own")
                            .font(AppTheme.Typography.labelMedium)
                            .foregroundColor(AppTheme.Text.secondary)
                        Rectangle()
                            .fill(AppTheme.Accent.gold.opacity(0.3))
                            .frame(height: 1)
                    }

                    // Workout Name
                    ArtDecoCard {
                        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                            Text("Workout Name")
                                .font(AppTheme.Typography.labelMedium)
                                .foregroundColor(AppTheme.Text.secondary)

                            TextField("e.g. Upper Body Push", text: $viewModel.workoutName)
                                .font(AppTheme.Typography.bodyMedium)
                                .textFieldStyle(.plain)
                                .padding(AppTheme.Spacing.md)
                                .background(AppTheme.Background.cream.opacity(0.5))
                                .cornerRadius(AppTheme.CornerRadius.small)
                        }
                    }

                    // Exercises
                    if viewModel.exercises.isEmpty {
                        emptyExerciseState
                    } else {
                        ForEach(Array(viewModel.exercises.enumerated()), id: \.element.id) { index, exercise in
                            exerciseConfigCard(exercise, index: index)
                        }
                    }

                    // Add Exercise Button
                    Button {
                        viewModel.showingExercisePicker = true
                    } label: {
                        HStack {
                            Image(systemName: "plus.circle.fill")
                            Text("Add Exercise")
                        }
                    }
                    .artDecoButton(style: .secondary)

                    // Notes
                    ArtDecoCard {
                        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                            Text("Notes (optional)")
                                .font(AppTheme.Typography.labelMedium)
                                .foregroundColor(AppTheme.Text.secondary)

                            TextField("Workout notes...", text: $viewModel.notes, axis: .vertical)
                                .font(AppTheme.Typography.bodyMedium)
                                .lineLimit(2...4)
                                .textFieldStyle(.plain)
                                .padding(AppTheme.Spacing.md)
                                .background(AppTheme.Background.cream.opacity(0.5))
                                .cornerRadius(AppTheme.CornerRadius.small)
                        }
                    }

                    // Start workout button
                    Button {
                        Task {
                            if let workout = await viewModel.createWorkout() {
                                activeWorkoutSession = ActiveWorkoutSessionViewModel(workout: workout)
                            }
                        }
                    } label: {
                        HStack {
                            Image(systemName: "play.fill")
                            Text("Start This Workout")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .artDecoButton(style: .accent)
                    .disabled(!viewModel.canCreate)
                    .opacity(viewModel.canCreate ? 1.0 : 0.4)
                }
                .padding(AppTheme.Spacing.lg)
            }
            .artDecoBackground()
            .navigationTitle("New Workout")
            .keyboardDoneToolbar()
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !isDismissingAIWorkout {
                        Button("Cancel") { close() }
                    }
                }
            }
            .sheet(isPresented: $viewModel.showingExercisePicker) {
                ExercisePickerView { selectedNames in
                    viewModel.addExercises(selectedNames)
                }
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $showingAIWorkout, onDismiss: handleAIWorkoutDismissed) {
                AIWorkoutView {
                    isDismissingAIWorkout = true
                    showingAIWorkout = false
                }
            }
            #else
            .sheet(isPresented: $showingAIWorkout, onDismiss: handleAIWorkoutDismissed) {
                AIWorkoutView {
                    isDismissingAIWorkout = true
                    showingAIWorkout = false
                }
            }
            #endif
            #if os(iOS)
            .fullScreenCover(item: $activeWorkoutSession) { session in
                ActiveWorkoutView(viewModel: session)
            }
            #endif
            .onReceive(NotificationCenter.default.publisher(for: .workoutCompleted)) { _ in
                activeWorkoutSession = nil
                close()
            }
        }
    }

    private func close() {
        if isDismissingAIWorkout {
            pendingCloseAfterAIDismiss = true
            return
        }

        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func handleAIWorkoutDismissed() {
        isDismissingAIWorkout = false

        guard pendingCloseAfterAIDismiss else { return }

        pendingCloseAfterAIDismiss = false
        close()
    }

    // MARK: - Empty State

    private var emptyExerciseState: some View {
        ArtDecoCard {
            VStack(spacing: AppTheme.Spacing.md) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.title2)
                    .foregroundColor(AppTheme.Accent.gold.opacity(0.5))
                    .accessibilityHidden(true)

                Text("No exercises added yet")
                    .font(AppTheme.Typography.bodyMedium)
                    .foregroundColor(AppTheme.Text.secondary)

                Text("Tap 'Add Exercise' to pick from the catalog")
                    .font(AppTheme.Typography.bodySmall)
                    .foregroundColor(AppTheme.Text.secondary.opacity(0.7))
            }
            .frame(maxWidth: .infinity)
            .padding(AppTheme.Spacing.xl)
        }
    }

    // MARK: - Exercise Config Card

    private func exerciseConfigCard(_ config: ExerciseConfig, index: Int) -> some View {
        ArtDecoCard {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                // Header with name and remove button
                HStack {
                    Text(config.name)
                        .font(AppTheme.Typography.headlineMedium)
                        .foregroundColor(AppTheme.Text.primary)

                    Spacer()

                    Button {
                        viewModel.removeExercise(at: index)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(AppTheme.Text.secondary.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(config.name)")
                }

                // Sets & Reps
                HStack(spacing: AppTheme.Spacing.lg) {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        Text("Sets")
                            .font(AppTheme.Typography.labelMedium)
                            .foregroundColor(AppTheme.Text.secondary)

                        HStack {
                            Button {
                                viewModel.adjustSets(at: index, delta: -1)
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundColor(AppTheme.Text.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Decrease sets")
                            .disabled(config.sets <= 1)

                            Text("\(config.sets)")
                                .font(AppTheme.Typography.monoLarge)
                                .foregroundColor(AppTheme.Text.primary)
                                .frame(width: 30, alignment: .center)

                            Button {
                                viewModel.adjustSets(at: index, delta: 1)
                            } label: {
                                Image(systemName: "plus.circle")
                                    .foregroundColor(AppTheme.Accent.gold)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Increase sets")
                        }
                    }

                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        Text("Reps")
                            .font(AppTheme.Typography.labelMedium)
                            .foregroundColor(AppTheme.Text.secondary)

                        HStack {
                            Button {
                                viewModel.adjustReps(at: index, delta: -1)
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundColor(AppTheme.Text.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Decrease reps")
                            .disabled(config.reps <= 1)

                            Text("\(config.reps)")
                                .font(AppTheme.Typography.monoLarge)
                                .foregroundColor(AppTheme.Text.primary)
                                .frame(width: 30, alignment: .center)

                            Button {
                                viewModel.adjustReps(at: index, delta: 1)
                            } label: {
                                Image(systemName: "plus.circle")
                                    .foregroundColor(AppTheme.Accent.gold)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Increase reps")
                        }
                    }

                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        Text("Weight")
                            .font(AppTheme.Typography.labelMedium)
                            .foregroundColor(AppTheme.Text.secondary)

                        HStack {
                            TextField("0", text: Binding(
                                get: { config.weight > 0 ? String(config.weight) : "" },
                                set: { viewModel.setWeight(at: index, value: Double($0) ?? 0) }
                            ))
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                            .font(AppTheme.Typography.monoLarge)
                            .frame(width: 50)
                            .multilineTextAlignment(.center)
                            .padding(AppTheme.Spacing.xs)
                            .background(AppTheme.Background.cream.opacity(0.5))
                            .cornerRadius(AppTheme.CornerRadius.small)

                            Text(viewModel.weightUnit.rawValue)
                                .font(AppTheme.Typography.labelMedium)
                                .foregroundColor(AppTheme.Text.secondary)
                        }
                    }
                }

                #if !os(watchOS)
                // Grouping / Superset control
                HStack(spacing: AppTheme.Spacing.sm) {
                    Menu {
                        if index + 1 < viewModel.exercises.count {
                            Button {
                                viewModel.pairWithNext(at: index)
                            } label: {
                                Label("Pair with next as Superset", systemImage: "link.badge.plus")
                            }

                            Divider()
                        }

                        Button {
                            viewModel.setGroupTag(at: index, tag: nil)
                        } label: {
                            if config.groupTag == nil {
                                Label("Straight Sets (No Group)", systemImage: "checkmark")
                            } else {
                                Text("Straight Sets (No Group)")
                            }
                        }

                        Divider()

                        ForEach(["A", "B", "C", "D"], id: \.self) { tag in
                            Button {
                                viewModel.setGroupTag(at: index, tag: tag)
                            } label: {
                                if config.groupTag == tag {
                                    Label("Group \(tag)", systemImage: "checkmark")
                                } else {
                                    Text("Group \(tag)")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: AppTheme.Spacing.xs) {
                            Image(systemName: config.groupTag != nil ? "link.circle.fill" : "link")
                                .font(.caption)
                            Text(viewModel.groupDisplayLabel(for: index) ?? "Straight Sets")
                                .font(AppTheme.Typography.labelSmall)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                                .opacity(0.6)
                        }
                        .padding(.horizontal, AppTheme.Spacing.sm)
                        .padding(.vertical, 6)
                        .background(
                            config.groupTag != nil
                                ? AppTheme.Accent.orange.opacity(0.12)
                                : AppTheme.Background.cream.opacity(0.6)
                        )
                        .foregroundColor(
                            config.groupTag != nil
                                ? AppTheme.Accent.orange
                                : AppTheme.Text.secondary
                        )
                        .cornerRadius(AppTheme.CornerRadius.small)
                        .overlay(
                            RoundedRectangle(cornerRadius: AppTheme.CornerRadius.small)
                                .stroke(
                                    config.groupTag != nil
                                        ? AppTheme.Accent.orange.opacity(0.3)
                                        : AppTheme.Text.secondary.opacity(0.2),
                                    lineWidth: 1
                                )
                        )
                    }
                    .accessibilityLabel(
                        config.groupTag != nil
                            ? "Grouping: \(viewModel.groupDisplayLabel(for: index) ?? "Group")"
                            : "Grouping: Straight Sets"
                    )

                    Spacer()
                }
                #endif
            }
        }
    }
}

// MARK: - ExerciseConfig

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
struct ExerciseConfig: Identifiable {
    let id: String
    let name: String
    var sets: Int
    var reps: Int
    var weight: Double
    var groupTag: String?
}
