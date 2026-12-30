import Foundation
import os.log
#if canImport(WidgetKit) && (os(iOS) || os(watchOS))
import WidgetKit
#endif

private let snapshotLogger = Logger(subsystem: "com.sundeefundee.app", category: "SharedSnapshot")

// MARK: - SharedSnapshotStore
//
// App Group-backed store shared between the main app and the widget extension.
// The widget imports SundeeFundeeKit and reads cycle state written by the main app.

/// Snapshot of current cycle phase, readable from the widget extension.
public struct CyclePhaseSnapshot: Codable, Sendable, Equatable {
    public let phaseRaw: String?
    public let cycleDay: Int?
    public let capturedAt: Date
    public let isSharkWeek: Bool

    public init(phaseRaw: String?, cycleDay: Int?, capturedAt: Date, isSharkWeek: Bool) {
        self.phaseRaw = phaseRaw
        self.cycleDay = cycleDay
        self.capturedAt = capturedAt
        self.isSharkWeek = isSharkWeek
    }
}

public struct DailyReadinessSnapshot: Codable, Sendable, Equatable {
    public let stateRaw: String
    public let totalScore: Int
    public let confidenceRaw: String
    public let modelVersion: String
    public let assessmentDate: Date
    public let capturedAt: Date

    public init(stateRaw: String, totalScore: Int, confidenceRaw: String, modelVersion: String, assessmentDate: Date, capturedAt: Date) {
        self.stateRaw = stateRaw
        self.totalScore = totalScore
        self.confidenceRaw = confidenceRaw
        self.modelVersion = modelVersion
        self.assessmentDate = assessmentDate
        self.capturedAt = capturedAt
    }
}

public struct NextWorkoutSnapshot: Codable, Sendable, Equatable {
    public let workoutName: String
    public let recommendationRaw: String
    public let guidanceDetail: String
    public let scheduledDate: Date
    public let capturedAt: Date

    public init(
        workoutName: String,
        recommendationRaw: String,
        guidanceDetail: String,
        scheduledDate: Date = Date(),
        capturedAt: Date = Date()
    ) {
        self.workoutName = workoutName
        self.recommendationRaw = recommendationRaw
        self.guidanceDetail = guidanceDetail
        self.scheduledDate = scheduledDate
        self.capturedAt = capturedAt
    }
}

public enum SharedSnapshotStore {
    private static let sessionLock = NSRecursiveLock()
    private static let sessionTokenKey = "snapshotSessionGeneration.v1"
    private static let writesFrozenKey = "snapshotWritesFrozen.v1"

    public static var sessionToken: String {
        sessionLock.withLock { defaults?.string(forKey: sessionTokenKey) ?? "initial" }
    }

    /// Delayed producers must present the token captured with their source
    /// session. Clearing snapshots and rejecting an old producer are atomic.
    public static func withSession(_ token: String, _ write: () -> Void) {
        sessionLock.withLock {
            guard token == sessionToken, defaults?.bool(forKey: writesFrozenKey) != true else { return }
            write()
        }
    }
    public static let suiteName = "group.com.sundeefundee.shared"

    private static let cycleKey = "cycleSnapshot.v1"
    private static let sharkWeekBannerSuppressedKey = "sharkWeekBannerSuppressed.v1"
    private static let readinessKey = "dailyReadinessSnapshot.v1"
    private static let nextWorkoutKey = "nextWorkoutSnapshot.v1"
    private static let terminologyStyleKey = "cycleTerminologyStyle.v1"
    private static let gymPrivacyKey = "gymPrivacyEnabled.v1"
    private static let showSharkWeekBannerKey = "showSharkWeekBanner.v1"
    private static let activeWorkoutStateKey = "activeWorkoutState.v1"

    /// Overridable suite for tests. Defaults to the shared App Group.
    /// `nonisolated(unsafe)` because this is a test seam — production code
    /// only reads/writes through the enum's static methods from the main actor
    /// (CyclePhaseCache, widget timeline provider).
    nonisolated(unsafe) public static var defaults: UserDefaults? = UserDefaults(suiteName: suiteName)

    // MARK: - Cycle

    public static func writeCycle(_ snapshot: CyclePhaseSnapshot) {
        sessionLock.lock()
        defer { sessionLock.unlock() }
        guard defaults?.bool(forKey: writesFrozenKey) != true else { return }
        guard let defaults else { return }
        do {
            let data = try encoder().encode(snapshot)
            defaults.set(data, forKey: cycleKey)
        } catch {
            snapshotLogger.error("writeCycle failed: \(error.localizedDescription)")
        }
    }

    public static func readCycle() -> CyclePhaseSnapshot? {
        guard let defaults, let data = defaults.data(forKey: cycleKey) else { return nil }
        return try? decoder().decode(CyclePhaseSnapshot.self, from: data)
    }

    public static func writeReadiness(_ snapshot: DailyReadinessSnapshot) {
        sessionLock.lock()
        defer { sessionLock.unlock() }
        guard defaults?.bool(forKey: writesFrozenKey) != true else { return }
        guard let defaults else { return }
        do { defaults.set(try encoder().encode(snapshot), forKey: readinessKey) } catch { snapshotLogger.error("writeReadiness failed: \(error.localizedDescription)") }
    }

