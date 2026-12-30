import Foundation

/// JSON-compatible value used by lifecycle operations to preserve record fields
/// and CloudKit record names without knowing a model's static type.
public indirect enum LifecycleJSONValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([LifecycleJSONValue])
    case object([String: LifecycleJSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([LifecycleJSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: LifecycleJSONValue].self) {
            self = .object(value)
        } else {
            throw DataError.invalidData(description: "Unsupported persisted JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .integer(let value):
            try container.encode(value)
        case .number(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }

    fileprivate func isEquivalent(to other: Self) -> Bool {
        switch (self, other) {
        case (.null, .null):
            true
        case (.bool(let lhs), .bool(let rhs)):
            lhs == rhs
        case (.integer(let lhs), .integer(let rhs)):
            lhs == rhs
        case (.number(let lhs), .number(let rhs)):
            lhs == rhs
        case (.integer(let lhs), .number(let rhs)), (.number(let rhs), .integer(let lhs)):
            Double(lhs) == rhs
        case (.bool(let lhs), .integer(let rhs)), (.integer(let rhs), .bool(let lhs)):
            rhs == (lhs ? 1 : 0)
        case (.bool(let lhs), .number(let rhs)), (.number(let rhs), .bool(let lhs)):
            rhs == (lhs ? 1 : 0)
        case (.string(let lhs), .string(let rhs)):
            lhs == rhs
        case (.array(let lhs), .array(let rhs)):
            lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0.isEquivalent(to: $1) }
        case (.object(let lhs), .object(let rhs)):
            lhs.keys == rhs.keys && lhs.allSatisfy { key, value in
                rhs[key].map(value.isEquivalent(to:)) ?? false
            }
        default:
            false
        }
    }
}

/// One persisted record with its actual stable storage ID and portable fields.
/// `fields` includes `id` so older Codable models can still be decoded even
/// when the storage ID was injected by CloudKit rather than the model.
public struct LifecycleRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let fields: [String: LifecycleJSONValue]

    public init(id: String, fields: [String: LifecycleJSONValue]) {
        self.id = id
        var normalized = fields
        normalized["id"] = .string(id)
        self.fields = normalized
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: LifecycleDynamicKey.self)
        var fields: [String: LifecycleJSONValue] = [:]
        for key in container.allKeys {
            fields[key.stringValue] = try container.decode(
                LifecycleJSONValue.self,
                forKey: key
            )
        }
        guard case .string(let id)? = fields["id"], !id.isEmpty else {
            throw DataError.invalidData(description: "Persisted record has no stable ID")
        }
        self.init(id: id, fields: fields)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: LifecycleDynamicKey.self)
        for (key, value) in fields {
            guard let codingKey = LifecycleDynamicKey(stringValue: key) else { continue }
            try container.encode(value, forKey: codingKey)
        }
    }

    public func encodedRecord() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(fields)
    }

    public func matchesEssentialFields(
        of other: LifecycleRecord,
        fields essentialFields: [String]
    ) -> Bool {
        let keys = essentialFields.isEmpty
            ? Set(fields.keys).union(other.fields.keys)
            : Set(essentialFields)
        return keys.allSatisfy { key in
            let lhs = fields[key] ?? .null
            let rhs = other.fields[key] ?? .null
            return lhs.isEquivalent(to: rhs)
        }
    }
}

private struct LifecycleDynamicKey: CodingKey, Hashable {
    let stringValue: String
    let intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

public enum RecordLifecycleOwnerScope: Sendable, Equatable {
    case privateAccount
    case publicShared
}

public enum RecordLifecycleMigrationPolicy: Sendable, Equatable {
    case copy
    case notApplicable(reason: String)
}

public enum RecordLifecycleExportPolicy: Sendable, Equatable {
    case include
    case notApplicable(reason: String)
}

public enum RecordLifecycleDeletionPolicy: Sendable, Equatable {
    case privateAccount
    case publicRecordsOwnedBy(field: String)
    case notApplicable(reason: String)
}

public enum RecordLifecycleAliasSurface: Sendable, Equatable {
    case guestLocal
    case cloudKit
}

public struct RecordLifecycleAlias: Sendable, Equatable {
    public let storageName: String
    public let surface: RecordLifecycleAliasSurface
    public let includedInMigration: Bool
    public let includedInExport: Bool

