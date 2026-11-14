import Foundation

/// Completeness of one registry-backed export section or one of its storage
/// sources. A fetch error is never represented as an empty section.
public enum ExportSectionStatus: String, Codable, Sendable, Equatable {
    case complete
    case empty
    case failed
    case notApplicable
}

/// Records fetched from one canonical storage name or an explicitly included
/// legacy alias. Keeping the source name makes alias provenance auditable.
public struct ExportedRecordSource: Codable, Sendable, Equatable {
    public let storageName: String
    public let status: ExportSectionStatus
    public let recordCount: Int
    public let failureMessage: String?
    public let records: [LifecycleRecord]

    public init(
        storageName: String,
        status: ExportSectionStatus,
        records: [LifecycleRecord] = [],
        failureMessage: String? = nil
    ) {
        self.storageName = storageName
        self.status = status
        self.recordCount = records.count
        self.failureMessage = failureMessage
        self.records = records
    }
}

/// One canonical lifecycle-registry category in a data export.
public struct ExportRecordSection: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let recordType: String
    public let schemaVersion: Int
    public let status: ExportSectionStatus
    public let recordCount: Int
    public let reason: String?
    public let sources: [ExportedRecordSource]
    public let fieldSemantics: String
    public let unitSemantics: String
    public let dateSemantics: String
    public let timeZoneSemantics: String

    public init(
        id: String,
        displayName: String,
        recordType: String,
        schemaVersion: Int,
        status: ExportSectionStatus,
        reason: String? = nil,
        sources: [ExportedRecordSource] = [],
        fieldSemantics: String = "Field names and stored values are preserved from the app's record model.",
        unitSemantics: String = "Values are exported as stored; unit-bearing records retain their recorded unit. No display-unit conversion is applied.",
        dateSemantics: String = "Date values use ISO 8601 strings. Day-key values remain local calendar labels.",
        timeZoneSemantics: String = "Time-zone identifiers are preserved when present; no time zone is inferred."
    ) {
        self.id = id
        self.displayName = displayName
        self.recordType = recordType
        self.schemaVersion = schemaVersion
        self.status = status
        self.recordCount = sources.reduce(0) { $0 + $1.recordCount }
        self.reason = reason
        self.sources = sources
        self.fieldSemantics = fieldSemantics
        self.unitSemantics = unitSemantics
        self.dateSemantics = dateSemantics
        self.timeZoneSemantics = timeZoneSemantics
    }
}

public enum DataExportCompleteness: String, Codable, Sendable, Equatable {
    case complete
    case partial
}

/// Versioned, portable JSON document produced by the user-facing export.
/// Each section carries its own completeness state and source records.
public struct DataExportDocument: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let registryVersion: Int
    public let exportDate: Date
    public let appVersion: String
    public let completeness: DataExportCompleteness
    public let sections: [ExportRecordSection]

    public init(data: ExportedData) {
        self.schemaVersion = ExportedData.exportSchemaVersion
        self.registryVersion = data.registryVersion
        self.exportDate = data.exportDate
        self.appVersion = data.appVersion
        self.completeness = data.exportSections.contains { $0.status == .failed }
            ? .partial
            : .complete
        self.sections = data.exportSections
    }
}

// MARK: - ExportedData

/// Top-level container for all user data exported from the app.
///
/// Holds every record type the user has created, plus metadata about when
/// the export was produced and which app version generated it. All array
/// fields default to empty and `cycleSettings` defaults to nil so that
/// an empty-state export is valid.
public struct ExportedData: Codable, Sendable {
    public static let exportSchemaVersion = 1

    // MARK: - Metadata

    /// Timestamp of when this export was generated.
    public let exportDate: Date

    /// App version that produced the export (e.g. "1.0.0").
    public let appVersion: String

    // MARK: - Record Collections

    /// Saved workouts.
    public var workouts: [Workout]

    /// One-rep-max tracking records.
    public var oneRepMaxRecords: [OneRepMaxRecord]

    /// Completed workout history entries.
    public var completedWorkoutRecords: [CompletedWorkoutRecord]

    /// Menstrual cycle phase information.
    public var cyclePhaseInfo: [CyclePhaseInfo]

    /// Benchmark attempt results.
    public var benchmarkResults: [BenchmarkResult]

    /// Logged injuries and chronic conditions.
    public var injuries: [Injury]

    /// Daily pain log entries.
    public var painLogs: [DailyPainLog]

    /// Milestone celebration events.
    public var celebrations: [CelebrationEventRecord]

    /// Programs the user is enrolled in.
    public var enrolledPrograms: [EnrolledProgramRecord]

    /// Weekly planning preferences and progress records.
    public var weeklyTrainingPlans: [WeeklyTrainingPlan]

