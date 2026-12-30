import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - ActiveWorkoutView
//
// Full-screen modal that guides users through a workout set-by-set.
// Connects to ActiveWorkoutSessionViewModel which handles all business logic.

#if os(watchOS)
@available(watchOS 11.0, *)
public struct ActiveWorkoutView: View {
    @ObservedObject var viewModel: ActiveWorkoutSessionViewModel

    public init(viewModel: ActiveWorkoutSessionViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        WatchWorkoutSessionView(viewModel: viewModel)
    }
}
#else
@available(iOS 18.0, macOS 15.0, *)
public struct ActiveWorkoutView: View {
    @ObservedObject var viewModel: ActiveWorkoutSessionViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @EnvironmentObject private var authViewModel: AuthViewModel
    @ObservedObject private var syncDiagnostics = SyncQueueDiagnosticsService.shared
    @State private var showAbandonAlert = false

    private var isTabletopOrWide: Bool {
        horizontalSizeClass == .regular || verticalSizeClass == .compact
    }
    @State private var weightInput: String = ""
    @State private var repsInput: String = ""
    @State private var showingSwapSheet = false
    @State private var showingSwapConfirm = false
    @State private var showingWorkoutShare = false
    @State private var showingWorkoutDetails = false
    @State private var showingWorkoutOptionsDialog = false
    @State private var showingAddExerciseSheet = false
    @State private var showingReorderSheet = false
    @State private var pendingSwap: SubstitutionRanker.RankedSubstitution?
    @State private var showingStationTakenPicker = false
    @State private var showingStationTakenSwapSheet = false
    @State private var selectedBlockedStation: BlockedStationKind?
    @State private var stationTakenExercise: StationTakenExerciseSnapshot?
    @State private var pendingStationTakenExercise: StationTakenExerciseSnapshot?
    @State private var stationTakenSwaps: [SubstitutionRanker.RankedSubstitution] = []
    @State private var showingEquipmentConversionPicker = false
    @State private var selectedSetRPE: Int?
    @State private var showingCompletionCheckIn = false
    @State private var showingPlateCalculator = false
    @State private var showingWarmupRamp = false
    @State private var showingFullScreenRestTimer = false
    @State private var showingTechniqueSheet = false
    @State private var undoBlockedReason: String?
    @State private var equipmentProfiles: [EquipmentProfile] = []
    @ScaledMetric(relativeTo: .largeTitle) private var restTimerFontSize: CGFloat = 40
    @FocusState private var isWeightFocused: Bool
    @FocusState private var isRepsFocused: Bool

    private struct CompletionInput {
        let reps: Int
        let weight: Double
        let setRPE: Int?
    }

