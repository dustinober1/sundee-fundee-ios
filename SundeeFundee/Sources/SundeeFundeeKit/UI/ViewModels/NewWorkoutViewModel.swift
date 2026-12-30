import SwiftUI

// MARK: - NewWorkoutViewModel

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
@MainActor
class NewWorkoutViewModel: ObservableObject {
    @Published var weightUnit: WeightUnit = .lbs {
        didSet {
            guard oldValue != weightUnit else { return }
            for index in exercises.indices {
                exercises[index].weight = WeightQuantity(value: exercises[index].weight, unit: oldValue).value(in: weightUnit)
            }
        }
    }
    @Published var workoutName: String = ""
    @Published var exercises: [ExerciseConfig] = []
    @Published var notes: String = ""
    @Published var showingExercisePicker: Bool = false

    private let dataClient: DataClientProtocol

    init(dataClient: DataClientProtocol = DataClientFactory.shared.client) {
        self.dataClient = dataClient
    }

    var canCreate: Bool {
        !workoutName.trimmingCharacters(in: .whitespaces).isEmpty && !exercises.isEmpty
    }

    func addExercises(_ names: [String]) {
        for name in names {
            guard !exercises.contains(where: { $0.name == name }) else { continue }
            exercises.append(ExerciseConfig(
                id: UUID().uuidString,
                name: name,
                sets: 3,
                reps: 8,
                weight: 0
            ))
        }
    }

    func removeExercise(at index: Int) {
        guard index < exercises.count else { return }
        exercises.remove(at: index)
    }

    func adjustSets(at index: Int, delta: Int) {
        guard index < exercises.count else { return }
        exercises[index].sets = max(1, exercises[index].sets + delta)
    }

    func adjustReps(at index: Int, delta: Int) {
        guard index < exercises.count else { return }
        exercises[index].reps = max(1, exercises[index].reps + delta)
    }

    func setWeight(at index: Int, value: Double) {
        guard index < exercises.count else { return }
        exercises[index].weight = max(0, value)
    }

    func setGroupTag(at index: Int, tag: String?) {
        guard index < exercises.count else { return }
        exercises[index].groupTag = tag
    }

    func pairWithNext(at index: Int) {
        guard index < exercises.count else { return }
        let availableTags = ["A", "B", "C", "D", "E"]
        let usedTags = Set(exercises.compactMap(\.groupTag))
        let nextTag = availableTags.first { !usedTags.contains($0) } ?? "A"

        exercises[index].groupTag = nextTag
        if index + 1 < exercises.count {
            exercises[index + 1].groupTag = nextTag
        }
    }

    func groupDisplayLabel(for index: Int) -> String? {
        guard index < exercises.count, let tag = exercises[index].groupTag else { return nil }
        let groupIndices = exercises.enumerated().filter { $0.element.groupTag == tag }.map(\.offset)
        guard let positionInGroup = groupIndices.firstIndex(of: index) else { return nil }

        let ordinal = positionInGroup + 1
        if groupIndices.count >= 3 {
            return "Circuit \(tag)\(ordinal)"
        } else if groupIndices.count == 2 {
            return "Superset \(tag)\(ordinal)"
        } else {
            return "Group \(tag) (needs 2+)"
        }
    }

    func createWorkout() async -> Workout? {
        var groupCounts: [String: Int] = [:]
        for config in exercises {
            if let tag = config.groupTag {
                groupCounts[tag, default: 0] += 1
            }
        }

        var groupIndices: [String: Int] = [:]

        let workout = Workout(
            date: Date(),
            name: workoutName.trimmingCharacters(in: .whitespaces),
            exercises: exercises.map { config in
                let grouping: ExerciseGrouping?
                if let tag = config.groupTag, let count = groupCounts[tag], count >= 2 {
                    let currentIdx = (groupIndices[tag] ?? 0) + 1
                    groupIndices[tag] = currentIdx
                    let groupType: ExerciseGrouping.GroupType = count >= 3 ? .circuit : .superset
                    grouping = ExerciseGrouping(
                        groupID: "group-\(tag.lowercased())",
                        groupType: groupType,
                        label: "\(tag)\(currentIdx)",
                        transitionRestSeconds: 30,
                        groupRestSeconds: 90
                    )
                } else {
                    grouping = nil
                }

                return Exercise(
                    id: UUID().uuidString,
                    name: config.name,
                    category: isWeightliftingExercise(config.name) ? .compound : .accessory,
                    bodyweight: config.weight == 0 ? 1.0 : 0.0,
                    targetSets: (0..<config.sets).map { _ in
                        ExerciseSet(
                            reps: config.reps,
                            prescribedWeight: config.weight,
                            type: .fixed
                        )
                    },
                    restMinutes: config.weight > 0 ? assignRestMinutes(bodyweight: false, reps: "\(config.reps)") : 1.0,
                    grouping: grouping
                )
            },
            notes: notes.isEmpty ? nil : notes,
            weightUnit: weightUnit
        )

        do {
            try await dataClient.save(workout, recordType: "Workout")
        } catch {
            // Error is non-critical; proceed to active session anyway
        }
        return workout
    }
}
