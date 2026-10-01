import Combine
import Foundation
#if canImport(UIKit) && os(iOS)
import UIKit
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
@MainActor
public class ActiveWorkoutSessionViewModel: ObservableObject, Identifiable {
    // MARK: - Published State

    @Published public private(set) var workout: Workout

    public let id: String
    @Published public private(set) var currentExerciseIndex: Int = 0
    @Published public private(set) var currentSetIndex: Int = 0
    @Published public private(set) var restTimeRemaining: TimeInterval = 0
    @Published public private(set) var restTargetDuration: TimeInterval = 0
    @Published public private(set) var isResting: Bool = false
    @Published public private(set) var elapsedSeconds: TimeInterval = 0
    @Published public private(set) var isComplete: Bool = false
    @Published public private(set) var isFinishing: Bool = false
    @Published public var celebrationEvents: [CelebrationEvent] = []
    @Published public var activeCelebrationBanner: CelebrationEvent?
    @Published public var errorMessage: String?
    @Published public var pendingPRShare: PendingPRShare?
    @Published public private(set) var defaultEquipment: EquipmentAccess = .fullGym
    @Published public private(set) var weightUnit: WeightUnit = .lbs
    @Published public private(set) var barWeight: Double = 45
    @Published public private(set) var lastEquipmentConversionChanges: [EquipmentConversionChange] = []
    @Published public private(set) var startingWeightSuggestions: [StartingWeightSuggestion] = []
    @Published public var showStartingWeightCalibrationSheet: Bool = false
    @Published public private(set) var pendingWarmupBlock: WarmupBlock?
    @Published public private(set) var restGuidanceReason: String?
    @Published public private(set) var hasLoggedSetEffort: Bool = false
    @Published public private(set) var isCompletingSet: Bool = false
    @Published public private(set) var adaptationDecisionRecord: WorkoutAdaptationDecisionRecord?
    @Published public var autoregulationNotice: String?

    // MARK: - PR Share Prompt

    public struct PendingPRShare: Identifiable, Equatable {
        public let id: UUID = UUID()
        public let exerciseName: String
        public let weight: Double
        public let unit: String
        public let previousBest: Double?
    }

    // MARK: - Private Properties

    private let dataClient: DataClientProtocol
    private let healthClient: HealthClientProtocol
    private let startedAt: Date
    private var restTimerCancellable: AnyCancellable?
    private var elapsedTimerCancellable: AnyCancellable?
    private var restStartedAt: Date?
    private var lastHapticCountdownSecond: Int?
    private var restSourceExerciseName: String?
    private var restSourceSetIndex: Int?
    private var acceptedSubstitutions: [String] = []
    private var usedPainAwareSwap = false
    private var personalRecordExerciseNames: Set<String> = []
    private var hasEvaluatedStartingCalibration = false
    private var hasAppliedStartingCalibration = false
    private var isRestChimeEnabled = true
#if canImport(ActivityKit) && os(iOS)
    private var liveActivityManager: LiveWorkoutActivityManager?
#endif

    // MARK: - Computed Properties

    public var currentExercise: Exercise? {
        guard currentExerciseIndex < workout.exercises.count else { return nil }
        return workout.exercises[currentExerciseIndex]
    }

    public var currentSet: ExerciseSet? {
        guard let exercise = currentExercise,
              currentSetIndex < exercise.targetSets.count else { return nil }
        return exercise.targetSets[currentSetIndex]
    }

    public var totalSets: Int {
        workout.exercises.reduce(0) { $0 + $1.targetSets.count }
    }

    public var completedSets: Int {
        workout.exercises.reduce(0) { $0 + $1.targetSets.filter(\.isComplete).count }
    }

    public var hasNextSet: Bool {
        guard let exercise = currentExercise else { return false }
        return currentSetIndex + 1 < exercise.targetSets.count
    }

    public var hasNextExercise: Bool {
        currentExerciseIndex + 1 < workout.exercises.count
    }

    public var isLastSetOfWorkout: Bool {
        let incompleteCount = workout.exercises.flatMap(\.targetSets).filter { !$0.isComplete }.count
        return incompleteCount == 1 && (currentSet?.isComplete == false)
    }

    public var allSetsCompleted: Bool {
        workout.exercises.allSatisfy { $0.targetSets.allSatisfy(\.isComplete) }
    }

    public var lastCompletedWeight: Double? {
        for exercise in workout.exercises {
            for set in exercise.targetSets {
                if let w = set.completedWeight, w > 0 {
                    return w
                }
            }
        }
        return nil
    }

    public var canStartWarmup: Bool {
        pendingWarmupBlock != nil
            && currentExerciseIndex == 0
            && currentSetIndex == 0
            && completedSets == 0
            && !workout.exercises.contains { $0.category == .warmup }
    }

    // MARK: - Initialization

    public init(
        workout: Workout,
        adaptationDecisionRecord: WorkoutAdaptationDecisionRecord? = nil,
        dataClient: DataClientProtocol = DataClientFactory.shared.client,
        healthClient: HealthClientProtocol = HealthClientFactory.shared.client
    ) {
        self.workout = workout
        self.adaptationDecisionRecord = adaptationDecisionRecord
        self.id = workout.id
        self.dataClient = dataClient
        self.healthClient = healthClient
        self.startedAt = Date()
    }

    // MARK: - Session Lifecycle