    /// User's cycle tracking settings (at most one record).
    public var cycleSettings: CycleSettingsRecord?

    /// Saved equipment profiles.
    public var equipmentProfiles: [EquipmentProfile]

    /// RPE and session-feel records.
    public var workoutEffortLogs: [WorkoutEffortLog]

    /// Adaptation decision records with original/modified workout snapshots.
    public var adaptationDecisionRecords: [WorkoutAdaptationDecisionRecord]

    /// Symptom check-in records.
    public var symptomCheckInRecords: [SymptomCheckInRecord]

    /// Return-to-lifting ramp records.
    public var returnToLiftingRampRecords: [ReturnToLiftingRampRecord]

    /// Buddy check-in records.
    public var buddyCheckInRecords: [BuddyCheckInRecord]

    /// Registry-driven sections used by the portable export and its UI.
    public var registryVersion: Int
    public var exportSections: [ExportRecordSection]

    // MARK: - Initialization

    public init(
        exportDate: Date = Date(),
        appVersion: String = "1.0.0",
        workouts: [Workout] = [],
        oneRepMaxRecords: [OneRepMaxRecord] = [],
        completedWorkoutRecords: [CompletedWorkoutRecord] = [],
        cyclePhaseInfo: [CyclePhaseInfo] = [],
        benchmarkResults: [BenchmarkResult] = [],
        injuries: [Injury] = [],
        painLogs: [DailyPainLog] = [],
        celebrations: [CelebrationEventRecord] = [],
        enrolledPrograms: [EnrolledProgramRecord] = [],
        weeklyTrainingPlans: [WeeklyTrainingPlan] = [],
        cycleSettings: CycleSettingsRecord? = nil,
        equipmentProfiles: [EquipmentProfile] = [],
        workoutEffortLogs: [WorkoutEffortLog] = [],
        adaptationDecisionRecords: [WorkoutAdaptationDecisionRecord] = [],
        symptomCheckInRecords: [SymptomCheckInRecord] = [],
        returnToLiftingRampRecords: [ReturnToLiftingRampRecord] = [],
        buddyCheckInRecords: [BuddyCheckInRecord] = [],
        registryVersion: Int = RecordLifecycleRegistry.version,
        exportSections: [ExportRecordSection] = []
    ) {
        self.exportDate = exportDate
        self.appVersion = appVersion
        self.workouts = workouts
        self.oneRepMaxRecords = oneRepMaxRecords
        self.completedWorkoutRecords = completedWorkoutRecords
        self.cyclePhaseInfo = cyclePhaseInfo
        self.benchmarkResults = benchmarkResults
        self.injuries = injuries
        self.painLogs = painLogs
        self.celebrations = celebrations
        self.enrolledPrograms = enrolledPrograms
        self.weeklyTrainingPlans = weeklyTrainingPlans
        self.cycleSettings = cycleSettings
        self.equipmentProfiles = equipmentProfiles
        self.workoutEffortLogs = workoutEffortLogs
        self.adaptationDecisionRecords = adaptationDecisionRecords
        self.symptomCheckInRecords = symptomCheckInRecords
        self.returnToLiftingRampRecords = returnToLiftingRampRecords
        self.buddyCheckInRecords = buddyCheckInRecords
        self.registryVersion = registryVersion
        self.exportSections = exportSections
    }

    // MARK: - Factory

    /// Creates an `ExportedData` instance with the current timestamp and app version.
    public static func current() -> ExportedData {
        ExportedData(
            exportDate: Date(),
            appVersion: "1.0.0"
        )
    }

    // MARK: - Category Counts

    /// A dictionary mapping category names to record counts for summary display.
    public var categoryCounts: [String: Int] {
        var counts: [String: Int] = [
            "Workouts": workouts.count,
            "One Rep Maxes": oneRepMaxRecords.count,
            "Completed Workouts": completedWorkoutRecords.count,
            "Cycle Phases": cyclePhaseInfo.count,
            "Cycle Settings": cycleSettings == nil ? 0 : 1,
            "Benchmarks": benchmarkResults.count,
            "Injuries": injuries.count,
            "Pain Logs": painLogs.count,
            "Celebrations": celebrations.count,
            "Programs": enrolledPrograms.count,
            "Weekly Plans": weeklyTrainingPlans.count,
            "Equipment Profiles": equipmentProfiles.count,
            "Effort Logs": workoutEffortLogs.count,
            "Adaptation Decisions": adaptationDecisionRecords.count,
            "Symptom Check-Ins": symptomCheckInRecords.count,
            "Return-to-Lifting Ramps": returnToLiftingRampRecords.count,
            "Buddy Check-Ins": buddyCheckInRecords.count
        ]
        for section in exportSections {
            counts[section.displayName] = section.recordCount
        }
        return counts
    }
}