    public init(
        storageName: String,
        surface: RecordLifecycleAliasSurface,
        includedInMigration: Bool = true,
        includedInExport: Bool = false
    ) {
        self.storageName = storageName
        self.surface = surface
        self.includedInMigration = includedInMigration
        self.includedInExport = includedInExport
    }
}

public struct RecordLifecycleDescriptor: Sendable {
    public let id: String
    public let displayName: String
    public let cloudKitRecordType: String
    public let aliases: [RecordLifecycleAlias]
    public let schemaVersion: Int
    public let ownerScope: RecordLifecycleOwnerScope
    public let migrationPolicy: RecordLifecycleMigrationPolicy
    public let exportPolicy: RecordLifecycleExportPolicy
    public let deletionPolicy: RecordLifecycleDeletionPolicy
    public let essentialFields: [String]
    public let exportOmittedFields: Set<String>

    private let validatePayload: @Sendable (LifecycleRecord) throws -> Void

    fileprivate init<Model: Decodable & Sendable>(
        id: String,
        displayName: String,
        cloudKitRecordType: String,
        aliases: [RecordLifecycleAlias] = [],
        schemaVersion: Int = 1,
        ownerScope: RecordLifecycleOwnerScope = .privateAccount,
        migrationPolicy: RecordLifecycleMigrationPolicy = .copy,
        exportPolicy: RecordLifecycleExportPolicy = .include,
        deletionPolicy: RecordLifecycleDeletionPolicy = .privateAccount,
        essentialFields: [String],
        exportOmittedFields: Set<String> = [],
        model: Model.Type
    ) {
        self.id = id
        self.displayName = displayName
        self.cloudKitRecordType = cloudKitRecordType
        self.aliases = aliases
        self.schemaVersion = schemaVersion
        self.ownerScope = ownerScope
        self.migrationPolicy = migrationPolicy
        self.exportPolicy = exportPolicy
        self.deletionPolicy = deletionPolicy
        self.essentialFields = essentialFields
        self.exportOmittedFields = exportOmittedFields
        self.validatePayload = { record in
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            _ = try decoder.decode(Model.self, from: record.encodedRecord())
        }
    }

    public func validate(_ record: LifecycleRecord) throws {
        guard !record.id.isEmpty else {
            throw DataError.invalidData(description: "Persisted record has no stable ID")
        }
        try validatePayload(record)
    }
}

/// Static, versioned inventory for every user-owned record type currently
/// persisted through DataClientProtocol. Storage names are compatibility
/// identifiers: this registry never renames a CloudKit record type.
public enum RecordLifecycleRegistry {
    public static let version = 1

    /// Non-CloudKit surfaces are lifecycle inventory too, not implicit omissions.
    /// Operational/authentication payloads are deliberately not portable data.
    public static let localSurfaces: [LocalLifecycleSurface] = [
        .init(id: "workout-journal", name: "Workout checkpoints", exportable: true,
              policy: "Account-hashed SQLite sessions; copy and verify before guest cleanup; fence and purge on deletion."),
        .init(id: "completion-claims", name: "Completion dispatch claims", exportable: true,
              policy: "SQLite effect keys; union without redispatch; fence and purge with workout journal."),
        .init(id: "presence-cache", name: "Local daily presence", exportable: true,
              policy: "Owner-scoped JSON records and pending revisions; merge and verify on promotion; purge on deletion."),
        .init(id: "sync-queue", name: "Pending and stuck sync operations", exportable: false,
              policy: "Owner-scoped defaults; freeze and purge before deletion; never migrate or replay across owners."),
        .init(id: "auth-lifecycle", name: "Authentication and lifecycle intent", exportable: false,
              policy: "Keychain credentials and pending intent; retain interrupted deletion; remove auth only after data cleanup."),
        .init(id: "migration-receipt", name: "Guest cleanup recovery snapshot", exportable: false,
              policy: "Guest defaults snapshot bound to destination; retain through cleanup interruption; remove on acknowledged promotion/deletion."),
        .init(id: "shared-snapshots", name: "Widget and active workout snapshots", exportable: false,
              policy: "App Group cycle, readiness, next-workout, terminology, privacy and active-session projections; invalidate on account transitions."),
        .init(id: "presentation-preferences", name: "Device presentation preferences", exportable: false,
              policy: "Review-prompt counters and share-card presets are device preferences, not training history."),
        .init(id: "export-files", name: "Generated export files", exportable: false,
              policy: "Temporary JSON/PDF sharing artifacts; remove app-owned copies on account deletion. External shares cannot be recalled.")
    ]

