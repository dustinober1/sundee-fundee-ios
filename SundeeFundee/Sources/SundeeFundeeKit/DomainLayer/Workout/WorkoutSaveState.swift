import Foundation

/// Local durability and remote synchronization are separate outcomes.
public enum WorkoutSaveState: String, Codable, Sendable {
    case saving
    case savedLocally
    case syncPending
    case synced
    case saveFailed

    public var message: String {
        switch self {
        case .saving: return "Saving on this device…"
        case .savedLocally: return "Saved on this device"
        case .syncPending: return "Saved on this device • Sync pending"
        case .synced: return "Saved and synced"
        case .saveFailed: return "Not saved yet • Retry before leaving"
        }
    }
}

public struct WorkoutSessionCheckpoint: Codable, Sendable, Equatable {
    public var workout: Workout
    public var startedAt: Date
    public var elapsedSeconds: Double
    public var exerciseIndex: Int
    public var setIndex: Int
    public var revision: String
    public var needsSync: Bool

    public init(workout: Workout, startedAt: Date, elapsedSeconds: Double,
                exerciseIndex: Int = 0, setIndex: Int = 0,
                revision: String = UUID().uuidString, needsSync: Bool = true) {
        self.workout = workout
        self.startedAt = startedAt
        self.elapsedSeconds = elapsedSeconds
        self.exerciseIndex = exerciseIndex
        self.setIndex = setIndex
        self.revision = revision
        self.needsSync = needsSync
    }
}

/// The same store is used for active recovery, durable completion, and the
/// workout outbox. No second temporary snapshot system owns workout truth.
public protocol WorkoutSessionStoring: Sendable {
    func save(_ checkpoint: WorkoutSessionCheckpoint) async throws
    func load(id: String) async throws -> WorkoutSessionCheckpoint?
    func recoverable() async throws -> [WorkoutSessionCheckpoint]
    func acknowledge(id: String, revision: String) async throws
    func claimEffect(workoutID: String, key: String) async throws -> Bool
    func clear() async throws
}
