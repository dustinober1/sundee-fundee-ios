import Foundation
import os.log

/// Written before source cleanup. Retains the verified snapshot so interruption
/// during cleanup can be resumed even if some source surfaces are already gone.
public struct GuestMigrationCleanupReceipt: Codable, Sendable {
    let registryVersion: Int
    let destinationID: String
    let records: [String: [LifecycleRecord]]
    let presences: [DailyPresenceRecord]
    let guestPresenceCount: Int
    let workouts: WorkoutSessionStoreSnapshot?
}

public protocol GuestMigrationJournalStoring: Sendable {
    func migrationCleanupReceipt() async throws -> GuestMigrationCleanupReceipt?
    func saveMigrationCleanupReceipt(_ receipt: GuestMigrationCleanupReceipt) async throws
    func clearMigratedRecords() async throws
}

private let migrationLogger = Logger(
    subsystem: "com.sundeefundee.app",
    category: "GuestMigration"
)

public enum GuestMigrationStage: String, Sendable {
    case preparing = "Preparing local records"
    case reading = "Reading guest records"
    case transferring = "Copying and verifying records"
    case presence = "Verifying daily presence"
    case workouts = "Verifying recoverable workouts"
    case receipt = "Saving recovery evidence"
    case cleanup = "Finishing verified local cleanup"
    case activation = "Activating your Apple account"
}

public struct GuestMigrationFailure: Error, Sendable {
    public let stage: GuestMigrationStage
    public let category: String?
    /// Cleanup failures require retrying the receipt, not reopening guest writes.
    public let cleanupStarted: Bool
}

/// Summary of records copied from a guest store to an authenticated account.
public struct GuestMigrationResult: Sendable, Equatable {
    public let recordsMigratedByType: [String: Int]
    public let presencesMigrated: Int

    public var workoutsMigrated: Int { recordsMigratedByType["workout", default: 0] }
    public var challengesMigrated: Int { recordsMigratedByType["challenge", default: 0] }
    public var injuriesMigrated: Int { recordsMigratedByType["injury", default: 0] }
    public var oneRepMaxesMigrated: Int { recordsMigratedByType["one-rep-max", default: 0] }
    public var benchmarkResultsMigrated: Int { recordsMigratedByType["benchmark-result", default: 0] }
    public var enrolledProgramsMigrated: Int { recordsMigratedByType["enrolled-program", default: 0] }
    public var settingsMigrated: Int { recordsMigratedByType["user-settings", default: 0] }
    public var celebrationsMigrated: Int { recordsMigratedByType["celebration-event", default: 0] }

    public var totalCount: Int {
        recordsMigratedByType.values.reduce(0, +) + presencesMigrated
    }

    /// Compatibility initializer for callers that construct the original
    /// small migration summary directly.
    public init(
        workoutsMigrated: Int = 0,
        challengesMigrated: Int = 0,
        injuriesMigrated: Int = 0,
        oneRepMaxesMigrated: Int = 0,
        benchmarkResultsMigrated: Int = 0,
        enrolledProgramsMigrated: Int = 0,
        settingsMigrated: Int = 0,
        celebrationsMigrated: Int = 0,
        presencesMigrated: Int = 0
    ) {
        self.init(
            recordsMigratedByType: [
                "workout": workoutsMigrated,
                "challenge": challengesMigrated,
                "injury": injuriesMigrated,
                "one-rep-max": oneRepMaxesMigrated,
                "benchmark-result": benchmarkResultsMigrated,
                "enrolled-program": enrolledProgramsMigrated,
                "user-settings": settingsMigrated,
                "celebration-event": celebrationsMigrated
            ],
            presencesMigrated: presencesMigrated
        )
    }

    public init(
        recordsMigratedByType: [String: Int],
        presencesMigrated: Int = 0
    ) {
        self.recordsMigratedByType = recordsMigratedByType.filter { $0.value > 0 }
        self.presencesMigrated = presencesMigrated
    }
}

/// Copies all registered guest records into an authenticated account.
///
/// A migration is source-preserving until every copied record, presence entry,
/// and optional workout journal has been verified at its destination. The
/// guest store is then cleared. Unknown local record types stop the migration
/// before any source cleanup, rather than being silently discarded.
public struct GuestDataMigrator: Sendable {
    private let source: any DataClientProtocol
    private let destination: any DataClientProtocol
    private let sourcePresenceStore: (any PresenceLocalStoring)?
    private let sourcePresenceOwnerID: String?
    private let destinationPresenceStore: (any PresenceLocalStoring)?
    private let destinationPresenceOwnerID: String?
    private let sourceWorkoutSessionStore: WorkoutSessionStore?
    private let destinationWorkoutSessionStore: WorkoutSessionStore?
    private let destinationID: String
    private let progress: @Sendable (GuestMigrationStage) async -> Void