    public static let descriptors: [RecordLifecycleDescriptor] = [
        typed("workout", "Workouts", "Workout", ["id", "name", "date", "exercises", "completedAt"], Workout.self),
        typed("one-rep-max", "One-rep maxes", "OneRepMaxRecord", ["id", "exerciseName", "weight", "unit", "date"], OneRepMaxRecord.self),
        typed("challenge", "Challenges", "Challenge", ["id", "title", "type", "tiers"], Challenge.self),
        typed("injury", "Injuries", "Injury", ["id", "name", "locationIds", "recoveryPhase"], Injury.self),
        typed("daily-pain", "Pain logs", "DailyPainLog", ["id", "locationIds", "intensity", "date"], DailyPainLog.self),
        typed("benchmark-result", "Benchmark results", "BenchmarkResult", ["id", "benchmarkId", "score", "date"], BenchmarkResult.self),
        typed(
            "enrolled-program",
            "Enrolled programs",
            "EnrolledProgramRecord",
            ["id", "name", "isActive"],
            EnrolledProgramRecord.self,
            aliases: [
                RecordLifecycleAlias(
                    storageName: "EnrolledProgram",
                    surface: .guestLocal,
                    includedInMigration: true
                )
            ]
        ),
        typed("user-settings", "User settings", "UserSettings", ["id", "weightUnit", "cycleTrackingEnabled"], UserSettingsRecord.self),
        typed(
            "celebration-event",
            "Celebrations",
            "CelebrationEventRecord",
            ["id", "description", "date"],
            CelebrationEventRecord.self,
            aliases: [
                RecordLifecycleAlias(
                    storageName: "Celebration",
                    surface: .cloudKit,
                    includedInMigration: true,
                    includedInExport: true
                )
            ]
        ),
        typed("completed-workout", "Completed workouts", "CompletedWorkoutRecord", ["id", "name", "date", "duration", "isComplete"], CompletedWorkoutRecord.self),
        typed("cycle-phase", "Cycle phase records", "CyclePhaseInfo", ["id", "phase", "confidence", "startDate", "endDate"], CyclePhaseInfo.self),
        typed("cycle-settings", "Cycle settings", "CycleSettings", ["id", "averageCycleLengthDays", "lastPeriodStart"], CycleSettingsRecord.self),
        typed("period-log", "Period logs", "PeriodLogRecord", ["id", "startDate", "endDate"], PeriodLogRecord.self),
        typed("program-session", "Program sessions", "ProgramSessionRecord", ["id", "programId", "sessionId", "workoutId"], ProgramSessionRecord.self),
        typed("weekly-plan", "Weekly training plans", "WeeklyTrainingPlan", ["id", "weekStartDate", "targetWorkoutCount", "preferredWeekdays"], WeeklyTrainingPlan.self),
        typed("workout-reminders", "Workout reminders", "WorkoutReminderSettings", ["id", "isEnabled", "preferredWeekdays"], WorkoutReminderSettings.self),
        typed("equipment-profile", "Equipment profiles", "EquipmentProfile", ["id", "name", "equipmentRaw"], EquipmentProfile.self),
        typed("workout-effort", "Workout effort logs", "WorkoutEffortLog", ["id", "workoutID", "rpe"], WorkoutEffortLog.self),
        typed("workout-adaptation", "Workout adaptations", "WorkoutAdaptationDecisionRecord", ["id", "workoutID", "originalWorkoutJSON", "adaptedWorkoutJSON"], WorkoutAdaptationDecisionRecord.self),
        typed("symptom-check-in", "Symptom check-ins", "SymptomCheckInRecord", ["id", "symptomDate", "cramps", "fatigue", "soreness", "energy"], SymptomCheckInRecord.self),
        typed("return-to-lifting-ramp", "Return-to-lifting ramps", "ReturnToLiftingRampRecord", ["id", "locationIds", "movementPatternRaw"], ReturnToLiftingRampRecord.self),
        typed("buddy-check-in", "Buddy check-ins", "BuddyCheckInRecord", ["id", "threadID", "statusRaw", "checkInDate"], BuddyCheckInRecord.self),
        typed("daily-presence", "Daily presence", DailyPresenceService.recordType, ["id", "dayKey", "participationLevelRaw", "actionEvidenceRaw"], DailyPresenceRecord.self),
        typed("daily-readiness", "Daily readiness", DailyReadinessRecord.recordType, ["id", "dayKey", "stateRaw", "totalScore"], DailyReadinessRecord.self),
        typed("daily-coaching-recommendation", "Daily recommendations", "DailyCoachingRecommendation", ["id", "recommendationDate", "statusRaw", "primaryActionRaw"], DailyCoachingRecommendationRecord.self),
        typed("today-workout-preference", "Today preferences", "TodayWorkoutPreference", ["id", "dateKey", "preferredMinutes"], TodayWorkoutPreferenceRecord.self),
        typed("workout-completion-check-in", "Workout completion check-ins", "WorkoutCompletionCheckIn", ["id", "workoutID", "soreness", "pain"], WorkoutCompletionCheckInRecord.self),
        typed("growth-event", "Product activity events", "GrowthEvent", ["id", "name", "dateCreated"], GrowthEvent.self),
        typed("coach-plan-feedback", "Coach feedback", "CoachPlanFeedback", ["id", "ratingRaw", "surface"], CoachPlanFeedbackRecord.self),
        typed("accountability-pod", "Accountability pods", AccountabilityPod.recordType, ["id", "creatorID", "name", "members"], AccountabilityPod.self,
              exportOmittedFields: ["inviteCode"]),
        typed("pod-encouragement", "Pod encouragements", PodEncouragement.recordType, ["id", "podID", "senderID", "nudgeTypeRaw"], PodEncouragement.self),
        typed("coach-profile", "Coach profile", "CoachProfile", ["id", "totalWorkoutsObserved"], CoachProfile.self),
        typed("workout-completion-memory", "Workout coaching memories", "WorkoutCompletionMemory", ["id", "workoutID", "exerciseNames"], WorkoutCompletionMemory.self),
        typed("workout-edit", "Workout edits", "WorkoutEdit", ["id", "exerciseName", "editType"], WorkoutEdit.self),
        typed("accepted-substitution", "Accepted substitutions", "AcceptedSubstitution", ["id", "originalExercise", "substituteExercise", "accepted"], AcceptedSubstitution.self),
        typed("coach-weekly-summary", "Coach weekly summaries", "CoachWeeklySummary", ["id", "weekStartDate", "workoutsCompleted"], CoachWeeklySummary.self),
        typed("user-profile", "Account profile", "UserData", ["id", "userID", "email", "givenName", "familyName"], UserData.self),
        typed(
            "challenge-invite",
            "Public challenge invitations",
            "ChallengeInvite",
            ["id", "createdByUserID", "inviteToken"],
            ChallengeInvite.self,
            ownerScope: .publicShared,
            migrationPolicy: .notApplicable(reason: "Public invitations are shared records and cannot be rewritten during guest promotion."),
            exportPolicy: .notApplicable(reason: "Public invitation records may contain other participants' information."),
            deletionPolicy: .publicRecordsOwnedBy(field: "createdByUserID")
        ),
        typed(
            "challenge-participant",
            "Public challenge participants",
            "ChallengeParticipant",
            ["id", "userID", "inviteToken"],
            ChallengeParticipant.self,
            ownerScope: .publicShared,
            migrationPolicy: .notApplicable(reason: "Public participation is already shared and cannot be rewritten during guest promotion."),
            exportPolicy: .notApplicable(reason: "Public participant records may contain other participants' information."),
            deletionPolicy: .publicRecordsOwnedBy(field: "userID")
        ),
        typed(
            "challenge-reaction",
            "Public challenge reactions",
            "ChallengeReaction",
            ["id", "userID", "inviteToken", "reaction"],
            ChallengeReaction.self,
            ownerScope: .publicShared,
            migrationPolicy: .notApplicable(reason: "Public participation is already shared and cannot be rewritten during guest promotion."),
            exportPolicy: .notApplicable(reason: "Public reactions are shared collaboration data."),
            deletionPolicy: .publicRecordsOwnedBy(field: "userID")
        ),
        typed(
            "social-challenge-progress",
            "Public challenge progress",
            "SocialChallengeProgressSnapshot",
            ["id", "userID", "inviteToken", "accumulatedVolumeLbs"],
            SocialChallengeProgressSnapshot.self,
            ownerScope: .publicShared,
            migrationPolicy: .notApplicable(reason: "Public progress is already shared and cannot be rewritten during guest promotion."),
            exportPolicy: .notApplicable(reason: "Public progress is shared collaboration data."),
            deletionPolicy: .publicRecordsOwnedBy(field: "userID")
        )
    ]

