import SwiftUI

// MARK: - WorkoutsListView
//
// List of completed workouts with filtering and search.
// Matches the web app's workouts feature.

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
public struct WorkoutsListView: View {
    @StateObject private var viewModel = WorkoutsListViewModel()
    @State private var activeWorkoutSession: ActiveWorkoutSessionViewModel?
    @StateObject private var bestNextViewModel = BestNextWorkoutViewModel()
    @EnvironmentObject private var authViewModel: AuthViewModel
    /// Workouts swiped for deletion, held until the user confirms.
    @State private var pendingDeletion: [WorkoutListItem] = []

    public init() {}

    public var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading && viewModel.workouts.isEmpty {
                    ProgressView("Loading workouts...")
                } else if viewModel.workouts.isEmpty {
                    emptyState
                } else {
                    workoutList
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    bestNextEntry
                    if !viewModel.workouts.isEmpty {
                        filterChipBar
                    }
                }
            }
            .searchable(text: $viewModel.searchText, prompt: "Search workouts or exercises")
            .navigationTitle("Workouts")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        viewModel.showingNewWorkout = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add Workout")
                }
                #else
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        viewModel.showingNewWorkout = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add Workout")
                }
                #endif
            }
            .task {
                await viewModel.loadWorkouts()
            }
            .refreshable {
                await viewModel.loadWorkouts()
            }
            .onReceive(NotificationCenter.default.publisher(for: .workoutCompleted)) { _ in
                activeWorkoutSession = nil
                Task { await viewModel.loadWorkouts() }
            }
            .sheet(isPresented: $viewModel.showingNewWorkout) {
                NewWorkoutView {
                    viewModel.showingNewWorkout = false
                }
            }
            #if os(iOS)
            .fullScreenCover(item: $activeWorkoutSession) { session in
                ActiveWorkoutView(viewModel: session)
            }
            #endif
            .errorAlert("Workout history problem", message: $viewModel.errorMessage)
        }
    }

    /// Read-only guidance at the history screen's start-workout entry. The
    /// generated session is still launched through the typed adjustment model;
    /// completed history is never changed.
    private var bestNextEntry: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text("Start a guided 20-minute session")
                .font(AppTheme.Typography.labelMedium)
                .foregroundColor(AppTheme.Text.primary)
            Text("Best Next adapts effort when recovery calls for a lighter or active-recovery workout. You can always use your standard session.")
                .font(AppTheme.Typography.bodySmall)
                .foregroundColor(AppTheme.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                startQuickWorkout()
            } label: {
                Label("Best Next 20 Min", systemImage: "timer")
            }
            .disabled(bestNextViewModel.isBuilding)
            .accessibilityHint("Starts a read-only guided workout and applies any recovery adjustment")

            Button {
                startQuickWorkout(useStandardSession: true)
            } label: {
                Label("Use Standard Session", systemImage: "figure.strengthtraining.traditional")
            }
            .font(AppTheme.Typography.labelMedium)
            .foregroundColor(AppTheme.Accent.orange)
            .disabled(bestNextViewModel.isBuilding)
            .accessibilityLabel("Use Standard Session")
            .accessibilityHint("Starts a 20-minute workout without recovery adjustments")
        }
        .padding(.horizontal, AppTheme.Spacing.lg)
        .padding(.vertical, AppTheme.Spacing.sm)
        .background(AppTheme.Background.cream)
    }

    private func startQuickWorkout(useStandardSession: Bool = false) {
        Task {
            bestNextViewModel.updateGuestState(authViewModel.isGuest)
            if let result = await bestNextViewModel.buildWorkout(useStandardSession: useStandardSession) {
                activeWorkoutSession = ActiveWorkoutSessionViewModel(workout: result.workout)
            }
        }
    }

    private var filterChipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppTheme.Spacing.sm) {
                ForEach(WorkoutHistoryFilter.allCases) { filter in
                    filterChipButton(for: filter)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.lg)
            .padding(.vertical, AppTheme.Spacing.xs)
        }
        .background(AppTheme.Background.cream)
    }

    private func filterChipButton(for filter: WorkoutHistoryFilter) -> some View {
        let isSelected = viewModel.selectedFilter == filter
        return Button {
            viewModel.selectedFilter = filter
        } label: {
            Text(filter.rawValue)
                .font(AppTheme.Typography.labelMedium)
                .padding(.horizontal, AppTheme.Spacing.md)
                .padding(.vertical, 6)
                .background(isSelected ? AppTheme.Accent.orange : AppTheme.Background.cream.opacity(0.8))
                .foregroundColor(isSelected ? AppTheme.Background.cream : AppTheme.Text.secondary)
                .cornerRadius(AppTheme.CornerRadius.small)
                .overlay(
                    RoundedRectangle(cornerRadius: AppTheme.CornerRadius.small)
                        .stroke(
                            isSelected ? AppTheme.Accent.orange : AppTheme.Text.secondary.opacity(0.2),
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(filter.rawValue) filter")
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: AppTheme.Spacing.xl) {
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(.largeTitle))
                .foregroundColor(AppTheme.Accent.gold.opacity(0.5))
                .accessibilityHidden(true)

            Text("No Workouts Yet")
                .font(AppTheme.Typography.headlineMedium)
                .foregroundColor(AppTheme.Text.primary)

            Text("Start your first workout to begin tracking your progress")
                .font(AppTheme.Typography.bodyMedium)
                .foregroundColor(AppTheme.Text.secondary)
                .multilineTextAlignment(.center)

            Button("Start This Workout") {
                viewModel.showingNewWorkout = true
            }
            .artDecoButton(style: .primary)
        }
        .padding(AppTheme.Spacing.xxl)
    }

    // MARK: - Workout List

    private var workoutList: some View {
        Group {
            if viewModel.filteredWorkouts.isEmpty {
                emptyFilteredState
            } else {
                List {
                    if let resumeCandidate = viewModel.resumeCandidate,
                       viewModel.selectedFilter == .all || viewModel.selectedFilter == .strength {
                        Section {
                            NavigationLink(destination: WorkoutDetailView(workoutId: resumeCandidate.id)) {
                                HStack(spacing: AppTheme.Spacing.md) {
                                    Image(systemName: "arrow.forward.circle.fill")
                                        .font(.title3)
                                        .foregroundColor(AppTheme.Accent.orange)
                                        .accessibilityHidden(true)

                                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                                        Text("Resume \(resumeCandidate.name)")
                                            .font(AppTheme.Typography.headlineMedium)
                                            .foregroundColor(AppTheme.Text.primary)

                                        Text("Incomplete workouts stay resumable for 24 hours.")
                                            .font(AppTheme.Typography.bodySmall)
                                            .foregroundColor(AppTheme.Text.secondary)
                                    }
                                }
                                .padding(.vertical, AppTheme.Spacing.xs)
                            }
                            .listRowBackground(AppTheme.Accent.goldLight.opacity(0.35))
                        }
                    }

                    ForEach(viewModel.filteredWorkouts) { item in
                        NavigationLink {
                            destinationView(for: item)
                        } label: {
                            WorkoutRowContent(workout: item)
                        }
                        .listRowBackground(Color.clear)
                        #if !os(watchOS)
                        .listRowSeparator(.hidden)
                        #endif
                        .swipeActions(edge: .leading) {
                            if item.isRedoable, case let .workout(workoutId) = item.source {
                                Button {
                                    Task {
                                        if let session = await viewModel.redoWorkout(id: workoutId) {
                                            activeWorkoutSession = session
                                        }
                                    }
                                } label: {
                                    Label("Redo", systemImage: "arrow.counterclockwise")
                                }
                                .tint(AppTheme.Accent.orange)
                            }
                        }
                        .deleteDisabled(item.source.isBenchmark)
                    }
                    .onDelete { indexSet in
                        let itemsToDelete: [WorkoutListItem] = indexSet.compactMap { index in
                            viewModel.filteredWorkouts.indices.contains(index) ? viewModel.filteredWorkouts[index] : nil
                        }

                        pendingDeletion = itemsToDelete
                    }
                }
                .listStyle(.plain)
                .confirmationDialog(
                    pendingDeletion.count == 1
                        ? "Delete \"\(pendingDeletion[0].name)\"?"
                        : "Delete \(pendingDeletion.count) workouts?",
                    isPresented: Binding(
                        get: { !pendingDeletion.isEmpty },
                        set: { if !$0 { pendingDeletion = [] } }
                    ),
                    titleVisibility: .visible
                ) {
                    Button("Delete", role: .destructive) {
                        let items = pendingDeletion
                        pendingDeletion = []
                        Task {
                            for item in items {
                                guard case let .workout(workoutId) = item.source else { continue }
                                await viewModel.deleteWorkout(id: workoutId)
                            }
                        }
                    }
                    Button("Cancel", role: .cancel) { pendingDeletion = [] }
                } message: {
                    Text("This removes it from your history and can't be undone.")
                }
            }
        }
    }

    private var emptyFilteredState: some View {
        VStack(spacing: AppTheme.Spacing.md) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(.title))
                .foregroundColor(AppTheme.Text.secondary.opacity(0.6))
                .accessibilityHidden(true)

            Text("No Matching Workouts")
                .font(AppTheme.Typography.headlineMedium)
                .foregroundColor(AppTheme.Text.primary)

            Text(viewModel.searchText.isEmpty
                 ? "No workouts match the \"\(viewModel.selectedFilter.rawValue)\" filter."
                 : "No workouts match \"\(viewModel.searchText)\".")
                .font(AppTheme.Typography.bodySmall)
                .foregroundColor(AppTheme.Text.secondary)
                .multilineTextAlignment(.center)

            Button("Reset Filters") {
                viewModel.selectedFilter = .all
                viewModel.searchText = ""
            }
            .font(AppTheme.Typography.labelMedium)
            .foregroundColor(AppTheme.Accent.orange)
            .padding(.top, AppTheme.Spacing.xs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(AppTheme.Spacing.xl)
    }

    @ViewBuilder
    private func destinationView(for item: WorkoutListItem) -> some View {
        switch item.source {
        case .workout(let workoutId):
            WorkoutDetailView(workoutId: workoutId)
        case .benchmark(_, let benchmarkId, _):
            BenchmarkDetailView(benchmarkId: benchmarkId)
        }
    }
}