    public func beginSession() {
#if canImport(ActivityKit) && os(iOS)
        liveActivityManager = LiveWorkoutActivityManager()
#endif
        NotificationCenter.default.addObserver(
            forName: .completeSetFromIntent,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let current = self.currentSet, !self.isCompletingSet else { return }
                await self.completeSet(
                    actualReps: current.reps,
                    completedWeight: current.prescribedWeight
                )
            }
        }

        NotificationCenter.default.addObserver(
            forName: .addRestFromIntent,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isResting else { return }
                self.addRest(seconds: 30)
            }
        }

        startElapsedTimer()
        updateLiveActivity()
        Task {
            await bootstrapSessionPreferences()
            await prepareWarmupIfNeeded()
        }
    }

    public func convertWorkout(to equipment: EquipmentAccess) async {
        let converted = EquipmentConversionService.convert(workout: workout, to: equipment)
        workout = converted.workout
        defaultEquipment = equipment
        lastEquipmentConversionChanges = converted.changes
        await saveProgress()
    }

    public func applyStartingWeightSuggestions() async {
        guard !hasAppliedStartingCalibration else {
            showStartingWeightCalibrationSheet = false
            return
        }
        guard !startingWeightSuggestions.isEmpty else {
            showStartingWeightCalibrationSheet = false
            return
        }

        var updated = workout
        for exerciseIndex in updated.exercises.indices {
            let exerciseName = updated.exercises[exerciseIndex].name
            guard let suggestion = startingWeightSuggestions.first(where: {
                $0.exerciseName.compare(exerciseName, options: [.caseInsensitive]) == .orderedSame
            }),
            let suggestedWeight = suggestion.suggestedWeight else { continue }

            for setIndex in updated.exercises[exerciseIndex].targetSets.indices {
                updated.exercises[exerciseIndex].targetSets[setIndex].prescribedWeight = suggestedWeight
            }
        }

        workout = updated
        hasAppliedStartingCalibration = true
        showStartingWeightCalibrationSheet = false
        await saveProgress()
    }

    public func skipStartingWeightCalibration() {
        showStartingWeightCalibrationSheet = false
        hasAppliedStartingCalibration = true
    }

    public func undoAdaptationChanges() async -> WorkoutUndoResult {
        guard let adaptationDecisionRecord else {
            return .blocked(reason: "There are no saved changes to undo for this workout.")
        }

        let result = WorkoutAdaptationDecisionService.undo(
            record: adaptationDecisionRecord,
            currentWorkout: workout
        )

        switch result {
        case .restored(let restored):
            workout = restored
            self.adaptationDecisionRecord = nil
            currentExerciseIndex = 0
            currentSetIndex = 0
            pendingWarmupBlock = nil
            await saveProgress()
        case .blocked:
            break
        }

        return result
    }

    public func applyWarmup() async {
        guard canStartWarmup, let pendingWarmupBlock else { return }

        var updated = workout
        updated.exercises.insert(contentsOf: pendingWarmupBlock.exercises, at: 0)
        workout = updated
        currentExerciseIndex = 0
        currentSetIndex = 0
        self.pendingWarmupBlock = nil
        await saveProgress()
    }

    public func completeSet(
        actualReps: Int,
        completedWeight: Double,
        setRPE: Int? = nil,
        sessionRPEForFinish: Int? = nil
    ) async {
        guard !isCompletingSet else { return }
        guard currentExerciseIndex < workout.exercises.count,
              currentSetIndex < workout.exercises[currentExerciseIndex].targetSets.count else { return }
        isCompletingSet = true
        defer { isCompletingSet = false }

        let completedSetIndex = currentSetIndex
        let completedExerciseIndex = currentExerciseIndex

        // 1. Mark set complete
        workout.exercises[currentExerciseIndex].targetSets[currentSetIndex].isComplete = true
        workout.exercises[currentExerciseIndex].targetSets[currentSetIndex].actualReps = actualReps
        workout.exercises[currentExerciseIndex].targetSets[currentSetIndex].completedWeight = completedWeight
        let completedExercise = workout.exercises[currentExerciseIndex]
        let completedSet = workout.exercises[currentExerciseIndex].targetSets[currentSetIndex]
        let clampedSetRPE = setRPE.map { min(10, max(1, $0)) }
        HapticFeedback.light()

        // 2. Check for PR using Epley formula
        let exerciseName = workout.exercises[currentExerciseIndex].name
        await checkAndRecordPR(exerciseName: exerciseName, reps: actualReps, weight: completedWeight)

        // 3. Save progress
        if let clampedSetRPE {
            await saveEffortLog(
                exerciseName: completedExercise.name,
                setID: completedSet.id,
                rpe: clampedSetRPE
            )
            hasLoggedSetEffort = true
        }

        if let rpe = setRPE, let ex = currentExercise, completedWeight > 0 {
            _ = ex
            let targetReps = currentSet?.reps ?? 5
            let adjustment = AutoregulationService.evaluate(
                completedReps: actualReps,
                targetReps: targetReps,
                completedWeight: completedWeight,
                rpe: rpe,
                unit: weightUnit
            )
            if let newWeight = adjustment.adjustedWeight, adjustment.action != .maintain {
                autoregulationNotice = adjustment.reason
                // Adjust remaining incomplete sets for this exercise
                let exIndex = currentExerciseIndex
                for setIndex in (currentSetIndex + 1)..<workout.exercises[exIndex].targetSets.count {
                    if !workout.exercises[exIndex].targetSets[setIndex].isComplete {
                        workout.exercises[exIndex].targetSets[setIndex].prescribedWeight = newWeight
                    }
                }
            } else {
                autoregulationNotice = nil
            }
        }
        await saveProgress()

        // 4. Check if workout is done
        if allSetsCompleted {
            await finishWorkout(sessionRPE: sessionRPEForFinish)
            return
        }

        // 5. Build rest guidance before advancing, so it reflects the set just completed
        let restGuidance = RestGuidanceService.guidance(
            context: RestGuidanceContext(
                exercise: completedExercise,
                completedSet: completedSet,
                lastRPE: clampedSetRPE
            )
        )

        let restDuration: TimeInterval
        let restReason: String?

        if let group = completedExercise.grouping, group.groupType != .straight {
            let groupIndices = workout.exercises.indices.filter {
                workout.exercises[$0].grouping?.groupID == group.groupID
            }
            let currentPos = groupIndices.firstIndex(of: completedExerciseIndex) ?? 0
            if currentPos + 1 < groupIndices.count {
                let nextExercise = workout.exercises[groupIndices[currentPos + 1]]
                restDuration = TimeInterval(group.transitionRestSeconds)
                restReason = "\(group.label) transition: next up \(nextExercise.name)"
            } else {
                restDuration = TimeInterval(group.groupRestSeconds)
                restReason = "\(group.label) round complete: rest before next round"
            }
        } else {
            restDuration = TimeInterval(restGuidance.seconds)
            restReason = restGuidance.reason
        }

        // 6. Advance to next set
        advanceToNextSet()

        // 7. Start rest timer if applicable
        if completedExercise.restMinutes > 0 || completedExercise.grouping != nil {
            startRestTimer(
                duration: restDuration,
                reason: restReason,
                sourceExerciseName: completedExercise.name,
                sourceSetIndex: completedSetIndex
            )
        }

        // 8. Update Live Activity
        updateLiveActivity()
    }

    public func skipRest() {
        stopRestTimer()
        updateLiveActivity()
    }

    /// Swaps the current exercise with an alternative.
    /// If `keepCompletedSets` is true and at least one set has been completed on the current exercise,
    /// the completed sets remain on the original exercise, and a new exercise is inserted
    /// immediately after it with the remaining incomplete sets.
    /// If `keepCompletedSets` is false (or no sets have been completed),
    /// the exercise is replaced in-place and sets are reset.
    public func swapCurrentExercise(
        to newName: String,
        reason: String? = nil,
        keepCompletedSets: Bool = false
    ) {
        guard currentExerciseIndex < workout.exercises.count else { return }
        var updated = workout
        let existing = updated.exercises[currentExerciseIndex]
        let oldName = existing.name

        let completedSets = existing.targetSets.filter(\.isComplete)
        let incompleteSets = existing.targetSets.filter { !$0.isComplete }

        if keepCompletedSets && !completedSets.isEmpty && !incompleteSets.isEmpty {
            var trimmedExisting = existing
            trimmedExisting.targetSets = completedSets
            updated.exercises[currentExerciseIndex] = trimmedExisting

            let remainingResetSets = incompleteSets.map { set in
                ExerciseSet(
                    id: UUID().uuidString,
                    reps: set.reps,
                    prescribedWeight: set.prescribedWeight,
                    type: set.type,
                    completedWeight: nil,
                    actualReps: nil,
                    isComplete: false
                )
            }
            let newExercise = Exercise(
                id: UUID().uuidString,
                name: newName,
                category: existing.category,
                bodyweight: existing.bodyweight,
                targetSets: remainingResetSets,
                notes: existing.notes,
                restMinutes: existing.restMinutes,
                grouping: existing.grouping
            )
            updated.exercises.insert(newExercise, at: currentExerciseIndex + 1)
            workout = updated
            currentExerciseIndex += 1
            currentSetIndex = 0
        } else {
            let resetSets = existing.targetSets.map { set in
                ExerciseSet(
                    id: UUID().uuidString,
                    reps: set.reps,
                    prescribedWeight: set.prescribedWeight,
                    type: set.type,
                    completedWeight: nil,
                    actualReps: nil,
                    isComplete: false
                )
            }
            let replacedExercise = Exercise(
                id: existing.id,
                name: newName,
                category: existing.category,
                bodyweight: existing.bodyweight,
                targetSets: resetSets,
                notes: existing.notes,
                restMinutes: existing.restMinutes,
                grouping: existing.grouping
            )
            updated.exercises[currentExerciseIndex] = replacedExercise
            workout = updated
            currentSetIndex = 0
        }

        acceptedSubstitutions.append("\(oldName) -> \(newName)")
        if Self.isPainAwareSwapReason(reason) {
            usedPainAwareSwap = true
        }
    }

    /// Adds exercises to the active workout session mid-workout.
    /// New exercises are appended to the workout or inserted after current.
    public func addExercises(
        _ names: [String],
        category customCategory: ExerciseCategory? = nil,
        setsCount: Int = 3,
        reps: Int? = nil,
        weight: Double? = nil,
        insertAfterCurrent: Bool = false
    ) {
        guard !names.isEmpty else { return }
        var updated = workout
        var insertIndex = currentExerciseIndex + 1

        for name in names {
            let catalogEntry = lookupExerciseCatalogEntry(name)
            let category: ExerciseCategory
            let isBodyweight: Bool
            let isIso = Self.isIsolationMovement(name)

            if let customCategory {
                category = customCategory
                isBodyweight = catalogEntry?.bodyweightOnly ?? false
            } else if isIso {
                category = .isolation
                isBodyweight = catalogEntry?.bodyweightOnly ?? false
            } else if let entry = catalogEntry {
                isBodyweight = entry.bodyweightOnly
                switch entry.categoryLabel {
                case "Squat", "Hip Hinge", "Press", "Pull", "Olympic Weightlifting":
                    category = .compound
                case "Core", "Carry":
                    category = .accessory
                default:
                    category = .isolation
                }
            } else {
                category = .compound
                isBodyweight = false
            }

            let targetReps = reps ?? (category == .compound ? 8 : 10)
            let prescribedWeight: Double
            if let weight {
                prescribedWeight = weight
            } else if isBodyweight {
                prescribedWeight = 0
            } else {
                let starter = StartingWeightCalibrationService.defaultStarterWeight(
                    for: .intermediate,
                    category: category
                )
                prescribedWeight = weightUnit == .kg ? (starter * 0.45359237).rounded() : starter
            }

            let sets = (0..<max(1, setsCount)).map { _ in
                ExerciseSet(
                    id: UUID().uuidString,
                    reps: targetReps,
                    prescribedWeight: prescribedWeight,
                    type: .fixed,
                    completedWeight: nil,
                    actualReps: nil,
                    isComplete: false
                )
            }

            let restMinutes: Double = category == .compound ? 2.0 : 1.5
            let newExercise = Exercise(
                id: UUID().uuidString,
                name: name,
                category: category,
                bodyweight: isBodyweight ? 1.0 : 0.0,
                targetSets: sets,
                notes: nil,
                restMinutes: restMinutes
            )

            if insertAfterCurrent && insertIndex <= updated.exercises.count {
                updated.exercises.insert(newExercise, at: insertIndex)
                insertIndex += 1
            } else {
                updated.exercises.append(newExercise)
            }
        }

        workout = updated
        if isComplete {
            isComplete = false
        }
        updateLiveActivity()
    }

    /// Adds a single exercise to the active workout session mid-workout.
    public func addExercise(
        name: String,
        category: ExerciseCategory? = nil,
        setsCount: Int = 3,
        reps: Int? = nil,
        weight: Double? = nil,
        insertAfterCurrent: Bool = false
    ) {
        addExercises(
            [name],
            category: category,
            setsCount: setsCount,
            reps: reps,
            weight: weight,
            insertAfterCurrent: insertAfterCurrent
        )
    }

    /// Reorders exercises in the workout during an active session.
    public func moveExercises(from source: IndexSet, to destination: Int) {
        guard !workout.exercises.isEmpty else { return }
        var updated = workout
        let currentID = currentExercise?.id

        updated.exercises.move(fromOffsets: source, toOffset: destination)
        workout = updated

        if let currentID,
           let newIndex = updated.exercises.firstIndex(where: { $0.id == currentID }) {
            currentExerciseIndex = newIndex
        } else {
            currentExerciseIndex = min(currentExerciseIndex, workout.exercises.count - 1)
        }

        if let exercise = currentExercise {
            currentSetIndex = min(currentSetIndex, max(0, exercise.targetSets.count - 1))
        }
        updateLiveActivity()
    }

    /// Focuses a specific exercise in the active workout session.
    public func selectExercise(at index: Int) {
        guard index >= 0 && index < workout.exercises.count else { return }
        currentExerciseIndex = index
        let exercise = workout.exercises[index]
        currentSetIndex = exercise.targetSets.firstIndex { !$0.isComplete } ?? 0
        updateLiveActivity()
    }

    private static func isIsolationMovement(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.contains("curl")
            || lower.contains("extension")
            || lower.contains("lateral raise")
            || lower.contains("raise")
            || lower.contains("fly")
            || lower.contains("flye")
            || lower.contains("pushdown")
            || lower.contains("calf")
            || lower.contains("calves")
            || lower.contains("shrug")
            || lower.contains("kickback")
    }

    public func stationTakenSwaps(
        blockedStation: BlockedStationKind,
        painLogs: [DailyPainLog]
    ) -> [SubstitutionRanker.RankedSubstitution] {
        guard let exercise = currentExercise else { return [] }
        return StationTakenSwapService.rankedSwaps(
            request: StationTakenSwapRequest(
                exerciseName: exercise.name,
                blockedStation: blockedStation,
                equipment: defaultEquipment,
                painLogs: painLogs
            )
        )
    }

    /// True when at least one set of the current exercise has been logged —
    /// UI uses this to prompt the user before swapping mid-exercise.
    public var currentExerciseHasProgress: Bool {
        guard let ex = currentExercise else { return false }
        return ex.targetSets.contains(where: \.isComplete)
    }

    public func finishWorkout(sessionRPE: Int? = nil) async {
        isFinishing = true

        for i in workout.exercises.indices {
            for j in workout.exercises[i].targetSets.indices {
                if !workout.exercises[i].targetSets[j].isComplete {
                    workout.exercises[i].targetSets[j].isComplete = true
                    if workout.exercises[i].targetSets[j].completedWeight == nil,
                       workout.exercises[i].targetSets[j].prescribedWeight > 0 {
                        workout.exercises[i].targetSets[j].completedWeight = workout.exercises[i].targetSets[j].prescribedWeight
                    }
                    if workout.exercises[i].targetSets[j].actualReps == nil {
                        workout.exercises[i].targetSets[j].actualReps = workout.exercises[i].targetSets[j].reps
                    }
                }
            }
        }

        workout.completedAt = Date()
        workout.duration = max(1, Int(elapsedSeconds / 60))

        if !hasLoggedSetEffort, let sessionRPE {
            await saveEffortLog(
                exerciseName: nil,
                setID: nil,
                rpe: sessionRPE
            )
        }

        // Save to CloudKit
        do {
            try await dataClient.save(workout, recordType: "Workout")
        } catch {
            errorMessage = "We couldn't save your workout. Check your connection and try again."
        }

        // Update challenge volume
        do {
            let challengeService = ChallengeService(dataClient: dataClient)
            let challengeCelebrations = try await challengeService.recordWorkoutVolume(workout)
            for celebration in challengeCelebrations {
                switch celebration {
                case .challengeTierCompleted:
                    HapticFeedback.medium()
                case .challengeCompleted:
                    HapticFeedback.success()
                default:
                    break
                }
            }
            celebrationEvents.append(contentsOf: challengeCelebrations)
        } catch {
            // Challenge update is non-critical
        }

        // Save celebration
        if !celebrationEvents.isEmpty {
            for event in celebrationEvents {
                let record = CelebrationEventRecord(
                    id: UUID().uuidString,
                    description: "\(celebrationTitle(event)) \(celebrationSubtitle(event))",
                    date: Date()
                )
                try? await dataClient.save(record, recordType: "CelebrationEventRecord")
            }
        }

        // Workout completion celebration
        let completionEvent = CelebrationEvent.workoutCompleted(durationSeconds: Int(elapsedSeconds))
        celebrationEvents.append(completionEvent)

        // Save to HealthKit
        do {
            let hasGrouping = workout.exercises.contains { $0.grouping != nil }
            let energyEstimate = WorkoutCalorieBurnEstimator.estimateCalories(
                durationSeconds: elapsedSeconds,
                completedSetsCount: completedSets,
                averageRPE: sessionRPE.map(Double.init),
                userWeightKg: nil,
                isSupersetOrCircuit: hasGrouping
            )
            try await healthClient.saveWorkout(
                startDate: startedAt,
                endDate: Date(),
                totalEnergyBurned: energyEstimate,
                exercises: workout.exercises
            )
        } catch {
            // HealthKit save is non-critical
        }

        await CoachMemoryService(dataClient: dataClient).recordWorkoutCompletion(
            WorkoutCompletionMemory(
                workoutID: workout.id,
                exerciseNames: workout.exercises.map(\.name),
                substitutionsAccepted: acceptedSubstitutions
            )
        )

        await GrowthAnalyticsService(dataClient: dataClient).track(
            GrowthEventName.firstWorkoutCompleted,
            source: "active_workout",
            properties: ["workoutID": workout.id]
        )

        await requestReviewIfEligible()

        // End Live Activity
        let finalSnapshot = buildSnapshot(status: .completed)
        SharedSnapshotStore.writeActiveWorkoutState(nil)
#if canImport(ActivityKit) && os(iOS)
        liveActivityManager?.end(finalSnapshot: finalSnapshot)
#endif

        stopRestTimer()
        elapsedTimerCancellable?.cancel()
        isComplete = true
        isFinishing = false
    }

    public func abandonWorkout() async {
        // Save whatever was completed
        workout.duration = max(1, Int(elapsedSeconds / 60))
        try? await dataClient.save(workout, recordType: "Workout")

        let finalSnapshot = buildSnapshot(status: .completed)
        SharedSnapshotStore.writeActiveWorkoutState(nil)
#if canImport(ActivityKit) && os(iOS)
        liveActivityManager?.end(finalSnapshot: finalSnapshot)
#endif

        stopRestTimer()
        elapsedTimerCancellable?.cancel()
    }

    private func bootstrapSessionPreferences() async {
        guard !hasEvaluatedStartingCalibration else { return }
        hasEvaluatedStartingCalibration = true

        let settings = await loadUserSettings()
        defaultEquipment = settings.defaultEquipment
        weightUnit = settings.weightUnit
        barWeight = settings.barWeight
        await evaluateStartingWeightCalibration(using: settings)
    }

    private func evaluateStartingWeightCalibration(using settings: WorkoutCalibrationSettings) async {
        let loadedExercises = workout.exercises.filter { exercise in
            exercise.bodyweight == 0 && isWeightliftingExercise(exercise.name)
        }
        guard !loadedExercises.isEmpty else { return }

        let maxRecords: [OneRepMaxRecord] = (try? await dataClient.fetchAll(recordType: "OneRepMaxRecord")) ?? []
        let recentThreshold = Calendar.current.date(byAdding: .day, value: -120, to: Date()) ?? Date.distantPast
        let hasRecentMaxForWorkout = maxRecords.contains { record in
            loadedExercises.contains {
                $0.name.compare(record.exerciseName, options: [.caseInsensitive]) == .orderedSame
            } && record.date >= recentThreshold
        }
        guard !hasRecentMaxForWorkout else { return }

        let suggestions = StartingWeightCalibrationService.suggestions(
            for: workout,
            maxRecords: maxRecords,
            experienceLevel: settings.experienceLevel,
            unit: settings.weightUnit
        )
        let weightedSuggestions = suggestions.filter { $0.suggestedWeight != nil }
        guard !weightedSuggestions.isEmpty else { return }

        startingWeightSuggestions = weightedSuggestions
        showStartingWeightCalibrationSheet = true
    }

    private func prepareWarmupIfNeeded() async {
        guard completedSets == 0,
              currentExerciseIndex == 0,
              !workout.exercises.contains(where: { $0.category == .warmup }) else {
            pendingWarmupBlock = nil
            return
        }

        let painLogs = await loadPainLogsForWarmup()
        guard completedSets == 0,
              currentExerciseIndex == 0,
              !workout.exercises.contains(where: { $0.category == .warmup }) else {
            pendingWarmupBlock = nil
            return
        }

        pendingWarmupBlock = WarmupBuilder.build(
            request: WarmupRequest(
                workout: workout,
                cyclePhase: nil,
                painLogs: painLogs,
                maxMinutes: 6
            )
        )
    }

    private func loadPainLogsForWarmup() async -> [DailyPainLog] {
        (try? await dataClient.fetchAll(recordType: "DailyPainLog")) ?? []
    }

    private func loadUserSettings() async -> WorkoutCalibrationSettings {
        let records: [UserSettingsRecord] = (try? await dataClient.fetchAll(recordType: "UserSettings")) ?? []
        guard let settings = records.last else {
            return WorkoutCalibrationSettings(
                experienceLevel: .beginner,
                weightUnit: .lbs,
                defaultEquipment: .fullGym,
                barWeight: 45
            )
        }

        self.isRestChimeEnabled = settings.isRestChime

        return WorkoutCalibrationSettings(
            experienceLevel: ExperienceLevel(rawValue: settings.experienceLevel) ?? .beginner,
            weightUnit: WeightUnit(rawValue: settings.weightUnit) ?? .lbs,
            defaultEquipment: settings.defaultEquipment,
            barWeight: settings.resolvedBarWeight
        )
    }

    // MARK: - Private: Timers

    private func startElapsedTimer() {
        elapsedTimerCancellable = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                self.elapsedSeconds = Date().timeIntervalSince(self.startedAt)
                if !self.isResting {
                    self.updateLiveActivity()
                }
            }
    }

    // MARK: - Local Notification for Rest

    private let restNotificationIdentifier = "com.sundeefundee.activeRestTimer"

    private func scheduleRestNotification(duration: TimeInterval, nextExerciseName: String?) {
        #if canImport(UserNotifications) && os(iOS)
        let content = UNMutableNotificationContent()
        content.title = "Rest Complete"
        if let nextExerciseName {
            content.body = "Time for next set: \(nextExerciseName)"
        } else {
            content.body = "Time for your next set."
        }
        content.sound = .default
        content.interruptionLevel = .timeSensitive

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, duration), repeats: false)
        let request = UNNotificationRequest(
            identifier: restNotificationIdentifier,
            content: content,
            trigger: trigger
        )
        UNUserNotificationCenter.current().add(request)
        #endif
    }

    private func cancelRestNotification() {
        #if canImport(UserNotifications) && os(iOS)
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [restNotificationIdentifier]
        )
        #endif
    }

    private func startRestTimer(
        duration: TimeInterval,
        reason: String?,
        sourceExerciseName: String,
        sourceSetIndex: Int
    ) {
        restTimeRemaining = duration
        restTargetDuration = duration
        restGuidanceReason = reason
        restSourceExerciseName = sourceExerciseName
        restSourceSetIndex = sourceSetIndex
        restStartedAt = Date()
        isResting = true

        scheduleRestNotification(
            duration: duration,
            nextExerciseName: currentExercise?.name
        )

        restTimerCancellable = Timer.publish(every: 0.25, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self, let startedAt = self.restStartedAt else { return }
                let elapsed = Date().timeIntervalSince(startedAt)
                let remaining = self.restTargetDuration - elapsed

                if remaining <= 0 {
                    self.cancelRestNotification()
                    self.restTimeRemaining = 0
                    self.isResting = false
                    self.restGuidanceReason = nil
                    self.restSourceExerciseName = nil
                    self.restSourceSetIndex = nil
                    self.lastHapticCountdownSecond = nil
                    self.restTimerCancellable?.cancel()
                    self.restTimerCancellable = nil
                    self.restStartedAt = nil
                    if self.isRestChimeEnabled {
                        AudioRestChimeService.shared.playRestCompleteChime()
                    }
                    HapticFeedback.success()
                } else {
                    self.restTimeRemaining = remaining
                    let sec = Int(ceil(remaining))
                    if sec <= 3 && sec >= 1 && self.lastHapticCountdownSecond != sec {
                        self.lastHapticCountdownSecond = sec
                        HapticFeedback.light()
                    }
                }
                self.updateLiveActivity()
            }
    }

    public func addRest(seconds: TimeInterval = 30) {
        guard isResting, let startedAt = restStartedAt else { return }
        restTargetDuration += seconds
        let elapsed = Date().timeIntervalSince(startedAt)
        let remaining = max(0, restTargetDuration - elapsed)
        restTimeRemaining = remaining
        scheduleRestNotification(
            duration: remaining,
            nextExerciseName: currentExercise?.name
        )
        updateLiveActivity()
    }

    private func stopRestTimer() {
        cancelRestNotification()
        restTimerCancellable?.cancel()
        restTimerCancellable = nil
        restTimeRemaining = 0
        isResting = false
        restGuidanceReason = nil
        restSourceExerciseName = nil
        restSourceSetIndex = nil
        restStartedAt = nil
    }

    // MARK: - Private: Navigation

    private func advanceToNextSet() {
        guard let exercise = currentExercise else { return }

        if let group = exercise.grouping, group.groupType != .straight {
            advanceGroupedSet(currentGroup: group)
        } else {
            if currentSetIndex + 1 < exercise.targetSets.count {
                currentSetIndex += 1
            } else if currentExerciseIndex + 1 < workout.exercises.count {
                currentExerciseIndex += 1
                currentSetIndex = 0
            }
        }
    }

    private func advanceGroupedSet(currentGroup: ExerciseGrouping) {
        let groupIndices = workout.exercises.indices.filter {
            workout.exercises[$0].grouping?.groupID == currentGroup.groupID
        }
        guard !groupIndices.isEmpty else { return }

        let currentPos = groupIndices.firstIndex(of: currentExerciseIndex) ?? 0

        if currentPos + 1 < groupIndices.count {
            // Move to next exercise in the same round (e.g. A1 -> A2)
            currentExerciseIndex = groupIndices[currentPos + 1]
        } else {
            // Completed this round across all exercises in the group
            let firstIndex = groupIndices[0]
            if currentSetIndex + 1 < workout.exercises[firstIndex].targetSets.count {
                // Loop back to the first exercise for the next set (e.g. A2 Set 0 -> A1 Set 1)
                currentExerciseIndex = firstIndex
                currentSetIndex += 1
            } else {
                // All rounds of this group complete; advance to next exercise after this group
                let maxGroupIndex = groupIndices.max() ?? currentExerciseIndex
                if maxGroupIndex + 1 < workout.exercises.count {
                    currentExerciseIndex = maxGroupIndex + 1
                    currentSetIndex = 0
                }
            }
        }
    }

    // MARK: - Private: Epley PR Check

    private func checkAndRecordPR(exerciseName: String, reps: Int, weight: Double) async {
        guard let estimated = estimatedOneRepMax(weight: weight, reps: reps) else { return }
        guard !personalRecordExerciseNames.contains(exerciseName) else { return }

        do {
            let records: [OneRepMaxRecord] = try await dataClient.fetchAll(
                recordType: "OneRepMaxRecord"
            )
            let currentMax = records
                .filter { $0.exerciseName == exerciseName }
                .max { $0.weight < $1.weight }

            let currentMaxInCurrentUnit: Double?
            if let maxRecord = currentMax {
                if maxRecord.unit == weightUnit {
                    currentMaxInCurrentUnit = maxRecord.weight
                } else if maxRecord.unit == .lbs && weightUnit == .kg {
                    currentMaxInCurrentUnit = maxRecord.weight / 2.20462
                } else {
                    currentMaxInCurrentUnit = maxRecord.weight * 2.20462
                }
            } else {
                currentMaxInCurrentUnit = nil
            }

            if estimated > (currentMaxInCurrentUnit ?? 0) {
                let newRecord = OneRepMaxRecord(
                    id: UUID().uuidString,
                    exerciseName: exerciseName,
                    weight: estimated,
                    unit: weightUnit,
                    date: Date()
                )
                try await dataClient.save(newRecord, recordType: "OneRepMaxRecord")
                let prEvent = CelebrationEvent.newPersonalRecord(exerciseName: exerciseName, weightKg: weightUnit == .kg ? estimated : estimated / 2.20462)
                celebrationEvents.append(prEvent)
                activeCelebrationBanner = prEvent
                if currentMax != nil, MinimalSurfacePolicy.shouldPromptShare(for: .personalRecord) {
                    pendingPRShare = PendingPRShare(
                        exerciseName: exerciseName,
                        weight: estimated,
                        unit: weightUnit == .kg ? "kg" : "lb",
                        previousBest: currentMax?.weight
                    )
                }
                personalRecordExerciseNames.insert(exerciseName)
                HapticFeedback.success()
            }
        } catch {
            errorMessage = "We couldn't update your personal record history. Your set is still saved."
        }
    }

    // MARK: - Private: Persistence

    private func saveProgress() async {
        do {
            try await dataClient.save(workout, recordType: "Workout")
        } catch {
            errorMessage = "We couldn't save workout progress right now. Keep going and try again in a moment."
        }
    }

    private func saveEffortLog(
        exerciseName: String?,
        setID: String?,
        rpe: Int
    ) async {
        let log = WorkoutEffortLog(
            workoutID: workout.id,
            exerciseName: exerciseName,
            setID: setID,
            rpe: rpe
        )

        do {
            try await dataClient.save(log, recordType: "WorkoutEffortLog")
        } catch {
            errorMessage = "Effort couldn't sync right now. Workout saved normally."
        }
    }

    private func requestReviewIfEligible() async {
        let completedWorkoutCount = await loadCompletedWorkoutCount()
        var triggers: [(ReviewPromptTrigger, String)] = [
            (.thirdWorkoutCompleted, "third-workout")
        ]

        if isCoachPlanWorkout {
            triggers.append((.firstCoachPlanCompleted, "coach-plan:\(workout.id)"))
        }

        if workout.kind == .activeRecovery {
            triggers.append((.activeRecoveryCompleted, "active-recovery:\(workout.id)"))
        }

        if isReturnToTrainingWorkout {
            triggers.append((.returnToTrainingCompleted, "return-to-training:\(workout.id)"))
        }

        if usedPainAwareSwap {
            triggers.append((.painAwareSwapWorkoutCompleted, "pain-aware-swap:\(workout.id)"))
        }

        for exerciseName in personalRecordExerciseNames.sorted() {
            triggers.append((.personalRecordLogged, "pr:\(exerciseName.lowercased())"))
        }

        for trigger in triggers {
            let didRequest = ReviewPromptCoordinator.recordSuccessfulAction(
                trigger: trigger.0,
                triggerID: trigger.1,
                completedWorkoutCount: completedWorkoutCount
            )
            if didRequest { break }
        }
    }

    private func loadCompletedWorkoutCount() async -> Int {
        do {
            let workouts: [Workout] = try await dataClient.fetchAll(recordType: "Workout")
            return workouts.filter(\.isComplete).count
        } catch {
            return workout.isComplete ? 1 : 0
        }
    }

    private var isCoachPlanWorkout: Bool {
        workout.name.localizedCaseInsensitiveContains("Coach Plan") ||
            (workout.notes?.localizedCaseInsensitiveContains("Coach Plan") ?? false)
    }

    private var isReturnToTrainingWorkout: Bool {
        workout.name.localizedCaseInsensitiveContains("Return to Training") ||
            (workout.notes?.localizedCaseInsensitiveContains("Return to Training") ?? false)
    }

    private static func isPainAwareSwapReason(_ reason: String?) -> Bool {
        guard let reason = reason?.lowercased() else { return false }
        return reason.contains("pain") ||
            reason.contains("tightness") ||
            reason.contains("sore") ||
            reason.contains("injury")
    }

    // MARK: - Private: Live Activity

    private func updateLiveActivity() {
        let status: ActiveWorkoutStatus = isResting ? .resting : .active
        let snapshot = buildSnapshot(status: status)
        SharedSnapshotStore.writeActiveWorkoutState(snapshot)
#if canImport(ActivityKit) && os(iOS)
        liveActivityManager?.update(snapshot)
#endif
    }

    func activitySnapshotForTesting() -> ActiveWorkoutState {
        buildSnapshot(status: isResting ? .resting : .active)
    }

    private func buildSnapshot(status: ActiveWorkoutStatus) -> ActiveWorkoutState {
        let totalSetsCount = totalSets
        let completedSetsCount = completedSets
        let totalExercisesCount = workout.exercises.count
        let completedExercisesCount = workout.exercises.filter { $0.targetSets.allSatisfy(\.isComplete) }.count

        let progress = ActiveWorkoutProgress(
            completedSets: completedSetsCount,
            totalSets: totalSetsCount,
            remainingSets: totalSetsCount - completedSetsCount,
            completedExercises: completedExercisesCount,
            totalExercises: totalExercisesCount
        )

        let currentStep: ActiveWorkoutState.Current? = currentExercise.map { exercise in
            let completedInExercise = exercise.targetSets.filter(\.isComplete).count
            let set = currentSet
            return ActiveWorkoutState.Current(
                exerciseName: exercise.name,
                exerciseIndex: currentExerciseIndex,
                setIndex: currentSetIndex,
                completedExerciseSets: completedInExercise,
                totalExerciseSets: exercise.targetSets.count,
                prescribedRepsText: set.map { "\($0.reps)" } ?? "",
                prescribedWeight: set?.prescribedWeight ?? 0,
                actualReps: set?.actualReps,
                completedWeight: set?.completedWeight,
                restSecondsAfterSet: exercise.restMinutes * 60
            )
        }

        // Build nextUp
        let nextUp: ActiveWorkoutState.NextUp?
        if isResting, let exercise = currentExercise, let set = currentSet {
            nextUp = ActiveWorkoutState.NextUp(
                exerciseName: exercise.name,
                exerciseIndex: currentExerciseIndex,
                setIndex: currentSetIndex,
                prescribedRepsText: "\(set.reps)",
                prescribedWeight: set.prescribedWeight
            )
        } else if hasNextSet {
            let exercise = workout.exercises[currentExerciseIndex]
            let nextSet = exercise.targetSets[currentSetIndex + 1]
            nextUp = ActiveWorkoutState.NextUp(
                exerciseName: exercise.name,
                exerciseIndex: currentExerciseIndex,
                setIndex: currentSetIndex + 1,
                prescribedRepsText: "\(nextSet.reps)",
                prescribedWeight: nextSet.prescribedWeight
            )
        } else if hasNextExercise {
            let nextExercise = workout.exercises[currentExerciseIndex + 1]
            let nextSet = nextExercise.targetSets[0]
            nextUp = ActiveWorkoutState.NextUp(
                exerciseName: nextExercise.name,
                exerciseIndex: currentExerciseIndex + 1,
                setIndex: 0,
                prescribedRepsText: "\(nextSet.reps)",
                prescribedWeight: nextSet.prescribedWeight
            )
        } else {
            nextUp = nil
        }

        // Build rest
        let rest: ActiveWorkoutState.Rest?
        if isResting,
           let restStart = restStartedAt,
           let restSourceExerciseName,
           let restSourceSetIndex {
            rest = ActiveWorkoutState.Rest(
                sourceExerciseName: restSourceExerciseName,
                sourceSetIndex: restSourceSetIndex,
                targetDurationSeconds: restTargetDuration,
                startedAt: restStart
            )
        } else {
            rest = nil
        }

        return ActiveWorkoutState(
            workoutID: workout.id,
            workoutName: workout.name,
            status: status,
            lastUpdatedAt: Date(),
            elapsedSeconds: elapsedSeconds,
            progress: progress,
            current: currentStep,
            nextUp: nextUp,
            rest: rest
        )
    }
}

private struct WorkoutCalibrationSettings {
    let experienceLevel: ExperienceLevel
    let weightUnit: WeightUnit
    let defaultEquipment: EquipmentAccess
    let barWeight: Double
}