    public init(
        source: any DataClientProtocol,
        destination: any DataClientProtocol,
        sourcePresenceStore: (any PresenceLocalStoring)? = nil,
        sourcePresenceOwnerID: String? = nil,
        destinationPresenceStore: (any PresenceLocalStoring)? = nil,
        destinationPresenceOwnerID: String? = nil,
        sourceWorkoutSessionStore: WorkoutSessionStore? = nil,
        destinationWorkoutSessionStore: WorkoutSessionStore? = nil,
        destinationID: String = "injected-destination",
        progress: @escaping @Sendable (GuestMigrationStage) async -> Void = { _ in }
    ) {
        self.source = source
        self.destination = destination
        self.sourcePresenceStore = sourcePresenceStore
        self.sourcePresenceOwnerID = sourcePresenceOwnerID
        self.destinationPresenceStore = destinationPresenceStore
        self.destinationPresenceOwnerID = destinationPresenceOwnerID
        self.sourceWorkoutSessionStore = sourceWorkoutSessionStore
        self.destinationWorkoutSessionStore = destinationWorkoutSessionStore
        self.destinationID = destinationID
        self.progress = progress
    }

    public func migrate() async throws -> GuestMigrationResult {
        let writeController = source as? any LifecycleWriteControlling
        await writeController?.freezeWritesForLifecycle()
        var destinationVerified = false
        var stage = GuestMigrationStage.preparing
        await progress(stage)

        do {
            // Sidecars accept writes independently of DataClientProtocol.
            try await sourceWorkoutSessionStore?.freezeWrites()
            try await (sourcePresenceStore as? PresenceLocalStore)?.freezeWrites()
            let journal = source as? any GuestMigrationJournalStoring
            if let receipt = try await journal?.migrationCleanupReceipt() {
                guard receipt.destinationID == destinationID,
                      receipt.registryVersion == RecordLifecycleRegistry.version else {
                    throw DataError.invalidData(description: "Guest cleanup belongs to a different account or registry.")
                }
                destinationVerified = true
                stage = .transferring
                await progress(stage)
                for descriptor in RecordLifecycleRegistry.migrationDescriptors {
                    try await copyAndVerify(receipt.records[descriptor.id] ?? [], descriptor: descriptor)
                }
                if !receipt.presences.isEmpty { try await saveAndVerifyPresences(receipt.presences) }
                if let workouts = receipt.workouts {
                    guard let destinationWorkoutSessionStore else { throw WorkoutStoreError.unavailable }
                    try await destinationWorkoutSessionStore.importAndVerify(workouts)
                }
                stage = .cleanup
                await progress(stage)
                try await cleanupSource(journal: journal)
                return GuestMigrationResult(recordsMigratedByType: migrationCounts(
                    records: receipt.records, workouts: receipt.workouts),
                                            presencesMigrated: receipt.guestPresenceCount)
            }
            guard let sourceInventory = source as? any PersistedRecordTypeListing else {
                throw DataError.invalidData(
                    description: "Guest storage cannot enumerate its persisted record types."
                )
            }
            let persistedNames = await sourceInventory.persistedRecordTypeNames()
            let descriptors = RecordLifecycleRegistry.migrationDescriptors
            let supportedNames = Set(
                descriptors.flatMap { descriptor in
                    [descriptor.cloudKitRecordType]
                        + descriptor.aliases
                            .filter(\.includedInMigration)
                            .map(\.storageName)
                }
            )
            let unknownNames = persistedNames.subtracting(supportedNames)
            guard unknownNames.isEmpty else {
                throw DataError.invalidData(
                    description: "Guest storage contains unregistered record types: "
                        + unknownNames.sorted().joined(separator: ", ")
                )
            }

            stage = .reading
            await progress(stage)
            let sourceRecords = try await loadSourceRecords(
                descriptors: descriptors,
                persistedNames: persistedNames
            )
            stage = .presence
            await progress(stage)
            let guestPresences = try await loadSourcePresences()
            let mergedPresences = try await mergeWithDestinationPresences(guestPresences)
            try validateWorkoutStorePair()

            stage = .transferring
            await progress(stage)
            for descriptor in descriptors {
                guard let records = sourceRecords[descriptor.id], !records.isEmpty else {
                    continue
                }
                try await copyAndVerify(
                    records,
                    descriptor: descriptor
                )
            }

            if !guestPresences.isEmpty {
                stage = .presence
                await progress(stage)
                try await saveAndVerifyPresences(mergedPresences)
            }

            stage = .workouts
            await progress(stage)
            let workoutSnapshot = try await sourceWorkoutSessionStore?.snapshot()
            if let workoutSnapshot,
               let destinationWorkoutSessionStore {
                try await destinationWorkoutSessionStore.importAndVerify(workoutSnapshot)
            }

            stage = .receipt
            await progress(stage)
            try await journal?.saveMigrationCleanupReceipt(GuestMigrationCleanupReceipt(
                registryVersion: RecordLifecycleRegistry.version,
                destinationID: destinationID, records: sourceRecords,
                presences: mergedPresences,
                guestPresenceCount: Set(guestPresences.map(\.dayKey)).count,
                workouts: workoutSnapshot
            ))
            destinationVerified = true

            // `deleteAllData` is only reached after the inventory check above
            // and after every destination has been reconciled.
            stage = .cleanup
            await progress(stage)
            try await cleanupSource(journal: journal)

            let counts = migrationCounts(records: sourceRecords, workouts: workoutSnapshot)
            let result = GuestMigrationResult(
                recordsMigratedByType: counts,
                presencesMigrated: Set(guestPresences.map(\.dayKey)).count
            )
            migrationLogger.info("Guest migration verified \(result.totalCount) records")
            return result
        } catch {
            migrationLogger.error("Migration failed at \(stage.rawValue): \(String(describing: error))")
            // Before destination verification, a retry should remain possible
            // from the guest session. Once cleanup starts, retain the durable
            // freeze so a partially-cleaned lifecycle operation cannot accept
            // new writes into the guest namespace.
            if !destinationVerified {
                do {
                    try await sourceWorkoutSessionStore?.resumeWritesAfterMigrationFailure()
                    try await (sourcePresenceStore as? PresenceLocalStore)?.resumeWritesAfterMigrationFailure()
                } catch {
                    migrationLogger.error("Guest write recovery remains fenced: \(String(describing: error))")
                    throw GuestMigrationFailure(stage: stage, category: nil, cleanupStarted: false)
                }
                await writeController?.resumeWritesAfterLifecycleFailure()
            }
            if let failure = error as? GuestMigrationFailure {
                throw GuestMigrationFailure(stage: failure.stage, category: failure.category,
                                            cleanupStarted: destinationVerified)
            }
            throw GuestMigrationFailure(stage: stage, category: nil, cleanupStarted: destinationVerified)
        }
    }