    public static func readReadiness() -> DailyReadinessSnapshot? {
        guard let defaults, let data = defaults.data(forKey: readinessKey) else { return nil }
        return try? decoder().decode(DailyReadinessSnapshot.self, from: data)
    }

    // MARK: - Active Workout State

    public static func writeActiveWorkoutState(_ state: ActiveWorkoutState?) {
        sessionLock.lock()
        defer { sessionLock.unlock() }
        guard defaults?.bool(forKey: writesFrozenKey) != true else { return }
        guard let defaults else { return }
        guard let state else {
            defaults.removeObject(forKey: activeWorkoutStateKey)
            return
        }
        do {
            let data = try encoder().encode(state)
            defaults.set(data, forKey: activeWorkoutStateKey)
        } catch {
            snapshotLogger.error("writeActiveWorkoutState failed: \(error.localizedDescription)")
        }
    }

    public static func readActiveWorkoutState() -> ActiveWorkoutState? {
        guard let defaults, let data = defaults.data(forKey: activeWorkoutStateKey) else { return nil }
        return try? decoder().decode(ActiveWorkoutState.self, from: data)
    }

    // MARK: - Next Workout

    public static func writeNextWorkout(_ snapshot: NextWorkoutSnapshot) {
        sessionLock.lock()
        defer { sessionLock.unlock() }
        guard defaults?.bool(forKey: writesFrozenKey) != true else { return }
        guard let defaults else { return }
        do {
            defaults.set(try encoder().encode(snapshot), forKey: nextWorkoutKey)
        } catch {
            snapshotLogger.error("writeNextWorkout failed: \(error.localizedDescription)")
        }
    }

    public static func readNextWorkout() -> NextWorkoutSnapshot? {
        guard let defaults, let data = defaults.data(forKey: nextWorkoutKey) else { return nil }
        return try? decoder().decode(NextWorkoutSnapshot.self, from: data)
    }

    // MARK: - Test helpers

    /// Deletion/sign-out blocks even producers created after invalidation.
    /// Generation checks alone only reject previously-created producers.
    public static func freezeAccountSnapshots() {
        sessionLock.withLock {
            defaults?.set(true, forKey: writesFrozenKey)
            clearAccountSnapshots()
        }
    }

    /// Only an explicitly activated, non-deleting account may reopen writes.
    public static func beginAccountSession() {
        sessionLock.withLock {
            clearAccountSnapshots()
            defaults?.set(false, forKey: writesFrozenKey)
        }
    }

    /// Removes account-derived values from the shared widget/intent cache.
    /// Preferences intentionally remain device-wide; data snapshots do not.
    public static func clearAccountSnapshots() {
        sessionLock.lock()
        defer { sessionLock.unlock() }
        defaults?.set(UUID().uuidString, forKey: sessionTokenKey)
        defaults?.removeObject(forKey: cycleKey)
        defaults?.removeObject(forKey: readinessKey)
        defaults?.removeObject(forKey: nextWorkoutKey)
        defaults?.removeObject(forKey: activeWorkoutStateKey)
        #if canImport(WidgetKit) && (os(iOS) || os(watchOS))
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    public static func clear() {
        clearAccountSnapshots()
        defaults?.removeObject(forKey: cycleKey)
        defaults?.removeObject(forKey: sharkWeekBannerSuppressedKey)
        defaults?.removeObject(forKey: readinessKey)
        defaults?.removeObject(forKey: nextWorkoutKey)
        defaults?.removeObject(forKey: terminologyStyleKey)
        defaults?.removeObject(forKey: gymPrivacyKey)
        defaults?.removeObject(forKey: showSharkWeekBannerKey)
        defaults?.removeObject(forKey: activeWorkoutStateKey)
    }

    // MARK: - Shark Week Banner

    public static func writeSharkWeekBannerSuppressed(_ isSuppressed: Bool) {
        defaults?.set(isSuppressed, forKey: sharkWeekBannerSuppressedKey)
    }

    public static func readSharkWeekBannerSuppressed() -> Bool {
        defaults?.bool(forKey: sharkWeekBannerSuppressedKey) ?? false
    }

    // MARK: - Terminology & Privacy

    public static func writeTerminologyStyle(_ style: CycleTerminologyStyle) {
        defaults?.set(style.rawValue, forKey: terminologyStyleKey)
    }

    public static func readTerminologyStyle() -> CycleTerminologyStyle {
        guard let raw = defaults?.string(forKey: terminologyStyleKey),
              let style = CycleTerminologyStyle(rawValue: raw) else {
            return .physiological
        }
        return style
    }

    public static func writeGymPrivacyEnabled(_ isEnabled: Bool) {
        defaults?.set(isEnabled, forKey: gymPrivacyKey)
    }

    public static func readGymPrivacyEnabled() -> Bool {
        defaults?.bool(forKey: gymPrivacyKey) ?? false
    }

    public static func writeShowSharkWeekBanner(_ show: Bool) {
        defaults?.set(show, forKey: showSharkWeekBannerKey)
    }

    public static func readShowSharkWeekBanner() -> Bool {
        if let defaults = defaults, defaults.object(forKey: showSharkWeekBannerKey) != nil {
            return defaults.bool(forKey: showSharkWeekBannerKey)
        }
        return true
    }

    // MARK: - Codec

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
