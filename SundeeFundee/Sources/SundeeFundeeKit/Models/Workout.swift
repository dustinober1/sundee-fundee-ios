import Foundation

public enum WorkoutKind: String, Codable, Sendable, Equatable {
    case standard
    case activeRecovery
}

public struct WorkoutCompletionEvent: Sendable, Equatable {
    public let workoutID: String
    public let kind: WorkoutKind
    public let operationDate: Date

    public init(workoutID: String, kind: WorkoutKind, operationDate: Date) {
        self.workoutID = workoutID
        self.kind = kind
        self.operationDate = operationDate
    }

    public init(workout: Workout, operationDate: Date) {
        self.init(workoutID: workout.id, kind: workout.kind, operationDate: operationDate)
    }

    public var presenceStatus: DailyPresenceStatus {
        kind == .activeRecovery ? .resting : .trained
    }

    public var presenceEvidence: DailyPresenceActionEvidence {
        kind == .activeRecovery ? .recovered : .trained
    }

    public static func from(notification: Notification) -> Self? {
        notification.object as? Self
    }
}

public struct Workout: Equatable, Codable, Identifiable, Sendable {
    public let id: String
    public var date: Date
    public var name: String
    public var exercises: [Exercise]
    public var notes: String?
    public var duration: Int  // minutes
    public var completedAt: Date?
    public var kind: WorkoutKind
    /// Unit of every external load in this record. Missing legacy units stay
    /// unknown until the user explicitly confirms their original unit.
    public var weightUnit: WeightUnit?

    public init(
        id: String = UUID().uuidString,
        date: Date,
        name: String,
        exercises: [Exercise],
        notes: String? = nil,
        duration: Int = 0,
        completedAt: Date? = nil,
        kind: WorkoutKind = .standard,
        weightUnit: WeightUnit? = .lbs
    ) {
        self.id = id
        self.date = date
        self.name = name
        self.exercises = exercises
        self.notes = notes
        self.duration = duration
        self.completedAt = completedAt
        self.kind = kind
        self.weightUnit = weightUnit
    }

    // MARK: - Backwards-compatible decoding
    //
    // Old CloudKit records may be missing `exercises` because the nested
    // array wasn't saved correctly (CloudKit [Any] cast issue). Default
    // to an empty array so the record is still usable for volume/stats.

    private enum CodingKeys: String, CodingKey {
        case id, date, name, exercises, notes, duration, completedAt, kind, weightUnit
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        name = try container.decode(String.self, forKey: .name)
        exercises = (try? container.decode([Exercise].self, forKey: .exercises)) ?? []
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        duration = (try? container.decode(Int.self, forKey: .duration)) ?? 0
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        kind = (try? container.decode(WorkoutKind.self, forKey: .kind)) ?? .standard
        weightUnit = try container.decodeIfPresent(WeightUnit.self, forKey: .weightUnit)
    }

    /// A converted copy; never changes historical input records.
    public func converted(to unit: WeightUnit) -> Workout? {
        guard let source = weightUnit else { return nil }
        guard source != unit else { return self }
        var result = self
        for exercise in result.exercises.indices {
            for set in result.exercises[exercise].targetSets.indices {
                result.exercises[exercise].targetSets[set].prescribedWeight = WeightQuantity(
                    value: exercises[exercise].targetSets[set].prescribedWeight, unit: source
                ).value(in: unit)
                result.exercises[exercise].targetSets[set].completedWeight =
                    exercises[exercise].targetSets[set].completedWeight.map {
                        WeightQuantity(value: $0, unit: source).value(in: unit)
                    }
            }
        }
        result.weightUnit = unit
        return result
    }

    public func totalVolume(in unit: WeightUnit) -> Double? {
        converted(to: unit)?.totalVolume
    }

    public var totalVolume: Double {
        exercises.flatMap { exercise in
            exercise.targetSets.filter(\.isComplete).map { set in
                let reps = set.actualReps ?? set.reps
                return Double(reps) * set.volumeWeight
            }
        }.reduce(0, +)
    }

    public var isComplete: Bool {
        completedAt != nil
    }
}