    private func migrationCounts(
        records: [String: [LifecycleRecord]], workouts: WorkoutSessionStoreSnapshot?
    ) -> [String: Int] {
        var counts = records.mapValues(\.count)
        if let workouts {
            counts["workout-journal"] = workouts.checkpoints.count
            counts["completion-claims"] = workouts.completionClaims.count
        }
        return counts
    }

    private func cleanupSource(journal: (any GuestMigrationJournalStoring)?) async throws {
        if let journal {
            try await journal.clearMigratedRecords()
        } else {
            try await source.deleteAllData()
        }
        if let inventory = source as? any PersistedRecordTypeListing,
           !(await inventory.persistedRecordTypeNames()).isEmpty {
            throw DataError.invalidData(description: "Guest record cleanup could not be verified.")
        }
        if let sourcePresenceStore, let sourcePresenceOwnerID {
            try await sourcePresenceStore.clear(ownerID: sourcePresenceOwnerID)
        }
        try await sourceWorkoutSessionStore?.purge()
    }

    private func loadSourceRecords(
        descriptors: [RecordLifecycleDescriptor],
        persistedNames: Set<String>
    ) async throws -> [String: [LifecycleRecord]] {
        var result: [String: [LifecycleRecord]] = [:]
        for descriptor in descriptors {
            let sourceNames = (
                [descriptor.cloudKitRecordType]
                    + descriptor.aliases
                        .filter(\.includedInMigration)
                        .map(\.storageName)
            ).filter(persistedNames.contains)
            guard !sourceNames.isEmpty else { continue }

            var recordsByID: [String: LifecycleRecord] = [:]
            for sourceName in sourceNames {
                let records: [LifecycleRecord]
                do {
                    records = try await source.fetchRawRecords(recordType: sourceName)
                } catch {
                    throw GuestMigrationFailure(stage: .reading, category: descriptor.displayName,
                                                cleanupStarted: false)
                }
                for record in records {
                    try descriptor.validate(record)
                    if let existing = recordsByID[record.id] {
                        guard existing.matchesEssentialFields(of: record, fields: []) else {
                            throw DataError.invalidData(
                                description: "Conflicting guest records share ID \(record.id) "
                                    + "for \(descriptor.cloudKitRecordType)."
                            )
                        }
                    } else {
                        recordsByID[record.id] = record
                    }
                }
            }
            result[descriptor.id] = recordsByID.values.sorted { $0.id < $1.id }
        }
        return result
    }

    private func copyAndVerify(
        _ sourceRecords: [LifecycleRecord],
        descriptor: RecordLifecycleDescriptor
    ) async throws {
        do {
            try await transferAndVerify(sourceRecords, descriptor: descriptor)
        } catch {
            throw GuestMigrationFailure(stage: .transferring, category: descriptor.displayName,
                                        cleanupStarted: false)
        }
    }