    public init(viewModel: ActiveWorkoutSessionViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ZStack {
            if viewModel.isComplete {
                completionView
            } else {
                activeWorkoutView
            }

            if let celebration = viewModel.activeCelebrationBanner {
                ArtDecoCelebrationOverlay(
                    title: celebrationTitle(celebration).uppercased(),
                    subtitle: celebrationSubtitle(celebration, unit: viewModel.weightUnit == .kg ? "kg" : "lb"),
                    onDismiss: {
                        viewModel.activeCelebrationBanner = nil
                    }
                )
                .zIndex(100)
            }
        }
        .artDecoBackground()
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneToolbar(
            onPrevious: { isRepsFocused = true },
            onNext: { isWeightFocused = true },
            onDone: {
                isWeightFocused = false
                isRepsFocused = false
            }
        )
        .interactiveDismissDisabled(!viewModel.isComplete && viewModel.saveState == .saveFailed)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                Text(viewModel.saveState.message)
                    .font(AppTheme.Typography.labelSmall)
                if let error = viewModel.errorMessage {
                    Text(error).font(AppTheme.Typography.bodySmall)
                }
                if viewModel.saveState == .saveFailed || viewModel.saveState == .syncPending {
                    HStack {
                        Button(viewModel.saveState == .saveFailed ? "Retry Save" : "Retry Sync") {
                            Task { await viewModel.retrySave() }
                        }
                        .disabled(viewModel.isFinishing)
                        if let supportURL = URL(string: "https://sundeefundee.com/support/") {
                            Link("Contact support", destination: supportURL)
                        }
                    }
                }
            }
            .foregroundStyle(AppTheme.Text.primary)
            .padding(AppTheme.Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.Background.card)
        }
        .alert("Confirm original weight unit", isPresented: Binding(
            get: { viewModel.needsWeightUnitConfirmation }, set: { _ in }
        )) {
            Button("This workout was in pounds") {
                Task { await viewModel.confirmLegacyWeightUnit(.lbs) }
            }
            Button("This workout was in kilograms") {
                Task { await viewModel.confirmLegacyWeightUnit(.kg) }
            }
        } message: {
            Text("This older workout did not record its weight unit. Choose the unit used when it was created; your current preference cannot safely determine it.")
        }
        .alert("Abandon Workout?", isPresented: $showAbandonAlert) {
            Button("Keep Going", role: .cancel) { }
            Button("Abandon", role: .destructive) {
                Task {
                    if await viewModel.abandonWorkout() { dismiss() }
                }
            }
        } message: {
            Text("Your progress will be saved. Are you sure you want to stop this workout?")
        }
        .alert("Couldn't undo changes", isPresented: Binding(
            get: { undoBlockedReason != nil },
            set: { if !$0 { undoBlockedReason = nil } }
        )) {
            Button("OK") { undoBlockedReason = nil }
        } message: {
            Text(undoBlockedReason ?? "")
        }
        .onAppear {
            viewModel.beginSession()
            Task {
                await loadEquipmentProfiles()
            }
        }
        #if os(iOS)
        .sheet(item: $viewModel.pendingPRShare) { pr in
            ShareCardSheet(
                variant: .newPR(
                    exerciseName: pr.exerciseName,
                    weight: pr.weight,
                    unit: pr.unit,
                    previousBest: pr.previousBest
                ),
                defaultAspect: .story,
                shareContext: ShareContext(
                    surface: .personalRecord,
                    sourceID: pr.exerciseName,
                    title: "\(pr.exerciseName) \(pr.weight) \(pr.unit)"
                )
            )
        }
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: $showingFullScreenRestTimer) {
            RestTimerOverlayView(viewModel: viewModel) {
                showingFullScreenRestTimer = false
            }
        }
        #endif
        #if os(iOS)
        .sheet(isPresented: $showingWorkoutShare) {
            ShareCardSheet(
                variant: .completedWorkout(workout: viewModel.workout, personalRecords: []),
                defaultAspect: .story,
                shareContext: ShareContext(
                    surface: .completedWorkout,
                    sourceID: viewModel.workout.id,
                    title: viewModel.workout.name
                )
            )
        }
        #endif
        .sheet(isPresented: $showingSwapSheet) {
            if let exercise = viewModel.currentExercise {
                SubstitutionPickerSheet(exerciseName: exercise.name) { sub in
                    selectSubstitution(sub)
                }
            }
        }
        .sheet(isPresented: $showingStationTakenSwapSheet) {
            stationTakenSwapSheet
        }
        .alert("Swap Exercise", isPresented: $showingSwapConfirm, presenting: pendingSwap) { sub in
            Button("Keep Logged Sets & Continue") {
                executeSwap(sub: sub, keepCompletedSets: true)
            }
            Button("Start Over (Reset Progress)", role: .destructive) {
                executeSwap(sub: sub, keepCompletedSets: false)
            }
            Button("Cancel", role: .cancel) {
                pendingStationTakenExercise = nil
                pendingSwap = nil
            }
        } message: { sub in
            let exerciseName = viewModel.currentExercise?.name ?? "this exercise"
            Text("You've already completed sets on \(exerciseName). Would you like to keep those completed sets and continue remaining sets with \(sub.exerciseName), or reset and start over?")
        }
        .sheet(isPresented: $viewModel.showStartingWeightCalibrationSheet) {
            startingWeightCalibrationSheetView
        }
        .sheet(isPresented: $showingPlateCalculator) {
            plateCalculatorSheetView
        }
        .sheet(isPresented: $showingWarmupRamp) {
            warmupRampSheetView
        }
        .sheet(isPresented: $showingAddExerciseSheet) {
            ExercisePickerView { selectedNames in
                viewModel.addExercises(selectedNames)
            }
        }
        .sheet(isPresented: $showingReorderSheet) {
            ReorderExercisesSheet(viewModel: viewModel)
        }
        .confirmationDialog("Convert Equipment", isPresented: $showingEquipmentConversionPicker) {
            ForEach(equipmentProfiles) { profile in
                Button("\(profile.name) - \(profile.equipment.displayName)") {
                    Task {
                        await viewModel.convertWorkout(to: profile.equipment)
                    }
                }
            }

            ForEach(EquipmentAccess.userSelectableDefaults, id: \.self) { equipment in
                Button(equipment.displayName) {
                    Task {
                        await viewModel.convertWorkout(to: equipment)
                    }
                }
            }
        } message: {
            Text("Update this workout to match your available equipment.")
        }
        .confirmationDialog("Workout Options", isPresented: $showingWorkoutOptionsDialog) {
            Button(showingWorkoutDetails ? "Hide details" : "Show details") {
                showingWorkoutDetails.toggle()
            }

            Button("Convert Equipment") {
                showingEquipmentConversionPicker = true
            }

            Button("Swap Exercise") {
                showingSwapSheet = true
            }

            Button("Add Exercise") {
                showingAddExerciseSheet = true
            }

            Button("Reorder Exercises") {
                showingReorderSheet = true
            }

            Button("Station Taken") {
                showingStationTakenPicker = true
            }

            Button("View Technique Cues") {
                showingTechniqueSheet = true
            }

            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Choose an adjustment for this workout.")
        }
        .sheet(isPresented: $showingTechniqueSheet) {
            if let exercise = viewModel.currentExercise {
                ExerciseTechniqueSheet(exerciseName: exercise.name)
            }
        }
        .confirmationDialog("Station taken", isPresented: $showingStationTakenPicker) {
            ForEach(BlockedStationKind.allCases, id: \.self) { station in
                Button(station.displayName) {
                    guard let exercise = currentStationTakenExerciseSnapshot() else {
                        resetStationTakenState()
                        return
                    }
                    selectedBlockedStation = station
                    stationTakenExercise = exercise
                    Task {
                        await loadStationTakenSwaps(
                            blockedStation: station,
                            exercise: exercise
                        )
                    }
                }
            }

            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Which station is unavailable?")
        }
        .sheet(isPresented: $showingCompletionCheckIn) {
            WorkoutCompletionCheckInSheet(
                viewModel: WorkoutCompletionCheckInViewModel(
                    workoutID: viewModel.workout.id,
                    initialSessionRPE: selectedSetRPE
                )
            ) {
                showingCompletionCheckIn = false
            }
        }
        .onChange(of: viewModel.isComplete) { _, isComplete in
            if isComplete {
                showingCompletionCheckIn = true
            }
        }
        .onChange(of: viewModel.currentExerciseIndex) { _, _ in
            if let exercise = stationTakenExercise,
               !currentExerciseMatches(exercise) {
                resetStationTakenState()
            }
        }
    }

    // MARK: - Active Workout View

    private var activeWorkoutView: some View {
        Group {
            if isTabletopOrWide {
                tabletopWorkoutView
            } else {
                standardWorkoutView
            }
        }
    }

    private var standardWorkoutView: some View {
        ScrollView {
            VStack(spacing: AppTheme.Spacing.lg) {
                // Header
                headerBar
                    .padding(.horizontal, AppTheme.Spacing.lg)
                    .padding(.top, AppTheme.Spacing.lg)

                // Progress Section
                progressSection
                    .padding(.horizontal, AppTheme.Spacing.lg)

                if showingWorkoutDetails {
                    if let decision = viewModel.adaptationDecisionRecord, viewModel.completedSets == 0 {
                        adaptationDecisionCard(decision)
                            .padding(.horizontal, AppTheme.Spacing.lg)
                    }

                    if !viewModel.lastEquipmentConversionChanges.isEmpty {
                        conversionSummaryCard
                            .padding(.horizontal, AppTheme.Spacing.lg)
                    }

                    if viewModel.canStartWarmup, let warmupBlock = viewModel.pendingWarmupBlock {
                        warmupStartCard(warmupBlock)
                            .padding(.horizontal, AppTheme.Spacing.lg)
                    }
                }

                if let notice = viewModel.autoregulationNotice {
                    HStack(spacing: AppTheme.Spacing.xs) {
                        Image(systemName: "sparkles")
                            .accessibilityHidden(true)
                            .foregroundColor(AppTheme.Accent.gold)
                        Text(notice)
                            .font(AppTheme.Typography.labelSmall)
                            .foregroundColor(AppTheme.Accent.gold)
                    }
                    .padding(AppTheme.Spacing.sm)
                    .background(AppTheme.Background.card)
                    .cornerRadius(AppTheme.CornerRadius.small)
                    .padding(.horizontal, AppTheme.Spacing.lg)
                }

                // Rest Timer (conditional)
                if viewModel.isResting {
                    restTimerCard
                        .padding(.horizontal, AppTheme.Spacing.lg)
                }

                // Current Exercise Card
                currentExerciseCard
                    .padding(.horizontal, AppTheme.Spacing.lg)

                // Spacer for button
                Spacer()
                    .frame(height: AppTheme.Spacing.xxl)
            }
            .padding(.bottom, AppTheme.Spacing.xl)
        }
        .safeAreaInset(edge: .bottom) {
            completeSetButton
                .padding(AppTheme.Spacing.lg)
                .background(AppTheme.Background.cream)
        }
    }

    // MARK: - Tabletop / Wide Gym View

    private var tabletopWorkoutView: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.horizontal, AppTheme.Spacing.lg)
                .padding(.vertical, AppTheme.Spacing.md)
                .background(AppTheme.Background.cream)

            HStack(alignment: .top, spacing: AppTheme.Spacing.lg) {
                // Glanceable Pane (Rest timer, targets, cues, progress)
                ScrollView {
                    VStack(spacing: AppTheme.Spacing.md) {
                        progressSection

                        if let notice = viewModel.autoregulationNotice {
                            HStack(spacing: AppTheme.Spacing.xs) {
                                Image(systemName: "sparkles")
                                    .accessibilityHidden(true)
                                    .foregroundColor(AppTheme.Accent.gold)
                                Text(notice)
                                    .font(AppTheme.Typography.labelSmall)
                                    .foregroundColor(AppTheme.Accent.gold)
                            }
                            .padding(AppTheme.Spacing.sm)
                            .background(AppTheme.Background.card)
                            .cornerRadius(AppTheme.CornerRadius.small)
                        }

                        if viewModel.isResting {
                            restTimerCard
                        }

                        glanceableExerciseOverviewCard

                        if showingWorkoutDetails {
                            if let decision = viewModel.adaptationDecisionRecord, viewModel.completedSets == 0 {
                                adaptationDecisionCard(decision)
                            }

                            if !viewModel.lastEquipmentConversionChanges.isEmpty {
                                conversionSummaryCard
                            }

                            if viewModel.canStartWarmup, let warmupBlock = viewModel.pendingWarmupBlock {
                                warmupStartCard(warmupBlock)
                            }
                        }
                    }
                    .padding(.horizontal, AppTheme.Spacing.md)
                    .padding(.bottom, AppTheme.Spacing.lg)
                }
                .frame(maxWidth: .infinity)

                // Interactive Logging Deck (Inputs, Steppers, Complete Set, Quick actions)
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: AppTheme.Spacing.md) {
                            interactiveLoggingCard
                            quickActionsRow
                        }
                        .padding(.horizontal, AppTheme.Spacing.md)
                        .padding(.bottom, AppTheme.Spacing.md)
                    }

                    completeSetButton
                        .padding(.horizontal, AppTheme.Spacing.md)
                        .padding(.bottom, AppTheme.Spacing.lg)
                        .background(AppTheme.Background.cream)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var glanceableExerciseOverviewCard: some View {
        ArtDecoCard {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                if let exercise = viewModel.currentExercise {
                    HStack {
                        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                            if let group = exercise.grouping {
                                HStack(spacing: AppTheme.Spacing.xs) {
                                    Text(group.groupType == .circuit ? "CIRCUIT" : "SUPERSET")
                                        .font(AppTheme.Typography.labelSmall)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(AppTheme.Accent.orange.opacity(0.15))
                                        .foregroundColor(AppTheme.Accent.orange)
                                        .cornerRadius(AppTheme.CornerRadius.small)

                                    Text(group.label)
                                        .font(AppTheme.Typography.labelSmall)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(AppTheme.Accent.gold.opacity(0.2))
                                        .foregroundColor(AppTheme.Accent.gold)
                                        .cornerRadius(AppTheme.CornerRadius.small)
                                }
                            }

                            Text(exercise.name)
                                .font(AppTheme.Typography.headlineLarge)
                                .foregroundColor(AppTheme.Text.primary)

                            if let set = viewModel.currentSet {
                                Text("Set \(viewModel.currentSetIndex + 1) of \(exercise.targetSets.count)")
                                    .font(AppTheme.Typography.labelMedium)
                                    .foregroundColor(AppTheme.Accent.gold)
                            }
                        }

                        Spacer()

                        if exercise.bodyweight > 0 {
                            Text("Bodyweight")
                                .font(AppTheme.Typography.labelSmall)
                                .padding(.horizontal, AppTheme.Spacing.sm)
                                .padding(.vertical, AppTheme.Spacing.xs)
                                .background(AppTheme.Accent.gold.opacity(0.15))
                                .foregroundColor(AppTheme.Accent.gold)
                                .cornerRadius(AppTheme.CornerRadius.small)
                        }
                    }

                    if let set = viewModel.currentSet {
                        HStack(spacing: AppTheme.Spacing.sm) {
                            statBox(value: "\(set.reps)", label: "Target Reps")

                            let weightText: String = {
                                if exercise.bodyweight > 0 && set.prescribedWeight == 0 {
                                    return "BW"
                                }
                                if set.prescribedWeight > 0 {
                                    return set.prescribedWeight.formatted(.number.grouping(.never))
                                }
                                if let pct = set.prescribedPercentage {
                                    return "\(Int(pct * 100))%"
                                }
                                return "--"
                            }()
                            statBox(value: weightText, label: "Target Load")

                            let restText = exercise.restMinutes > 0
                                ? "\(Int(exercise.restMinutes * 60))s"
                                : "—"
                            statBox(value: restText, label: "Rest Target")
                        }
                    }

                    if let cue = ExerciseTechniqueLibrary.cue(for: exercise.name) {
                        techniqueDisclosure(cue)
                    }
                } else {
                    Text("No current exercise")
                        .font(AppTheme.Typography.bodyMedium)
                        .foregroundColor(AppTheme.Text.secondary)
                }
            }
        }
    }

    private var interactiveLoggingCard: some View {
        ArtDecoCard {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                HStack {
                    if let group = viewModel.currentExercise?.grouping {
                        Text(group.label)
                            .font(AppTheme.Typography.labelSmall)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AppTheme.Accent.gold.opacity(0.2))
                            .foregroundColor(AppTheme.Accent.gold)
                            .cornerRadius(AppTheme.CornerRadius.small)
                    }

                    Text("Log Set")
                        .font(AppTheme.Typography.headlineMedium)
                        .foregroundColor(AppTheme.Text.primary)
                    Spacer()
                    if let set = viewModel.currentSet {
                        Text("Set \(viewModel.currentSetIndex + 1)")
                            .font(AppTheme.Typography.labelMedium)
                            .foregroundColor(AppTheme.Accent.gold)
                    }
                }

                if let exercise = viewModel.currentExercise, let set = viewModel.currentSet {
                    repsInputSection(prescribedReps: set.reps)
                        .padding(.top, AppTheme.Spacing.xs)

                    if exercise.bodyweight == 0 {
                        weightInputSection(prescribedWeight: set.prescribedWeight)
                            .padding(.top, AppTheme.Spacing.xs)
                    }

                    DisclosureGroup {
                        effortPicker
                            .padding(.top, AppTheme.Spacing.xs)
                    } label: {
                        Label(
                            selectedSetRPE.map { "Effort: RPE \($0)" } ?? "Add effort",
                            systemImage: "gauge.with.dots.needle.33percent"
                        )
                        .font(AppTheme.Typography.labelLarge)
                        .foregroundColor(AppTheme.Text.primary)
                    }
                    .tint(AppTheme.Accent.gold)
                    .padding(.top, AppTheme.Spacing.xs)
                } else {
                    Text("No current exercise")
                        .font(AppTheme.Typography.bodyMedium)
                        .foregroundColor(AppTheme.Text.secondary)
                }
            }
        }
    }

    private var quickActionsRow: some View {
        HStack(spacing: AppTheme.Spacing.sm) {
            Button {
                showingSwapSheet = true
            } label: {
                Label("Swap", systemImage: "arrow.triangle.2.circlepath")
                    .font(AppTheme.Typography.labelSmall)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ArtDecoButtonStyle(style: .secondary))

            Button {
                showingAddExerciseSheet = true
            } label: {
                Label("Add", systemImage: "plus")
                    .font(AppTheme.Typography.labelSmall)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ArtDecoButtonStyle(style: .secondary))

            Button {
                showingStationTakenPicker = true
            } label: {
                Label("Station Taken", systemImage: "exclamationmark.triangle")
                    .font(AppTheme.Typography.labelSmall)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ArtDecoButtonStyle(style: .ghost))
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack {
            // Close button
            Button {
                showAbandonAlert = true
            } label: {
                Text("Close")
                    .font(AppTheme.Typography.labelMedium)
                    .foregroundColor(AppTheme.Text.secondary)
            }
            .accessibilityLabel("Abandon workout")

            Spacer()

            // Workout name
            Text(viewModel.workout.name)
                .font(AppTheme.Typography.headlineMedium)
                .foregroundColor(AppTheme.Text.primary)
                .lineLimit(1)

            Spacer()

            // Elapsed time
            Text(elapsedTimeText)
                .font(AppTheme.Typography.monoLarge)
                .foregroundColor(AppTheme.Text.orange)

            Button {
                showingWorkoutOptionsDialog = true
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundColor(AppTheme.Text.secondary)
            }
            .accessibilityLabel("Workout options")
        }
    }

    private var elapsedTimeText: String {
        let minutes = Int(viewModel.elapsedSeconds) / 60
        let seconds = Int(viewModel.elapsedSeconds) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    @MainActor
    private func loadEquipmentProfiles() async {
        let service = EquipmentProfileService(dataClient: DataClientFactory.shared.client)
        equipmentProfiles = await service.loadProfiles()
    }

    // MARK: - Progress Section

    private var progressSection: some View {
        Button {
            showingReorderSheet = true
        } label: {
            VStack(spacing: AppTheme.Spacing.sm) {
                // Segmented bar
                HStack(spacing: AppTheme.Spacing.xs) {
                    ForEach(0..<viewModel.workout.exercises.count, id: \.self) { index in
                        let exercise = viewModel.workout.exercises[index]
                        let isComplete = exercise.targetSets.allSatisfy { $0.isComplete }
                        let isCurrent = index == viewModel.currentExerciseIndex

                        RoundedRectangle(cornerRadius: 3)
                            .fill(isComplete ? AppTheme.Accent.orange :
                                  isCurrent ? AppTheme.Accent.orange.opacity(0.5) :
                                    AppTheme.Text.secondary.opacity(0.2))
                            .frame(height: 6)
                            .frame(maxWidth: .infinity)
                    }
                }

                // Progress text
                HStack(spacing: AppTheme.Spacing.xs) {
                    Text("\(viewModel.completedSets) of \(viewModel.totalSets) sets")
                    Text("·")
                    Text("Exercise \(viewModel.currentExerciseIndex + 1) of \(viewModel.workout.exercises.count)")
                    Image(systemName: "arrow.up.arrow.down")
                        .accessibilityHidden(true)
                        .font(.system(size: 9, weight: .bold))
                }
                .font(AppTheme.Typography.labelSmall)
                .foregroundColor(AppTheme.Text.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reorder exercises or switch active exercise")
    }

    private func adaptationDecisionCard(_ decision: WorkoutAdaptationDecisionRecord) -> some View {
        ArtDecoCard {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                HStack(alignment: .top, spacing: AppTheme.Spacing.sm) {
                    Image(systemName: "sparkles")
                        .font(.title3)
                        .foregroundColor(AppTheme.Accent.gold)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        Text("What changed")
                            .font(AppTheme.Typography.headlineSmall)
                            .foregroundColor(AppTheme.Text.primary)

                        ForEach(decision.reasonText.prefix(4), id: \.self) { reason in
                            Text(reason)
                                .font(AppTheme.Typography.bodySmall)
                                .foregroundColor(AppTheme.Text.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if !viewModel.currentExerciseHasProgress && viewModel.completedSets == 0 {
                    Button {
                        Task {
                            let result = await viewModel.undoAdaptationChanges()
                            if case .blocked(let reason) = result {
                                undoBlockedReason = reason
                            }
                        }
                    } label: {
                        Label("Undo changes", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ArtDecoButtonStyle(style: .secondary))
                }
            }
        }
    }

    private var conversionSummaryCard: some View {
        ArtDecoCard {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                Text("Equipment Conversion Applied")
                    .font(AppTheme.Typography.headlineSmall)
                    .foregroundColor(AppTheme.Text.primary)

                ForEach(viewModel.lastEquipmentConversionChanges.prefix(2)) { change in
                    Text("\(change.fromExercise) -> \(change.toExercise)")
                        .font(AppTheme.Typography.bodySmall)
                        .foregroundColor(AppTheme.Text.secondary)
                }
            }
        }
    }

    private func warmupStartCard(_ block: WarmupBlock) -> some View {
        ArtDecoCard {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                HStack(alignment: .top, spacing: AppTheme.Spacing.sm) {
                    Image(systemName: "figure.flexibility")
                        .accessibilityHidden(true)
                        .font(.title3)
                        .foregroundColor(AppTheme.Accent.gold)

                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        Text(block.title)
                            .font(AppTheme.Typography.headlineSmall)
                            .foregroundColor(AppTheme.Text.primary)

                        Text("\(block.estimatedMinutes) min · \(block.exercises.count) moves")
                            .font(AppTheme.Typography.labelSmall)
                            .foregroundColor(AppTheme.Text.secondary)

                        if let reason = block.reasons.first {
                            Text(reason)
                                .font(AppTheme.Typography.bodySmall)
                                .foregroundColor(AppTheme.Text.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                Button {
                    Task {
                        await viewModel.applyWarmup()
                    }
                } label: {
                    Label("Start Warmup", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ArtDecoButtonStyle(style: .secondary))
            }
        }
    }

    // MARK: - Current Exercise Card

    private var currentExerciseCard: some View {
        ArtDecoCard {
            VStack(spacing: AppTheme.Spacing.md) {
                if let exercise = viewModel.currentExercise {
                    HStack(spacing: AppTheme.Spacing.sm) {
                        Text(exercise.name)
                            .font(AppTheme.Typography.headlineLarge)
                            .foregroundColor(AppTheme.Text.primary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let cue = ExerciseTechniqueLibrary.cue(for: exercise.name) {
                        techniqueDisclosure(cue)
                    }

                    if let set = viewModel.currentSet {
                        Text("Set \(viewModel.currentSetIndex + 1) of \(exercise.targetSets.count)")
                            .font(AppTheme.Typography.bodySmall)
                            .foregroundColor(AppTheme.Text.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: AppTheme.Spacing.sm) {
                            statBox(value: "\(set.reps)", label: "Reps")

                            let weightText: String = {
                                if exercise.bodyweight > 0 && set.prescribedWeight == 0 {
                                    return "BW"
                                }
                                if set.prescribedWeight > 0 {
                                    return set.prescribedWeight.formatted(.number.grouping(.never))
                                }
                                if let pct = set.prescribedPercentage {
                                    return "\(Int(pct * 100))%"
                                }
                                return "--"
                            }()
                            statBox(value: weightText, label: "Weight")

                            let restText = exercise.restMinutes > 0
                                ? "\(Int(exercise.restMinutes * 60))s"
                                : "—"
                            statBox(value: restText, label: "Rest")
                        }

                        // Reps input (always shown)
                        repsInputSection(prescribedReps: set.reps)
                            .padding(.top, AppTheme.Spacing.xs)

                        if exercise.bodyweight == 0 {
                            weightInputSection(prescribedWeight: set.prescribedWeight)
                                .padding(.top, AppTheme.Spacing.xs)

                            if isBarbellExercise(exercise.name) {
                                PlateBreakdownView(
                                    targetWeight: Double(weightInput) ?? set.prescribedWeight,
                                    barWeight: viewModel.barWeight,
                                    unit: viewModel.weightUnit
                                )
                                .padding(.top, AppTheme.Spacing.xs)
                            }
                        }

                        DisclosureGroup {
                            effortPicker
                                .padding(.top, AppTheme.Spacing.xs)
                        } label: {
                            Label(
                                selectedSetRPE.map { "Effort: RPE \($0)" } ?? "Add effort",
                                systemImage: "gauge.with.dots.needle.33percent"
                            )
                            .font(AppTheme.Typography.labelLarge)
                            .foregroundColor(AppTheme.Text.primary)
                        }
                        .tint(AppTheme.Accent.gold)
                        .padding(.top, AppTheme.Spacing.xs)
                    }
                } else {
                    Text("No current exercise")
                        .font(AppTheme.Typography.bodyMedium)
                        .foregroundColor(AppTheme.Text.secondary)
                }
            }
        }
        .onChange(of: viewModel.currentSetIndex) { _, _ in resetWeightInput() }
        .onChange(of: viewModel.currentExerciseIndex) { _, _ in resetWeightInput() }
        .onAppear { resetWeightInput() }
    }

    private var effortPicker: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text("Effort")
                .font(AppTheme.Typography.labelMedium)
                .foregroundColor(AppTheme.Text.secondary)

            HStack(spacing: AppTheme.Spacing.xs) {
                effortButton(title: "Skip", value: nil)
                ForEach(6...10, id: \.self) { rpe in
                    effortButton(title: "\(rpe)", value: rpe)
                }
            }
        }
    }

    private func effortButton(title: String, value: Int?) -> some View {
        let isSelected = selectedSetRPE == value
        return Button {
            selectedSetRPE = value
        } label: {
            Text(title)
                .font(AppTheme.Typography.labelSmall)
                .foregroundColor(isSelected ? AppTheme.Text.cream : AppTheme.Text.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(isSelected ? AppTheme.Accent.orange : AppTheme.Background.cream.opacity(0.55))
                .cornerRadius(AppTheme.CornerRadius.small)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(value.map { "RPE \($0)" } ?? "Skip effort")
    }

    private func techniqueDisclosure(_ cue: ExerciseTechniqueCue) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                techniqueCueList(title: "Setup", items: cue.setupCues)
                techniqueCueList(title: "Watch for", items: cue.commonMistakes)

                if let regression = cue.regression {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        Text("Scale")
                            .font(AppTheme.Typography.labelMedium)
                            .foregroundColor(AppTheme.Text.secondary)

                        Text(regression)
                            .font(AppTheme.Typography.bodySmall)
                            .foregroundColor(AppTheme.Text.primary)
                    }
                }
            }
            .padding(.top, AppTheme.Spacing.sm)
        } label: {
            Label("Form", systemImage: "figure.strengthtraining.traditional")
                .font(AppTheme.Typography.labelLarge)
                .foregroundColor(AppTheme.Text.primary)
        }
        .tint(AppTheme.Accent.gold)
        .padding(AppTheme.Spacing.md)
        .background(AppTheme.Background.cream.opacity(0.45))
        .cornerRadius(AppTheme.CornerRadius.medium)
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.CornerRadius.medium)
                .stroke(AppTheme.Accent.gold.opacity(0.25), lineWidth: 1)
        )
    }

    private func techniqueCueList(title: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text(title)
                .font(AppTheme.Typography.labelMedium)
                .foregroundColor(AppTheme.Text.secondary)

            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: AppTheme.Spacing.sm) {
                    Image(systemName: "circle.fill")
                        .accessibilityHidden(true)
                        .font(AppTheme.Typography.labelMedium)
                        .foregroundColor(AppTheme.Accent.gold)
                        .padding(.top, AppTheme.Spacing.xs)

                    Text(item)
                        .font(AppTheme.Typography.bodySmall)
                        .foregroundColor(AppTheme.Text.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func repsInputSection(prescribedReps: Int) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            HStack {
                Text("Reps")
                    .font(AppTheme.Typography.labelMedium)
                    .foregroundColor(AppTheme.Text.secondary)
                Spacer()
                HStack(spacing: AppTheme.Spacing.xs) {
                    stepperButton("-1") { adjustReps(by: -1) }
                    stepperButton("+1") { adjustReps(by: 1) }
                }
            }

            TextField(
                "\(prescribedReps)",
                text: $repsInput
            )
            .font(AppTheme.Typography.displaySmall)
            .foregroundColor(AppTheme.Text.primary)
            .padding(.horizontal, AppTheme.Spacing.md)
            .padding(.vertical, AppTheme.Spacing.md)
            .frame(minHeight: 52)
            .background(AppTheme.Background.cream.opacity(0.5))
            .cornerRadius(AppTheme.CornerRadius.medium)
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.CornerRadius.medium)
                    .stroke(isRepsFocused ? AppTheme.Accent.gold : AppTheme.Text.secondary.opacity(0.3), lineWidth: 1.5)
            )
            .focused($isRepsFocused)
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
        }
    }

    private func isBarbellExercise(_ exerciseName: String) -> Bool {
        trainingExerciseCatalog.first {
            $0.id.compare(exerciseName, options: [.caseInsensitive]) == .orderedSame
        }?.equipmentTags.contains(.barbell) ?? false
    }

    private func weightInputSection(prescribedWeight: Double) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            HStack {
                Text("Weight Lifted (\(viewModel.weightUnit == .kg ? "kg" : "lb"))")
                    .font(AppTheme.Typography.labelMedium)
                    .foregroundColor(AppTheme.Text.secondary)

                Button {
                    showingPlateCalculator = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "circle.circle")
                            .accessibilityHidden(true)
                        Text("Plates")
                    }
                    .font(AppTheme.Typography.labelSmall)
                    .foregroundColor(AppTheme.Accent.gold)
                }
                .buttonStyle(.plain)

                if isBarbellExercise(viewModel.currentExercise?.name ?? "") {
                    Button {
                        showingWarmupRamp = true
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "flame")
                                .accessibilityHidden(true)
                            Text("Warmup")
                        }
                        .font(AppTheme.Typography.labelSmall)
                        .foregroundColor(AppTheme.Accent.orange)
                    }
                    .buttonStyle(.plain)
                }

                Spacer()
                HStack(spacing: AppTheme.Spacing.xs) {
                    if viewModel.weightUnit == .kg {
                        stepperButton("-2.5") { adjustWeight(by: -2.5) }
                        stepperButton("+1.25") { adjustWeight(by: 1.25) }
                        stepperButton("+2.5") { adjustWeight(by: 2.5) }
                    } else {
                        stepperButton("-5") { adjustWeight(by: -5) }
                        stepperButton("+2.5") { adjustWeight(by: 2.5) }
                        stepperButton("+5") { adjustWeight(by: 5) }
                    }
                }
            }

            TextField(
                prescribedWeight > 0 ? String(prescribedWeight) : "Enter weight",
                text: $weightInput
            )
            .font(AppTheme.Typography.displaySmall)
            .foregroundColor(AppTheme.Text.primary)
            .padding(.horizontal, AppTheme.Spacing.md)
            .padding(.vertical, AppTheme.Spacing.md)
            .frame(minHeight: 52)
            .background(AppTheme.Background.cream.opacity(0.5))
            .cornerRadius(AppTheme.CornerRadius.medium)
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.CornerRadius.medium)
                    .stroke(isWeightFocused ? AppTheme.Accent.gold : AppTheme.Text.secondary.opacity(0.3), lineWidth: 1.5)
            )
            .focused($isWeightFocused)
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
        }
    }

    private func stepperButton(_ title: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppTheme.Typography.labelSmall)
                .foregroundColor(AppTheme.Accent.orange)
                .padding(.horizontal, AppTheme.Spacing.sm)
                .padding(.vertical, AppTheme.Spacing.xs)
                .background(AppTheme.Accent.orange.opacity(0.12))
                .cornerRadius(AppTheme.CornerRadius.small)
        }
        .buttonStyle(.plain)
    }

    private func adjustWeight(by delta: Double) {
        let current = Double(weightInput) ?? (viewModel.currentSet?.prescribedWeight ?? 0)
        let newWeight = max(0, current + delta)
        if newWeight.truncatingRemainder(dividingBy: 1) == 0 {
            weightInput = String(newWeight)
        } else {
            weightInput = String(format: "%.1f", newWeight)
        }
    }

    private func adjustReps(by delta: Int) {
        let current = Int(repsInput) ?? (viewModel.currentSet?.reps ?? 0)
        let newReps = max(1, current + delta)
        repsInput = "\(newReps)"
    }

    private func resetWeightInput() {
        if let set = viewModel.currentSet {
            repsInput = "\(set.reps)"
            if set.prescribedWeight > 0 {
                weightInput = String(set.prescribedWeight)
            } else if let completedWeight = viewModel.lastCompletedWeight, completedWeight > 0 {
                weightInput = String(completedWeight)
            } else {
                weightInput = ""
            }
        } else {
            weightInput = ""
            repsInput = ""
        }
        selectedSetRPE = nil
        isWeightFocused = false
        isRepsFocused = false
    }

    private func statBox(value: String, label: String) -> some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            Text(value)
                .font(AppTheme.Typography.displaySmall)
                .foregroundColor(AppTheme.Text.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)

            Text(label)
                .font(AppTheme.Typography.labelSmall)
                .foregroundColor(AppTheme.Text.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(AppTheme.Spacing.sm)
        .background(AppTheme.Background.cream.opacity(0.5))
        .cornerRadius(AppTheme.CornerRadius.small)
    }

    // MARK: - Rest Timer Card

    private var restTimerCard: some View {
        VStack(spacing: AppTheme.Spacing.md) {
            // REST label
            Text("REST")
                .font(AppTheme.Typography.labelMedium)
                .foregroundColor(AppTheme.Accent.gold)

            // Countdown
            Text(restTimerText)
                .font(.system(size: restTimerFontSize, weight: .bold, design: .monospaced))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .foregroundColor(AppTheme.Text.cream)

            // Next set info
            if let nextSet = nextSetText {
                Text(nextSet)
                    .font(AppTheme.Typography.bodySmall)
                    .foregroundColor(AppTheme.Accent.gold)
            }

            if let reason = viewModel.restGuidanceReason {
                Text(reason)
                    .font(AppTheme.Typography.bodySmall)
                    .foregroundColor(AppTheme.Text.cream.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Controls row: Full Screen & Skip Rest
            HStack(spacing: AppTheme.Spacing.md) {
                Button {
                    showingFullScreenRestTimer = true
                    HapticFeedback.light()
                } label: {
                    Label("Breathing", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(AppTheme.Typography.labelMedium)
                        .foregroundColor(AppTheme.Accent.gold)
                        .padding(.horizontal, AppTheme.Spacing.md)
                        .padding(.vertical, AppTheme.Spacing.sm)
                        .background(AppTheme.Background.navy.opacity(0.5))
                        .cornerRadius(AppTheme.CornerRadius.medium)
                }
                .accessibilityLabel("Open full screen rest timer and breathing pacer")

                Button {
                    viewModel.skipRest()
                } label: {
                    Text("Skip Rest")
                        .font(AppTheme.Typography.labelMedium)
                        .foregroundColor(AppTheme.Accent.gold)
                        .padding(.horizontal, AppTheme.Spacing.lg)
                        .padding(.vertical, AppTheme.Spacing.sm)
                        .background(AppTheme.Background.navy.opacity(0.5))
                        .cornerRadius(AppTheme.CornerRadius.medium)
                }
                .accessibilityHint("Skip the remaining rest time")
            }
        }
        .padding(AppTheme.Spacing.xl)
        .background(AppTheme.Background.navy)
        .cornerRadius(AppTheme.CornerRadius.large)
        .contentShape(Rectangle())
        .onTapGesture {
            showingFullScreenRestTimer = true
        }
    }

    private var restTimerText: String {
        let seconds = Int(max(0, viewModel.restTimeRemaining))
        let minutes = seconds / 60
        let remainingSeconds = seconds % 60
        return String(format: "%d:%02d", minutes, remainingSeconds)
    }

    private var nextSetText: String? {
        guard let exercise = viewModel.currentExercise else { return nil }

        if viewModel.isResting, let set = viewModel.currentSet {
            return "Next: Set \(viewModel.currentSetIndex + 1) · \(set.reps) reps"
        }

        if viewModel.hasNextSet {
            let nextSetIndex = viewModel.currentSetIndex + 1
            if let nextSet = exercise.targetSets[safe: nextSetIndex] {
                return "Next: Set \(nextSetIndex + 1) · \(nextSet.reps) reps"
            }
        } else if viewModel.hasNextExercise {
            let nextExerciseIndex = viewModel.currentExerciseIndex + 1
            if let nextExercise = viewModel.workout.exercises[safe: nextExerciseIndex],
               let firstSet = nextExercise.targetSets.first {
                return "Next: \(nextExercise.name) · \(firstSet.reps) reps"
            }
        }
        return nil
    }

    // MARK: - Complete Set Button

    private var completeSetButton: some View {
        Button {
            guard let set = viewModel.currentSet else { return }
            let enteredReps = Int(repsInput) ?? set.reps
            let enteredWeight = Double(weightInput) ?? set.prescribedWeight
            let input = CompletionInput(
                reps: enteredReps,
                weight: enteredWeight,
                setRPE: selectedSetRPE
            )

            completeSet(input)
        } label: {
            Text("Complete Set")
                .font(AppTheme.Typography.labelLarge)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(ArtDecoButtonStyle(style: .accent))
        .disabled(isCompleteSetButtonDisabled)
        .opacity(isCompleteSetButtonDisabled ? 0.6 : 1.0)
    }

    private var isCompleteSetButtonDisabled: Bool {
        viewModel.isResting ||
            viewModel.isComplete ||
            viewModel.isFinishing ||
            viewModel.isCompletingSet
    }

    private func completeSet(_ input: CompletionInput) {
        Task {
            await viewModel.completeSet(
                actualReps: input.reps,
                completedWeight: input.weight,
                setRPE: input.setRPE
            )
        }
    }

    @ViewBuilder
    private var startingWeightCalibrationSheetView: some View {
        StartingWeightCalibrationSheet(
            suggestions: viewModel.startingWeightSuggestions,
            onApplyAll: {
                Task {
                    await viewModel.applyStartingWeightSuggestions()
                }
            },
            onSkip: {
                viewModel.skipStartingWeightCalibration()
            }
        )
    }

    @ViewBuilder
    private var plateCalculatorSheetView: some View {
        let current = Double(weightInput) ?? (viewModel.currentSet?.prescribedWeight ?? 135)
        PlateCalculatorSheet(initialWeight: current, unit: viewModel.weightUnit)
    }

    @ViewBuilder
    private var warmupRampSheetView: some View {
        let current = Double(weightInput) ?? (viewModel.currentSet?.prescribedWeight ?? 135)
        let reps = Int(repsInput) ?? (viewModel.currentSet?.reps ?? 5)
        WarmupCalculatorSheet(
            exerciseName: viewModel.currentExercise?.name ?? "Barbell Exercise",
            workingWeight: current,
            targetReps: reps,
            unit: viewModel.weightUnit
        )
    }

    private var stationTakenSwapSheet: some View {
        NavigationStack {
            Group {
                if stationTakenSwaps.isEmpty {
                    stationTakenEmptyState
                } else {
                    stationTakenList
                }
            }
            .navigationTitle(stationTakenTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        showingStationTakenSwapSheet = false
                    }
                }
            }
        }
    }

    private var stationTakenTitle: String {
        if let station = selectedBlockedStation {
            return "\(station.displayName) taken"
        }
        return "Station taken"
    }

    private var stationTakenList: some View {
        List {
            ForEach(stationTakenSwaps.prefix(5), id: \.exerciseName) { sub in
                Button {
                    selectStationTakenSubstitution(sub)
                } label: {
                    stationTakenRow(sub)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
    }

    private var stationTakenEmptyState: some View {
        VStack(spacing: AppTheme.Spacing.md) {
            Image(systemName: "figure.strengthtraining.traditional")
                .accessibilityHidden(true)
                .font(.title)
                .foregroundColor(AppTheme.Text.secondary)
            Text("No station-safe swaps found")
                .font(AppTheme.Typography.headlineMedium)
                .foregroundColor(AppTheme.Text.primary)
            Text("Try the regular swap list or choose a different equipment setup.")
                .font(AppTheme.Typography.bodyMedium)
                .foregroundColor(AppTheme.Text.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, AppTheme.Spacing.lg)
        }
        .padding(AppTheme.Spacing.xxl)
    }

    private func stationTakenRow(_ sub: SubstitutionRanker.RankedSubstitution) -> some View {
        HStack(spacing: AppTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                Text(sub.exerciseName)
                    .font(AppTheme.Typography.headlineMedium)
                    .foregroundColor(AppTheme.Text.primary)
                Text(sub.reason)
                    .font(AppTheme.Typography.bodySmall)
                    .foregroundColor(AppTheme.Text.secondary)
                    .lineLimit(2)
            }

            Spacer()
            swapScoreDots(for: sub.score)
        }
        .padding(.vertical, AppTheme.Spacing.xs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(sub.exerciseName), \(Int(sub.score * 5)) out of 5")
    }

    private func swapScoreDots(for score: Double) -> some View {
        let filled = Int((score * 5).rounded())
        return HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { idx in
                Circle()
                    .fill(idx < filled ? AppTheme.Accent.gold : AppTheme.Accent.gold.opacity(0.2))
                    .frame(width: 6, height: 6)
            }
        }
    }

    @MainActor
    private func loadStationTakenSwaps(
        blockedStation: BlockedStationKind,
        exercise: StationTakenExerciseSnapshot
    ) async {
        let dataClient = DataClientFactory.shared.client
        let painLogs: [DailyPainLog] = (try? await dataClient.fetchAll(recordType: "DailyPainLog")) ?? []

        guard currentExerciseMatches(exercise) else {
            resetStationTakenState()
            return
        }

        stationTakenSwaps = StationTakenSwapService.rankedSwaps(
            request: StationTakenSwapRequest(
                exerciseName: exercise.name,
                blockedStation: blockedStation,
                equipment: exercise.equipment,
                painLogs: painLogs
            )
        )
        showingStationTakenSwapSheet = true
    }

    private func selectSubstitution(_ sub: SubstitutionRanker.RankedSubstitution) {
        pendingStationTakenExercise = nil
        if viewModel.currentExerciseHasProgress {
            pendingSwap = sub
            showingSwapConfirm = true
        } else {
            viewModel.swapCurrentExercise(to: sub.exerciseName, reason: sub.reason)
        }
    }

    private func selectStationTakenSubstitution(_ sub: SubstitutionRanker.RankedSubstitution) {
        guard let exercise = stationTakenExercise,
              currentExerciseMatches(exercise) else {
            resetStationTakenState()
            return
        }

        showingStationTakenSwapSheet = false
        if viewModel.currentExerciseHasProgress {
            pendingStationTakenExercise = exercise
            pendingSwap = sub
            showingSwapConfirm = true
        } else {
            viewModel.swapCurrentExercise(to: sub.exerciseName, reason: sub.reason)
            resetStationTakenState()
        }
    }

    private func executeSwap(sub: SubstitutionRanker.RankedSubstitution, keepCompletedSets: Bool) {
        let wasStationTakenSwap = pendingStationTakenExercise != nil
        if let stationTakenExercise = pendingStationTakenExercise,
           !currentExerciseMatches(stationTakenExercise) {
            resetStationTakenState()
            pendingSwap = nil
            return
        }
        viewModel.swapCurrentExercise(to: sub.exerciseName, reason: sub.reason, keepCompletedSets: keepCompletedSets)
        if wasStationTakenSwap {
            resetStationTakenState()
        } else {
            pendingStationTakenExercise = nil
        }
        pendingSwap = nil
    }

    private func currentStationTakenExerciseSnapshot() -> StationTakenExerciseSnapshot? {
        guard let exercise = viewModel.currentExercise else { return nil }
        return StationTakenExerciseSnapshot(
            index: viewModel.currentExerciseIndex,
            id: exercise.id,
            name: exercise.name,
            equipment: viewModel.defaultEquipment
        )
    }

    private func currentExerciseMatches(_ exercise: StationTakenExerciseSnapshot) -> Bool {
        guard viewModel.currentExerciseIndex == exercise.index,
              let current = viewModel.currentExercise else {
            return false
        }
        return current.id == exercise.id && current.name == exercise.name
    }

    private func resetStationTakenState() {
        showingStationTakenSwapSheet = false
        selectedBlockedStation = nil
        stationTakenExercise = nil
        pendingStationTakenExercise = nil
        stationTakenSwaps = []
    }

    // MARK: - Completion View

    private var completionView: some View {
        ScrollView {
            VStack(spacing: AppTheme.Spacing.xl) {
                Spacer()
                    .frame(height: AppTheme.Spacing.xxl)

                // Trophy icon
                Image(systemName: "trophy.fill")
                    .accessibilityHidden(true)
                    .font(.system(.largeTitle))
                    .foregroundColor(AppTheme.Accent.gold)

                // Title
                Text("Workout Complete!")
                    .font(AppTheme.Typography.displayLarge)
                    .foregroundColor(AppTheme.Text.primary)

                // Elapsed time
                Text(elapsedTimeText)
                    .font(AppTheme.Typography.headlineMedium)
                    .foregroundColor(AppTheme.Text.secondary)

                // Sync status indicator (only non-synced states)
                completionSyncIndicator

                // Stats row
                HStack(spacing: AppTheme.Spacing.lg) {
                    statBox(value: "\(viewModel.completedSets)", label: "Sets")
                    statBox(value: "\(viewModel.workout.exercises.count)", label: "Exercises")
                    statBox(value: "\(viewModel.workout.duration)", label: "Minutes")
                }
                .padding(.horizontal, AppTheme.Spacing.lg)

                // Celebration events
                if !viewModel.celebrationEvents.isEmpty {
                    VStack(spacing: AppTheme.Spacing.md) {
                        ForEach(Array(viewModel.celebrationEvents.enumerated()), id: \.offset) { _, event in
                            celebrationCard(event)
                        }
                    }
                    .padding(.horizontal, AppTheme.Spacing.lg)
                }

                // Share actions
                Button {
                    showingWorkoutShare = true
                } label: {
                    Label("Share Workout", systemImage: "square.and.arrow.up")
                        .font(AppTheme.Typography.labelLarge)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ArtDecoButtonStyle(style: .accent))
                .padding(.horizontal, AppTheme.Spacing.lg)

                ShareLink(
                    item: ShareURL.caption(for: ShareContext(
                        surface: .challenge,
                        sourceID: viewModel.workout.id,
                        title: "I just finished \(viewModel.workout.name). Think you can match it?"
                    ))
                ) {
                    Label("Challenge a Friend", systemImage: "flag.fill")
                        .font(AppTheme.Typography.labelLarge)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ArtDecoButtonStyle(style: .secondary))
                .simultaneousGesture(
                    TapGesture().onEnded {
                        HapticFeedback.success()
                        Task {
                            await GrowthAnalyticsService().track(
                                GrowthEventName.challengeInviteShared,
                                source: "workout_completion",
                                properties: ["workoutID": viewModel.workout.id]
                            )
                        }
                    }
                )
                .padding(.horizontal, AppTheme.Spacing.lg)

                // Done button
                Button {
                    dismiss()
                } label: {
                    Text("Done")
                        .font(AppTheme.Typography.labelLarge)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ArtDecoButtonStyle(style: .primary))
                .padding(.horizontal, AppTheme.Spacing.lg)

                Spacer()
                    .frame(height: AppTheme.Spacing.xxl)
            }
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Completion Sync Indicator

    private var completionSyncStatus: SyncStatus {
        SyncStatusService.status(
            isGuest: authViewModel.isGuest,
            pendingMutationCount: syncDiagnostics.pendingCount,
            stuckMutationCount: syncDiagnostics.stuckCount
        )
    }

    @ViewBuilder
    private var completionSyncIndicator: some View {
        let status = completionSyncStatus
        // Only show when there's something actionable (hide happy-path synced)
        if status.kind == .synced {
            EmptyView()
        } else {
            HStack(spacing: AppTheme.Spacing.xs) {
                Image(systemName: status.systemImage)
                    .accessibilityHidden(true)
                    .font(AppTheme.Typography.labelMedium)
                    .foregroundColor(syncStatusColor(for: status.kind))

                Text(status.title)
                    .font(AppTheme.Typography.labelSmall)
                    .foregroundColor(AppTheme.Text.secondary)
            }
            .padding(.horizontal, AppTheme.Spacing.md)
            .padding(.vertical, AppTheme.Spacing.xs)
            .background(
                Capsule()
                    .fill(AppTheme.Background.navy.opacity(0.08))
            )
        }
    }

    private func syncStatusColor(for kind: SyncStatusKind) -> Color {
        switch kind {
        case .localOnly: return AppTheme.Accent.gold
        case .synced: return AppTheme.Recovery.green
        case .queued: return AppTheme.Accent.orange
        case .needsAttention: return AppTheme.Semantic.warning
        }
    }

    private func celebrationCard(_ event: CelebrationEvent) -> some View {
        ArtDecoCard {
            HStack(spacing: AppTheme.Spacing.md) {
                Image(systemName: "star.fill")
                    .accessibilityHidden(true)
                    .font(.title3)
                    .foregroundColor(AppTheme.Accent.gold)

                VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                    Text(celebrationTitle(event))
                        .font(AppTheme.Typography.headlineMedium)
                        .foregroundColor(AppTheme.Text.primary)

                    Text(celebrationSubtitle(event, unit: viewModel.weightUnit == .kg ? "kg" : "lb"))
                        .font(AppTheme.Typography.bodySmall)
                        .foregroundColor(AppTheme.Text.secondary)
                }

                Spacer()
            }
        }
    }
}
#endif

// MARK: - Safe Array Subscript

extension Array {
    fileprivate subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
private struct StationTakenExerciseSnapshot: Sendable, Equatable {
    let index: Int
    let id: String
    let name: String
    let equipment: EquipmentAccess
}
