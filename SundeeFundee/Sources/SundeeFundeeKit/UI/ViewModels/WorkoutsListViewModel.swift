import SwiftUI

// MARK: - WorkoutsListViewModel

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
@MainActor
class WorkoutsListViewModel: ObservableObject {
    @Published var isLoading: Bool = false
    @Published var workouts: [WorkoutListItem] = []
    @Published var resumeCandidate: WorkoutListItem?
    @Published var showingNewWorkout: Bool = false
    @Published var errorMessage: String?
    @Published var selectedFilter: WorkoutHistoryFilter = .all
    @Published var searchText: String = ""

    var filteredWorkouts: [WorkoutListItem] {
        workouts.filter { item in
            let matchesFilter: Bool
            switch selectedFilter {
            case .all:
                matchesFilter = true
            case .strength:
                matchesFilter = item.source.isWorkout && (item.kind == .standard || item.kind == nil)
            case .activeRecovery:
                matchesFilter = item.source.isWorkout && item.kind == .activeRecovery
            case .benchmarks:
                matchesFilter = item.source.isBenchmark
            }

            guard matchesFilter else { return false }

            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return true }

            if item.name.localizedCaseInsensitiveContains(query) {
                return true
            }
            return item.exercises.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private let dataClient: DataClientProtocol
    private let healthClient: HealthClientProtocol
    private let sourceSession: DataClientFactory.Session?

    init(
        dataClient: DataClientProtocol? = nil,
        healthClient: HealthClientProtocol = HealthClientFactory.shared.client
    ) {
        let session = dataClient == nil ? DataClientFactory.shared.session : nil
        sourceSession = session
        guard let client = dataClient ?? session?.client else { preconditionFailure("Missing data client") }
        self.dataClient = client
        self.healthClient = healthClient
    }

    func loadWorkouts() async {
        isLoading = true

        do {
            async let workoutsTask: [Workout] = dataClient.fetchAll(
                recordType: "Workout",
                sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)]
            )
            async let benchmarkResultsTask: [BenchmarkResult] = dataClient.fetchAll(
                recordType: "BenchmarkResult",
                sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)]
            )

            let (workoutRecords, benchmarkResults) = try await (workoutsTask, benchmarkResultsTask)

            let staleThreshold = Date().addingTimeInterval(-24 * 60 * 60)
            let workoutItems = workoutRecords.map { workout in
                WorkoutListItem(
                    id: workout.id,
                    name: workout.name,
                    date: workout.date,
                    duration: workout.duration > 0 ? workout.duration : nil,
                    exercises: workout.exercises.map(\.name),
                    isComplete: workout.isComplete,
                    source: .workout(workoutId: workout.id),
                    isRedoable: workout.isComplete,
                    kind: workout.kind
                )
            }

            let benchmarkItems = benchmarkResults.map { result in
                let benchmark = BenchmarkCatalog.benchmark(id: result.benchmarkId)

                let scoreText: String
                if let benchmark {
                    scoreText = BenchmarkScoreFormatter.string(for: result.score, scoringType: benchmark.scoringType)
                } else {
                    scoreText = "\(Int(result.score))"
                }

                let duration: Int?
                if let benchmark, benchmark.scoringType == .time, result.score.isFinite, result.score >= 0 {
                    duration = Int((result.score / 60.0).rounded(.up))
                } else {
                    duration = nil
                }

                return WorkoutListItem(
                    id: "benchmark-\(result.id)",
                    name: "\(result.benchmarkName) Benchmark",
                    date: result.date,
                    duration: duration,
                    exercises: [],
                    isComplete: true,
                    source: .benchmark(resultId: result.id, benchmarkId: result.benchmarkId, scoreText: scoreText),
                    isRedoable: false,
                    kind: nil
                )
            }

            workouts = (workoutItems + benchmarkItems)
                .sorted { $0.date > $1.date }

            resumeCandidate = workoutItems.first { !$0.isComplete && $0.date >= staleThreshold }

            // Auto-complete stale workouts in background (non-blocking)
            let staleWorkouts = workoutRecords.filter { $0.completedAt == nil && $0.date < staleThreshold }
            if !staleWorkouts.isEmpty {
                let client = dataClient
                Task.detached {
                    for var workout in staleWorkouts {
                        workout.completedAt = workout.date
                        try? await client.save(workout, recordType: "Workout")
                    }
                }
            }
        } catch {
            errorMessage = "We couldn't load your workout history. Pull to refresh or try again in a moment."
        }

        isLoading = false
    }

    func deleteWorkout(id: String) async {
        do {
            try await dataClient.delete(recordType: "Workout", id: id)
            workouts.removeAll { $0.id == id }
        } catch {
            errorMessage = "We couldn't delete that workout. Check your connection and try again."
        }
    }

    func redoWorkout(id: String) async -> ActiveWorkoutSessionViewModel? {
        do {
            let allWorkouts: [Workout] = try await dataClient.fetchAll(recordType: "Workout")
            guard let original = allWorkouts.first(where: { $0.id == id }) else {
                errorMessage = "Workout not found"
                return nil
            }

            // Create a fresh copy with reset sets
            let newWorkout = Workout(
                date: Date(),
                name: original.name,
                exercises: original.exercises.map { exercise in
                    Exercise(
                        id: UUID().uuidString,
                        name: exercise.name,
                        category: exercise.category,
                        bodyweight: exercise.bodyweight,
                        targetSets: exercise.targetSets.map { set in
                            ExerciseSet(
                                reps: set.reps,
                                prescribedWeight: set.completedWeight ?? set.prescribedWeight,
                                prescribedPercentage: set.prescribedPercentage,
                                type: set.type
                            )
                        },
                        notes: exercise.notes,
                        restMinutes: exercise.restMinutes,
                        grouping: exercise.grouping
                    )
                },
                notes: original.notes,
                kind: original.kind,
                weightUnit: original.weightUnit
            )

            try await dataClient.save(newWorkout, recordType: "Workout")
            return ActiveWorkoutSessionViewModel(
                workout: newWorkout,
                dataClient: dataClient,
                healthClient: healthClient,
                session: sourceSession
            )
        } catch {
            errorMessage = "We couldn't restart that workout. Open it again and try once more."
            return nil
        }
    }
}
