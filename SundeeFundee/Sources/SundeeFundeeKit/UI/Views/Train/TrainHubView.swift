import SwiftUI

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
public struct TrainHubView: View {
    @StateObject private var bestNextViewModel = BestNextWorkoutViewModel()
    @EnvironmentObject private var authViewModel: AuthViewModel
    @State private var showingNewWorkout = false
    @State private var showingAIWorkout = false
    @State private var quickWorkout: Workout?
    @State private var recoverableWorkouts: [Workout] = []
    @State private var recoveryError: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                if !recoverableWorkouts.isEmpty || recoveryError != nil {
                    Section("Saved on this device") {
                        ForEach(recoverableWorkouts) { workout in
                            Button {
                                quickWorkout = workout
                            } label: {
                                Label(workout.completedAt == nil ? "Resume \(workout.name)" : "Sync \(workout.name)",
                                      systemImage: "arrow.clockwise")
                            }
                        }
                        if let recoveryError { Text(recoveryError).foregroundStyle(AppTheme.Semantic.error) }
                    }
                }
                Section("Start") {
                    Button {
                        Task {
                            if let result = await bestNextViewModel.buildWorkout() {
                                quickWorkout = result.workout
                            }
                        }
                    } label: {
                        Label(
                            bestNextViewModel.isBuilding ? "Building Best Next 20" : "Best Next 20 Min",
                            systemImage: "timer"
                        )
                    }
                    .disabled(bestNextViewModel.isBuilding)

                    if bestNextViewModel.adjustment.decision?.mode != .normal,
                       bestNextViewModel.adjustment.decision != nil {
                        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                            Text(bestNextViewModel.adjustment.explanation)
                                .font(AppTheme.Typography.bodySmall)
                                .foregroundColor(AppTheme.Text.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Use Standard Session") {
                                Task {
                                    if let result = await bestNextViewModel.buildWorkout(useStandardSession: true) {
                                        quickWorkout = result.workout
                                    }
                                }
                            }
                            .font(AppTheme.Typography.labelMedium)
                            .foregroundColor(AppTheme.Accent.orange)
                        }
                        .padding(.vertical, AppTheme.Spacing.xs)
                    }

                    Button {
                        showingAIWorkout = true
                    } label: {
                        Label("Build Coach Plan", systemImage: "sparkles")
                    }

                    Button {
                        showingNewWorkout = true
                    } label: {
                        Label("Build Your Own", systemImage: "plus.circle")
                    }
                }

                Section("Continue") {
                    NavigationLink {
                        WorkoutsListView()
                    } label: {
                        Label("Workout History", systemImage: "clock.arrow.circlepath")
                    }

                    NavigationLink {
                        ProgramsListView()
                    } label: {
                        Label("Programs", systemImage: "list.bullet.rectangle")
                    }

                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        Text("During a workout")
                            .font(AppTheme.Typography.labelMedium)
                            .foregroundColor(AppTheme.Text.primary)
                        Text("Use workout options for equipment conversion, station swaps, warmups, technique cues, and rest guidance.")
                            .font(AppTheme.Typography.bodySmall)
                            .foregroundColor(AppTheme.Text.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .task {
                bestNextViewModel.updateGuestState(authViewModel.isGuest)
                await loadRecovery()
            }
            .onChange(of: quickWorkout == nil) { _, closed in
                if closed { Task { await loadRecovery() } }
            }
            .task(id: authViewModel.userID) { await loadRecovery() }
            .onChange(of: authViewModel.isGuest) { _, isGuest in
                bestNextViewModel.updateGuestState(isGuest)
            }
            .navigationTitle("Train")
            .screenshotModeBenefitBanner(caption: ScreenshotMode.caption(for: .train))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .sheet(isPresented: $showingNewWorkout) {
                NewWorkoutView {
                    showingNewWorkout = false
                }
            }
            #if os(iOS)
            .fullScreenCover(item: $quickWorkout) { workout in
                ActiveWorkoutView(
                    viewModel: ActiveWorkoutSessionViewModel(workout: workout)
                )
            }
            #else
            .sheet(item: $quickWorkout) { workout in
                ActiveWorkoutView(
                    viewModel: ActiveWorkoutSessionViewModel(workout: workout)
                )
            }
            #endif
            #if os(iOS)
            .fullScreenCover(isPresented: $showingAIWorkout) {
                AIWorkoutView {
                    showingAIWorkout = false
                }
            }
            #else
            .sheet(isPresented: $showingAIWorkout) {
                AIWorkoutView {
                    showingAIWorkout = false
                }
            }
            #endif
        }
    }

    private func loadRecovery() async {
        let session = DataClientFactory.shared.session
        recoverableWorkouts = []
        recoveryError = nil
        do {
            let checkpoints = try await WorkoutSessionStore.production(ownerID: session.ownerID).recoverable()
            guard DataClientFactory.shared.session.generation == session.generation else { return }
            recoverableWorkouts = checkpoints.map(\.workout)
        } catch {
            guard DataClientFactory.shared.session.generation == session.generation else { return }
            recoveryError = "Saved sessions could not be opened. Your data has not been discarded; contact support."
        }
    }
}
