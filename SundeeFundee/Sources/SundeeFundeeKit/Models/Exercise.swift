import Foundation

// MARK: - Exercise Type
public enum ExerciseType: Equatable, Codable, Sendable {
    case fixed
    case amrap
    case range(min: Int, max: Int)
    case text(String)

    public var description: String {
        switch self {
        case .fixed:
            return "Fixed"
        case .amrap:
            return "AMRAP"
        case .range(let min, let max):
            return "\(min)-\(max) reps"
        case .text(let value):
            return value
        }
    }
}

// MARK: - Exercise Category
public enum ExerciseCategory: String, Equatable, Codable, CaseIterable, Sendable {
    case compound = "Compound"
    case isolation = "Isolation"
    case accessory = "Accessory"
    case warmup = "Warm-up"
    case cooldown = "Cool-down"
}

// MARK: - Exercise Set
public struct ExerciseSet: Equatable, Codable, Identifiable, Sendable {
    public let id: String
    public var reps: Int
    public var prescribedWeight: Double
    public var prescribedPercentage: Double?
    public var type: ExerciseType
    public var completedWeight: Double?
    public var actualReps: Int?
    public var isComplete: Bool

    public init(
        id: String = UUID().uuidString,
        reps: Int,
        prescribedWeight: Double,
        prescribedPercentage: Double? = nil,
        type: ExerciseType,
        completedWeight: Double? = nil,
        actualReps: Int? = nil,
        isComplete: Bool = false
    ) {
        self.id = id
        self.reps = reps
        self.prescribedWeight = prescribedWeight
        self.prescribedPercentage = prescribedPercentage
        self.type = type
        self.completedWeight = completedWeight
        self.actualReps = actualReps
        self.isComplete = isComplete
    }

    /// Weight credited to this set for volume math: the logged completed
    /// weight when positive, otherwise the prescription when positive,
    /// otherwise zero (e.g. bodyweight-only work). Single source for the
    /// volume calculations in `Workout.totalVolume`, `ChallengeEngine`,
    /// `PlateauDetector`, and `ChartDataAggregator`.
    public var volumeWeight: Double {
        if let completed = completedWeight {
            return max(0, completed)
        }
        return prescribedWeight > 0 ? prescribedWeight : 0
    }
}

// MARK: - Exercise
public struct Exercise: Equatable, Codable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var category: ExerciseCategory
    public var bodyweight: Double
    public var targetSets: [ExerciseSet]
    public var notes: String?
    public var restMinutes: Double
    public var grouping: ExerciseGrouping?

    /// Body mass is never counted as external resistance.
    public func load(for set: ExerciseSet, unit: WeightUnit) -> MovementLoad {
        let weight = set.completedWeight ?? set.prescribedWeight
        if weight > 0 { return .external(WeightQuantity(value: weight, unit: unit)) }
        return bodyweight > 0 ? .bodyweight : .unloaded
    }

    public init(
        id: String,
        name: String,
        category: ExerciseCategory,
        bodyweight: Double,
        targetSets: [ExerciseSet],
        notes: String? = nil,
        restMinutes: Double = 2.5,
        grouping: ExerciseGrouping? = nil
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.bodyweight = bodyweight
        self.targetSets = targetSets
        self.notes = notes
        self.restMinutes = restMinutes
        self.grouping = grouping
    }
}