    private func transferAndVerify(
        _ sourceRecords: [LifecycleRecord], descriptor: RecordLifecycleDescriptor
    ) async throws {
        guard !sourceRecords.isEmpty else { return }
        let existing = try await destination.fetchRawRecords(
            recordType: descriptor.cloudKitRecordType
        )
        var destinationByID: [String: LifecycleRecord] = [:]
        for record in existing {
            if let duplicate = destinationByID[record.id],
               !duplicate.matchesEssentialFields(of: record, fields: []) {
                throw DataError.invalidData(
                    description: "The destination contains conflicting records for "
                        + "\(descriptor.cloudKitRecordType)/\(record.id)."
                )
            }
            destinationByID[record.id] = record
        }

        var missing: [LifecycleRecord] = []
        for record in sourceRecords {
            if let existing = destinationByID[record.id] {
                guard existing.matchesEssentialFields(of: record, fields: []) else {
                    throw DataError.invalidData(
                        description: "Guest and account records conflict for "
                            + "\(descriptor.cloudKitRecordType)/\(record.id)."
                    )
                }
            } else {
                missing.append(record)
            }
        }
        if !missing.isEmpty {
            try await destination.saveRawRecords(
                missing,
                recordType: descriptor.cloudKitRecordType
            )
        }

        let verified = try await destination.fetchRawRecords(
            recordType: descriptor.cloudKitRecordType
        )
        let verifiedByID = Dictionary(
            verified.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for record in sourceRecords {
            guard let actual = verifiedByID[record.id],
                  record.matchesEssentialFields(of: actual, fields: []) else {
                throw DataError.invalidData(
                    description: "Destination verification failed for "
                        + "\(descriptor.cloudKitRecordType)/\(record.id)."
                )
            }
        }
    }

    private func loadSourcePresences() async throws -> [DailyPresenceRecord] {
        guard let sourcePresenceStore else { return [] }
        guard let sourcePresenceOwnerID else {
            throw DataError.invalidData(
                description: "Guest presence migration is missing its source owner."
            )
        }
        return try await sourcePresenceStore.load(ownerID: sourcePresenceOwnerID)
    }

    private func mergeWithDestinationPresences(
        _ guestPresences: [DailyPresenceRecord]
    ) async throws -> [DailyPresenceRecord] {
        guard !guestPresences.isEmpty else { return [] }
        let remote: [DailyPresenceRecord] = try await destination.fetchAll(
            recordType: DailyPresenceService.recordType
        )
        var mergedByDay: [String: DailyPresenceRecord] = [:]
        for record in remote + guestPresences {
            if let existing = mergedByDay[record.dayKey] {
                mergedByDay[record.dayKey] = existing.merging(with: record)
            } else {
                mergedByDay[record.dayKey] = record
            }
        }
        return mergedByDay.values.sorted {
            if $0.dayKey != $1.dayKey { return $0.dayKey < $1.dayKey }
            return $0.id < $1.id
        }
    }

    private func saveAndVerifyPresences(
        _ records: [DailyPresenceRecord]
    ) async throws {
        try await destination.save(
            records,
            recordType: DailyPresenceService.recordType
        )

        let remote: [DailyPresenceRecord] = try await destination.fetchAll(
            recordType: DailyPresenceService.recordType
        )
        let actualByDay = Dictionary(
            remote.map { ($0.dayKey, $0) },
            uniquingKeysWith: { first, later in first.merging(with: later) }
        )
        for record in records {
            guard actualByDay[record.dayKey] == record else {
                throw DataError.invalidData(
                    description: "Destination verification failed for daily presence "
                        + "\(record.dayKey)."
                )
            }
        }

        if let destinationPresenceStore, let destinationPresenceOwnerID {
            try await destinationPresenceStore.importRecords(
                records,
                ownerID: destinationPresenceOwnerID,
                markPending: false
            )
            let cached = try await destinationPresenceStore.load(
                ownerID: destinationPresenceOwnerID
            )
            let cachedByDay = Dictionary(
                cached.map { ($0.dayKey, $0) },
                uniquingKeysWith: { first, later in first.merging(with: later) }
            )
            for record in records {
                guard cachedByDay[record.dayKey] == record else {
                    throw DataError.invalidData(
                        description: "Destination cache verification failed for daily presence "
                            + "\(record.dayKey)."
                    )
                }
            }
        }
    }

    private func validateWorkoutStorePair() throws {
        guard (sourceWorkoutSessionStore == nil) == (destinationWorkoutSessionStore == nil) else {
            throw DataError.invalidData(
                description: "Workout migration requires both source and destination stores."
            )
        }
    }
}