    /// CloudKit types in the checked-in schema that are app catalogs, shared
    /// infrastructure, or legacy names rather than private user records.
    public static let nonUserCloudKitTypes: [String: String] = [
        "BenchmarkDefinition": "Bundled benchmark catalog; not a user's record.",
        "Program": "Program catalog/template; user enrollment is EnrolledProgramRecord.",
        "Users": "Shared role metadata without an account-owner field.",
        "WOD": "Shared workout-of-the-day content.",
        "Celebration": "Legacy storage alias for CelebrationEventRecord."
    ]

    public static var migrationDescriptors: [RecordLifecycleDescriptor] {
        descriptors.filter { $0.migrationPolicy == .copy }
    }

    public static var exportDescriptors: [RecordLifecycleDescriptor] {
        descriptors.filter { $0.exportPolicy == .include }
    }

    /// Every private storage name that account deletion must empty, including
    /// legacy names.
    static var privateDeletionRecordTypes: [String] {
        descriptors
            .filter { $0.deletionPolicy == .privateAccount }
            .flatMap { [$0.cloudKitRecordType] + $0.aliases.map(\.storageName) }
    }

    public static var publicOwnerDeletionDescriptors: [RecordLifecycleDescriptor] {
        descriptors.filter {
            if case .publicRecordsOwnedBy = $0.deletionPolicy { return true }
            return false
        }
    }

    public static func descriptor(forRecordType recordType: String) -> RecordLifecycleDescriptor? {
        descriptors.first { descriptor in
            descriptor.cloudKitRecordType == recordType
                || descriptor.aliases.contains(where: { $0.storageName == recordType })
        }
    }

    private static func typed<Model: Decodable & Sendable>(
        _ id: String,
        _ displayName: String,
        _ recordType: String,
        _ essentialFields: [String],
        _ model: Model.Type,
        aliases: [RecordLifecycleAlias] = [],
        exportOmittedFields: Set<String> = [],
        ownerScope: RecordLifecycleOwnerScope = .privateAccount,
        migrationPolicy: RecordLifecycleMigrationPolicy = .copy,
        exportPolicy: RecordLifecycleExportPolicy = .include,
        deletionPolicy: RecordLifecycleDeletionPolicy = .privateAccount
    ) -> RecordLifecycleDescriptor {
        RecordLifecycleDescriptor(
            id: id,
            displayName: displayName,
            cloudKitRecordType: recordType,
            aliases: aliases,
            ownerScope: ownerScope,
            migrationPolicy: migrationPolicy,
            exportPolicy: exportPolicy,
            deletionPolicy: deletionPolicy,
            essentialFields: essentialFields,
            exportOmittedFields: exportOmittedFields,
            model: model
        )
    }
}

public struct LocalLifecycleSurface: Sendable {
    public let id: String
    public let name: String
    public let exportable: Bool
    public let policy: String
}
