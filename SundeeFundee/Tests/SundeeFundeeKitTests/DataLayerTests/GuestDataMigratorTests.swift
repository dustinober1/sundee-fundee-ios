import CloudKit
import Foundation
import Testing
@testable import SundeeFundeeKit

// MARK: - GuestDataMigratorTests

struct GuestDataMigratorTests {

    // MARK: - Fixtures

    private func seedSource(_ client: MockCloudKitClient) async throws {
        let workout = Workout(
            id: "w1",
            date: Date(timeIntervalSince1970: 1_700_000_000),
            name: "Squat Day",
            exercises: [],
            notes: nil,
            duration: 45,
            completedAt: Date(timeIntervalSince1970: 1_700_003_600)
        )
        try await client.save([workout], recordType: "Workout")

        let challenge = Challenge(
            id: "c1",
            type: .lifetimeVolume,
            title: "Lifetime Volume",
            tiers: [],
            challengeStartDate: Date(timeIntervalSince1970: 1_700_000_000),
            challengeEndDate: nil,
            dateCreated: Date(timeIntervalSince1970: 1_700_000_000)
        )
        try await client.save([challenge], recordType: "Challenge")

        let injury = Injury(
            id: "i1",
            locationIds: "shoulder_left",
            name: "Left shoulder strain",
            recoveryPhase: .acute,
            dateCreated: Date(timeIntervalSince1970: 1_700_000_000),
            phaseUpdated: Date(timeIntervalSince1970: 1_700_000_000),
            notes: nil
        )
        try await client.save([injury], recordType: "Injury")

        let orm = OneRepMaxRecord(
            id: "orm1",
            exerciseName: "Back Squat",
            weight: 225,
            unit: .lbs,
            date: Date(timeIntervalSince1970: 1_700_000_000)
        )
        try await client.save([orm], recordType: "OneRepMaxRecord")

        let benchmark = BenchmarkResult(
            id: "b1",
            benchmarkId: "fran",
            benchmarkName: "Fran",
            score: 180,
            notes: nil,
            date: Date(timeIntervalSince1970: 1_700_000_000),
            cyclePhase: nil
        )
        try await client.save([benchmark], recordType: "BenchmarkResult")

        let program = EnrolledProgramRecord(id: "p1", name: "5/3/1", isActive: true)
        try await client.save([program], recordType: "EnrolledProgram")

        let settings = UserSettingsRecord(
            cycleTrackingEnabled: true,
            weightUnit: "lbs",
            experienceLevel: "intermediate",
            primaryGoal: "strength"
        )
        try await client.save([settings], recordType: "UserSettings")

        let celebration = CelebrationEventRecord(
            id: "ce1",
            description: "PR!",
            date: Date(timeIntervalSince1970: 1_700_000_000)
        )
        try await client.save([celebration], recordType: "CelebrationEventRecord")
    }

    // MARK: - Tests

    @Test("lifecycle registry covers every current private and shared storage name")
    func testRegistryCoversCurrentDataClientRecordTypes() {
        let persistedNames: Set<String> = [
            "Workout",
            "OneRepMaxRecord",
            "Challenge",
            "Injury",
            "DailyPainLog",
            "BenchmarkResult",
            "EnrolledProgram",
            "EnrolledProgramRecord",
            "UserSettings",
            "Celebration",
            "CelebrationEventRecord",
            "CompletedWorkoutRecord",
            "CyclePhaseInfo",
            "CycleSettings",
            "PeriodLogRecord",
            "ProgramSessionRecord",
            "WeeklyTrainingPlan",
            "WorkoutReminderSettings",
            "EquipmentProfile",
            "WorkoutEffortLog",
            "WorkoutAdaptationDecisionRecord",
            "SymptomCheckInRecord",
            "ReturnToLiftingRampRecord",
            "BuddyCheckInRecord",
            "DailyPresenceRecord",
            "DailyReadinessRecord",
            "DailyCoachingRecommendation",
            "TodayWorkoutPreference",
            "WorkoutCompletionCheckIn",
            "GrowthEvent",
            "CoachPlanFeedback",
            "AccountabilityPodRecord",
            "PodEncouragementRecord",
            "CoachProfile",
            "WorkoutCompletionMemory",
            "WorkoutEdit",
            "AcceptedSubstitution",
            "CoachWeeklySummary",
            "UserData",
            "ChallengeInvite",
            "ChallengeParticipant",
            "ChallengeReaction",
            "SocialChallengeProgressSnapshot",
        ]
        let registeredNames = Set(
            RecordLifecycleRegistry.descriptors.flatMap { descriptor in
                [descriptor.cloudKitRecordType]
                    + descriptor.aliases.map(\.storageName)
            }
        )
        let canonicalIDs = RecordLifecycleRegistry.descriptors.map(\.id)
        let canonicalTypes = RecordLifecycleRegistry.descriptors.map(\.cloudKitRecordType)

        #expect(persistedNames.isSubset(of: registeredNames))
        #expect(Set(canonicalIDs).count == canonicalIDs.count)
        #expect(Set(canonicalTypes).count == canonicalTypes.count)
        #expect(RecordLifecycleRegistry.version > 0)
        #expect(
            RecordLifecycleRegistry.descriptor(forRecordType: "EnrolledProgram")?.cloudKitRecordType
                == "EnrolledProgramRecord"
        )
    }

    @Test("migrate copies every supported record type from source to destination")
    func testMigrateCopiesAllRecordTypes() async throws {
        let source = MockCloudKitClient()
        let destination = MockCloudKitClient()
        try await seedSource(source)

        let migrator = GuestDataMigrator(source: source, destination: destination)
        let result = try await migrator.migrate()

        #expect(result.workoutsMigrated == 1)
        #expect(result.challengesMigrated == 1)
        #expect(result.injuriesMigrated == 1)
        #expect(result.oneRepMaxesMigrated == 1)
        #expect(result.benchmarkResultsMigrated == 1)
        #expect(result.enrolledProgramsMigrated == 1)
        #expect(result.settingsMigrated == 1)
        #expect(result.celebrationsMigrated == 1)
        #expect(result.totalCount == 8)

        #expect(destination.recordCount(for: "Workout") == 1)
        #expect(destination.recordCount(for: "Challenge") == 1)
        #expect(destination.recordCount(for: "Injury") == 1)
        #expect(destination.recordCount(for: "OneRepMaxRecord") == 1)
        #expect(destination.recordCount(for: "BenchmarkResult") == 1)
        #expect(destination.recordCount(for: "EnrolledProgramRecord") == 1)
        #expect(destination.recordCount(for: "UserSettings") == 1)
        #expect(destination.recordCount(for: "CelebrationEventRecord") == 1)
    }

    @Test("migrate validates and copies a fixture for every private registry model")
    func testMigrateCopiesEveryRegisteredPrivateModelFixture() async throws {
        let suiteName = "GuestDataMigratorTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let source = makeLocalDataClient(suiteName: suiteName)
        let destination = MockCloudKitClient()
        let fixtures = try lifecycleMigrationFixtures()
        let descriptors = RecordLifecycleRegistry.migrationDescriptors

        #expect(Set(fixtures.keys) == Set(descriptors.map(\.id)))
        for descriptor in descriptors {
            let fixture = try #require(fixtures[descriptor.id])
            try await source.saveFromJSON(
                [fixture],
                recordType: descriptor.cloudKitRecordType
            )
            let records = try await source.fetchRawRecords(
                recordType: descriptor.cloudKitRecordType
            )
            let record = try #require(records.first)
            #expect(Set(descriptor.essentialFields).isSubset(of: Set(record.fields.keys)))
        }

        let result = try await GuestDataMigrator(
            source: source,
            destination: destination
        ).migrate()

        #expect(result.totalCount == descriptors.count)
        #expect(result.recordsMigratedByType.count == descriptors.count)
        for descriptor in descriptors {
            #expect(destination.recordCount(for: descriptor.cloudKitRecordType) == 1)
        }
        #expect(await source.persistedRecordTypeNames().isEmpty)
    }

    @Test("migrate clears source after successful migration")
    func testMigrateClearsSourceOnSuccess() async throws {
        let source = MockCloudKitClient()
        let destination = MockCloudKitClient()
        try await seedSource(source)

        let migrator = GuestDataMigrator(source: source, destination: destination)
        _ = try await migrator.migrate()

        #expect(source.recordCount(for: "Workout") == 0)
        #expect(source.recordCount(for: "Challenge") == 0)
        #expect(source.recordCount(for: "Injury") == 0)
        #expect(source.recordCount(for: "OneRepMaxRecord") == 0)
        #expect(source.recordCount(for: "BenchmarkResult") == 0)
        #expect(source.recordCount(for: "EnrolledProgram") == 0)
        #expect(source.recordCount(for: "UserSettings") == 0)
        #expect(source.recordCount(for: "CelebrationEventRecord") == 0)
    }

    @Test("migrate throws and does not clear source when destination save fails")
    func testMigrateFailsAtomicallyWhenDestinationSaveThrows() async throws {
        let source = MockCloudKitClient()
        let destination = FailingSaveClient()
        try await seedSource(source)

        let sourceWorkoutsBefore = source.recordCount(for: "Workout")
        let sourceSettingsBefore = source.recordCount(for: "UserSettings")
        #expect(sourceWorkoutsBefore == 1)
        #expect(sourceSettingsBefore == 1)

        let migrator = GuestDataMigrator(source: source, destination: destination)

        var didThrow = false
        do {
            _ = try await migrator.migrate()
        } catch {
            didThrow = true
        }
        #expect(didThrow)

        // Source must be untouched
        #expect(source.recordCount(for: "Workout") == sourceWorkoutsBefore)
        #expect(source.recordCount(for: "Challenge") == 1)
        #expect(source.recordCount(for: "Injury") == 1)
        #expect(source.recordCount(for: "OneRepMaxRecord") == 1)
        #expect(source.recordCount(for: "BenchmarkResult") == 1)
        #expect(source.recordCount(for: "EnrolledProgram") == 1)
        #expect(source.recordCount(for: "UserSettings") == sourceSettingsBefore)
        #expect(source.recordCount(for: "CelebrationEventRecord") == 1)
    }

    @Test("migrate returns zero counts and does not throw on empty source")
    func testMigrateEmptySource() async throws {
        let source = MockCloudKitClient()
        let destination = MockCloudKitClient()

        let migrator = GuestDataMigrator(source: source, destination: destination)
        let result = try await migrator.migrate()

        #expect(result.totalCount == 0)
        #expect(result == GuestMigrationResult())

        // Destination was never written to
        #expect(destination.recordCount(for: "Workout") == 0)
        #expect(destination.recordCount(for: "UserSettings") == 0)
    }

    @Test("migrate merges guest presence into the signed-in account before clearing it")
    func testMigrateTransfersPresenceByOwner() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = MockCloudKitClient()
        let destination = MockCloudKitClient()
        let guestStore = PresenceLocalStore(
            ownerID: "guest_local",
            baseDirectoryURL: directory
        )
        let accountStore = PresenceLocalStore(
            ownerID: "account-a",
            baseDirectoryURL: directory
        )
        let date = Date(timeIntervalSince1970: 1_753_528_400)
        let guestRecord = DailyPresenceRecord(
            dayKey: "2025-07-23",
            timeZoneIdentifier: "America/New_York",
            firstOpenDate: date,
            participationLevel: .acted,
            status: .trained,
            actionEvidence: [.trained]
        )
        let remoteRecord = DailyPresenceRecord(
            dayKey: "2025-07-23",
            timeZoneIdentifier: "America/Los_Angeles",
            firstOpenDate: date.addingTimeInterval(-60),
            participationLevel: .acted,
            status: .resting,
            actionEvidence: [.recovered]
        )
        _ = try await guestStore.save(
            guestRecord,
            ownerID: "guest_local"
        )
        try await destination.save(remoteRecord, recordType: DailyPresenceService.recordType)

        let migrator = GuestDataMigrator(
            source: source,
            destination: destination,
            sourcePresenceStore: guestStore,
            sourcePresenceOwnerID: "guest_local",
            destinationPresenceStore: accountStore,
            destinationPresenceOwnerID: "account-a"
        )
        let result = try await migrator.migrate()

        let remote: [DailyPresenceRecord] = try await destination.fetchAll(
            recordType: DailyPresenceService.recordType
        )
        let migrated = try #require(remote.first)
        #expect(
            migrated.actionEvidence
                == Set([DailyPresenceActionEvidence.trained, .recovered])
        )
        #expect(result.presencesMigrated == 1)
        #expect(result.totalCount == 1)
        #expect(
            try await guestStore.load(ownerID: "guest_local").isEmpty
        )
        #expect(try await accountStore.load(ownerID: "account-a") == [migrated])
        #expect(try await accountStore.pending(ownerID: "account-a").isEmpty)
    }

    @Test("failed presence upload keeps the guest presence cache intact")
    func testPresenceMigrationFailureKeepsGuestCache() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = MockCloudKitClient()
        let destination = FailingSaveClient()
        let guestStore = PresenceLocalStore(
            ownerID: "guest_local",
            baseDirectoryURL: directory
        )
        let record = DailyPresenceRecord(
            dayKey: "2025-07-23",
            timeZoneIdentifier: "America/New_York",
            firstOpenDate: Date(timeIntervalSince1970: 1_753_528_400)
        )
        _ = try await guestStore.save(record, ownerID: "guest_local")
        let migrator = GuestDataMigrator(
            source: source,
            destination: destination,
            sourcePresenceStore: guestStore,
            sourcePresenceOwnerID: "guest_local"
        )

        await #expect(throws: (any Error).self) {
            _ = try await migrator.migrate()
        }

        #expect(
            try await guestStore.load(ownerID: "guest_local") == [record]
        )
    }

    @Test("partial destination writes keep guest data and a retry is idempotent")
    func testPartialDestinationFailureCanBeRetried() async throws {
        let source = MockCloudKitClient()
        let destinationStorage = MockCloudKitClient()
        let destination = FailOnceForRecordTypeClient(
            storage: destinationStorage,
            failingRecordType: "Challenge"
        )
        try await source.save(
            [Workout(id: "retry-workout", date: Date(), name: "Retry", exercises: [])],
            recordType: "Workout"
        )
        try await source.save(
            [
                Challenge(
                    id: "retry-challenge",
                    type: .lifetimeVolume,
                    title: "Retry",
                    tiers: [],
                    challengeStartDate: Date(),
                    challengeEndDate: nil,
                    dateCreated: Date()
                )
            ],
            recordType: "Challenge"
        )

        let migrator = GuestDataMigrator(source: source, destination: destination)
        await #expect(throws: (any Error).self) {
            _ = try await migrator.migrate()
        }

        #expect(source.recordCount(for: "Workout") == 1)
        #expect(source.recordCount(for: "Challenge") == 1)
        #expect(destinationStorage.recordCount(for: "Workout") == 1)
        #expect(destinationStorage.recordCount(for: "Challenge") == 0)

        destination.stopFailing()
        let result = try await migrator.migrate()
        #expect(result.workoutsMigrated == 1)
        #expect(result.challengesMigrated == 1)
        #expect(result.totalCount == 2)
        #expect(destinationStorage.recordCount(for: "Workout") == 1)
        #expect(destinationStorage.recordCount(for: "Challenge") == 1)
        #expect((await source.persistedRecordTypeNames()).isEmpty)
    }

    @Test("destination read failure preserves guest data and resumes guest writes")
    func testDestinationReadFailureResumesGuestWrites() async throws {
        let suiteName = "GuestDataMigratorTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let source = makeLocalDataClient(suiteName: suiteName)
        let destination = MockCloudKitClient()
        try await source.save(
            [Workout(id: "read-retry-1", date: Date(), name: "First", exercises: [])],
            recordType: "Workout"
        )
        destination.setFetchFailure(true, for: "Workout")
        let migrator = GuestDataMigrator(source: source, destination: destination)

        await #expect(throws: (any Error).self) {
            _ = try await migrator.migrate()
        }
        #expect(await source.persistedRecordTypeNames() == ["Workout"])

        try await source.save(
            [Workout(id: "read-retry-2", date: Date(), name: "Second", exercises: [])],
            recordType: "Workout"
        )
        destination.setFetchFailure(false, for: "Workout")
        let result = try await migrator.migrate()

        #expect(result.workoutsMigrated == 2)
        #expect(destination.recordCount(for: "Workout") == 2)
        #expect(await source.persistedRecordTypeNames().isEmpty)
    }

    @Test("source raw-record fetch failure preserves data and resumes guest writes")
    func testSourceRawRecordFetchFailureResumesGuestWrites() async throws {
        let suiteName = "GuestDataMigratorTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let sourceStorage = makeLocalDataClient(suiteName: suiteName)
        let source = LifecycleFailureClient(
            base: sourceStorage,
            failure: .rawFetch("Workout")
        )
        let destination = MockCloudKitClient()
        try await sourceStorage.save(
            [Workout(id: "source-read-retry", date: Date(), name: "Retry", exercises: [])],
            recordType: "Workout"
        )

        await #expect(throws: (any Error).self) {
            _ = try await GuestDataMigrator(
                source: source,
                destination: destination
            ).migrate()
        }

        #expect(await sourceStorage.persistedRecordTypeNames() == ["Workout"])
        try await sourceStorage.save(
            [Workout(id: "source-write-resumed", date: Date(), name: "Resumed", exercises: [])],
            recordType: "Workout"
        )
        #expect(await sourceStorage.persistedRecordTypeNames() == ["Workout"])
        #expect(destination.recordCount(for: "Workout") == 0)
    }

    @Test("destination verification mismatch preserves guest records and resumes writes")
    func testDestinationVerificationMismatchPreservesGuestData() async throws {
        let suiteName = "GuestDataMigratorTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let source = makeLocalDataClient(suiteName: suiteName)
        let destinationStorage = MockCloudKitClient()
        let destination = LifecycleFailureClient(
            base: destinationStorage,
            failure: .dropRawSave("Workout")
        )
        try await source.save(
            [Workout(id: "verify-mismatch", date: Date(), name: "Verify", exercises: [])],
            recordType: "Workout"
        )

        await #expect(throws: (any Error).self) {
            _ = try await GuestDataMigrator(
                source: source,
                destination: destination
            ).migrate()
        }

        #expect(await source.persistedRecordTypeNames() == ["Workout"])
        #expect(destinationStorage.recordCount(for: "Workout") == 0)
        try await source.save(
            [Workout(id: "verify-write-resumed", date: Date(), name: "Resumed", exercises: [])],
            recordType: "Workout"
        )
        #expect(await source.persistedRecordTypeNames() == ["Workout"])
    }

    @Test("workout journal destination failure retains guest source and checkpoint")
    func testWorkoutJournalFailurePreservesGuestSource() async throws {
        let suiteName = "GuestDataMigratorTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let source = makeLocalDataClient(suiteName: suiteName)
        let destination = MockCloudKitClient()
        let sourceWorkoutStore = WorkoutSessionStore()
        let destinationStoreURL = root.appendingPathComponent("corrupt-destination.sqlite")
        let corruptDatabase = Data("not a sqlite database".utf8)
        try corruptDatabase.write(to: destinationStoreURL)
        let destinationWorkoutStore = WorkoutSessionStore(url: destinationStoreURL)
        let date = Date(timeIntervalSince1970: 1_753_528_400)
        let checkpoint = WorkoutSessionCheckpoint(
            workout: Workout(id: "journal-workout", date: date, name: "Journal", exercises: []),
            startedAt: date,
            elapsedSeconds: 20
        )
        try await sourceWorkoutStore.save(checkpoint)
        try await source.save([checkpoint.workout], recordType: "Workout")

        await #expect(throws: (any Error).self) {
            _ = try await GuestDataMigrator(
                source: source,
                destination: destination,
                sourceWorkoutSessionStore: sourceWorkoutStore,
                destinationWorkoutSessionStore: destinationWorkoutStore
            ).migrate()
        }

        #expect(await source.persistedRecordTypeNames() == ["Workout"])
        #expect(destination.recordCount(for: "Workout") == 1)
        #expect(try await sourceWorkoutStore.load(id: checkpoint.workout.id) == checkpoint)
        #expect(try Data(contentsOf: destinationStoreURL) == corruptDatabase)
        try await source.save(
            [Workout(id: "journal-write-resumed", date: date, name: "Resumed", exercises: [])],
            recordType: "Workout"
        )
    }

    @Test("source cleanup failure preserves destination and keeps guest writes frozen")
    func testSourceCleanupFailureKeepsGuestWritesFrozen() async throws {
        let suiteName = "GuestDataMigratorTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let sourceStorage = makeLocalDataClient(suiteName: suiteName)
        let source = LifecycleFailureClient(
            base: sourceStorage,
            failure: .deleteAll
        )
        let destination = MockCloudKitClient()
        try await sourceStorage.save(
            [Workout(id: "cleanup-failure", date: Date(), name: "Cleanup", exercises: [])],
            recordType: "Workout"
        )

        await #expect(throws: (any Error).self) {
            _ = try await GuestDataMigrator(
                source: source,
                destination: destination
            ).migrate()
        }

        #expect(await sourceStorage.persistedRecordTypeNames() == ["Workout"])
        #expect(destination.recordCount(for: "Workout") == 1)
        await #expect(throws: (any Error).self) {
            try await sourceStorage.save(
                [Workout(id: "must-stay-frozen", date: Date(), name: "Frozen", exercises: [])],
                recordType: "Workout"
            )
        }
    }

    @Test("unverified source cleanup keeps guest writes frozen")
    func testSourceCleanupVerificationFailureKeepsGuestWritesFrozen() async throws {
        let suiteName = "GuestDataMigratorTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let sourceStorage = makeLocalDataClient(suiteName: suiteName)
        let source = LifecycleFailureClient(
            base: sourceStorage,
            failure: .skipDeleteAll
        )
        let destination = MockCloudKitClient()
        try await sourceStorage.save(
            [Workout(id: "cleanup-verification", date: Date(), name: "Cleanup", exercises: [])],
            recordType: "Workout"
        )

        await #expect(throws: (any Error).self) {
            _ = try await GuestDataMigrator(
                source: source,
                destination: destination
            ).migrate()
        }

        #expect(await sourceStorage.persistedRecordTypeNames() == ["Workout"])
        #expect(destination.recordCount(for: "Workout") == 1)
        await #expect(throws: (any Error).self) {
            try await sourceStorage.save(
                [Workout(id: "verification-must-stay-frozen", date: Date(), name: "Frozen", exercises: [])],
                recordType: "Workout"
            )
        }
    }

    @Test("the EnrolledProgram guest-local alias is copied to canonical storage")
    func testGuestLocalEnrolledProgramAliasMigratesToCanonicalRecordType() async throws {
        let suiteName = "GuestDataMigratorTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let source = makeLocalDataClient(suiteName: suiteName)
        let destination = MockCloudKitClient()
        try await source.save(
            [EnrolledProgramRecord(id: "legacy-program", name: "Legacy", isActive: true)],
            recordType: "EnrolledProgram"
        )

        let result = try await GuestDataMigrator(
            source: source,
            destination: destination
        ).migrate()

        let migrated: [EnrolledProgramRecord] = try await destination.fetchAll(
            recordType: "EnrolledProgramRecord"
        )
        #expect(migrated.map(\.id) == ["legacy-program"])
        #expect(destination.recordCount(for: "EnrolledProgram") == 0)
        #expect(result.enrolledProgramsMigrated == 1)
        #expect((await source.persistedRecordTypeNames()).isEmpty)
    }

    @Test("unregistered guest record types fail safely and guest writes resume")
    func testUnknownGuestRecordTypeIsPreserved() async throws {
        let suiteName = "GuestDataMigratorTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let source = makeLocalDataClient(suiteName: suiteName)
        let destination = MockCloudKitClient()
        try await source.saveFromJSON(
            [Data(#"{"id":"future-1","value":"keep"}"#.utf8)],
            recordType: "FutureRecord"
        )

        await #expect(throws: (any Error).self) {
            _ = try await GuestDataMigrator(
                source: source,
                destination: destination
            ).migrate()
        }

        #expect(await source.persistedRecordTypeNames() == ["FutureRecord"])
        try await source.save(
            [Workout(id: "still-guest", date: Date(), name: "Still guest", exercises: [])],
            recordType: "Workout"
        )
        #expect(await source.persistedRecordTypeNames() == ["FutureRecord", "Workout"])
        #expect(destination.recordCount(for: "Workout") == 0)
    }
}

// MARK: - FailingSaveClient

private func makeLocalDataClient(suiteName: String) -> LocalDataClient {
    guard let defaults = UserDefaults(suiteName: suiteName) else {
        fatalError("Could not create isolated UserDefaults suite for migration tests")
    }
    return LocalDataClient(userDefaults: defaults)
}

func lifecycleMigrationFixtures() throws -> [String: Data] {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let date = Date(timeIntervalSince1970: 1_753_528_400)
    let readiness = ReadinessAssessment(
        assessmentDate: date,
        state: .ready,
        totalScore: 84,
        confidence: .high,
        subScores: [.training: 82],
        availableSignals: [.energy],
        missingSignals: [],
        staleSignals: [],
        positiveReasons: [.highEnergy],
        cautionReasons: [],
        modelVersion: "fixture-v1"
    )
    let pod = AccountabilityPod(
        id: "fixture-pod",
        name: "Fixture Pod",
        creatorID: "fixture-user",
        members: [
            PodMember(id: "fixture-user", displayName: "Fixture User", joinedDate: date)
        ],
        weeklyGoal: PodWeeklyGoal(targetWorkouts: 3, weekStartDate: date),
        inviteCode: "fixture1",
        dateCreated: date,
        dateUpdated: date
    )

    return [
        "workout": try encoder.encode(
            Workout(
                id: "fixture-workout",
                date: date,
                name: "Fixture",
                exercises: [],
                completedAt: date
            )
        ),
        "one-rep-max": try encoder.encode(
            OneRepMaxRecord(
                id: "fixture-one-rep-max",
                exerciseName: "Back Squat",
                weight: 100,
                unit: .kg,
                date: date
            )
        ),
        "challenge": try encoder.encode(
            Challenge(
                id: "fixture-challenge",
                type: .lifetimeVolume,
                title: "Fixture Challenge",
                tiers: [],
                challengeStartDate: date,
                dateCreated: date
            )
        ),
        "injury": try encoder.encode(
            Injury(
                id: "fixture-injury",
                locationIds: "shoulder_left",
                name: "Fixture injury",
                recoveryPhase: .acute,
                dateCreated: date,
                phaseUpdated: date
            )
        ),
        "daily-pain": try encoder.encode(
            DailyPainLog(
                id: "fixture-pain",
                locationIds: "shoulder_left",
                intensity: 2,
                painType: .soreness,
                date: date
            )
        ),
        "benchmark-result": try encoder.encode(
            BenchmarkResult(
                id: "fixture-benchmark",
                benchmarkId: "fixture",
                benchmarkName: "Fixture",
                score: 120,
                date: date
            )
        ),
        "enrolled-program": try encoder.encode(
            EnrolledProgramRecord(id: "fixture-program", name: "Fixture Program", isActive: true)
        ),
        "user-settings": try encoder.encode(
            UserSettingsRecord(
                cycleTrackingEnabled: true,
                weightUnit: "lbs",
                experienceLevel: "intermediate",
                primaryGoal: "strength"
            )
        ),
        "celebration-event": try encoder.encode(
            CelebrationEventRecord(id: "fixture-celebration", description: "Fixture PR", date: date)
        ),
        "completed-workout": try encoder.encode(
            CompletedWorkoutRecord(
                id: "fixture-completed-workout",
                name: "Fixture Workout",
                date: date,
                duration: 30,
                exerciseNames: ["Squat"],
                isComplete: true
            )
        ),
        "cycle-phase": try encoder.encode(
            CyclePhaseInfo(phase: .follicular, confidence: 0.9, startDate: date, endDate: date)
        ),
        "cycle-settings": try encoder.encode(
            CycleSettingsRecord(averageCycleLengthDays: 28, lastPeriodStart: date)
        ),
        "period-log": try encoder.encode(
            PeriodLogRecord(id: "fixture-period", startDate: date, endDate: date)
        ),
        "program-session": try encoder.encode(
            ProgramSessionRecord(
                id: "fixture-session",
                programId: "fixture-program",
                sessionId: "fixture-session",
                workoutId: "fixture-workout",
                week: 1
            )
        ),
        "weekly-plan": try encoder.encode(
            WeeklyTrainingPlan(
                id: "fixture-weekly-plan",
                weekStartDate: date,
                targetWorkoutCount: 3,
                preferredWeekdays: [2, 4, 6],
                dateCreated: date,
                dateUpdated: date
            )
        ),
        "workout-reminders": try encoder.encode(
            WorkoutReminderSettings(id: "fixture-reminders", dateUpdated: date)
        ),
        "equipment-profile": try encoder.encode(
            EquipmentProfile(
                id: "fixture-equipment",
                name: "Fixture Equipment",
                equipmentRaw: EquipmentAccess.fullGym.rawValue,
                isDefault: true,
                sortOrder: 0,
                dateCreated: date,
                dateUpdated: date
            )
        ),
        "workout-effort": try encoder.encode(
            WorkoutEffortLog(
                id: "fixture-effort",
                workoutID: "fixture-workout",
                exerciseName: "Squat",
                setID: nil,
                rpe: 7,
                dateCreated: date
            )
        ),
        "workout-adaptation": try encoder.encode(
            WorkoutAdaptationDecisionRecord(
                id: "fixture-adaptation",
                workoutID: "fixture-workout",
                originalWorkoutJSON: "{}",
                adaptedWorkoutJSON: "{}",
                reasonIDs: ["fixture-reason"],
                reasonText: ["Fixture reason"],
                dateCreated: date
            )
        ),
        "symptom-check-in": try encoder.encode(
            SymptomCheckInRecord(
                id: "fixture-symptoms",
                symptomDate: date,
                cramps: 1,
                fatigue: 2,
                soreness: 3,
                energy: 7,
                dateCreated: date
            )
        ),
        "return-to-lifting-ramp": try encoder.encode(
            ReturnToLiftingRampRecord(
                id: "fixture-ramp",
                locationIds: "shoulder_left",
                movementPatternRaw: WorkoutMovementPattern.push.rawValue,
                maxLoadPercent: 0.5,
                maxWorkingSets: 3,
                dateCreated: date,
                dateUpdated: date
            )
        ),
        "buddy-check-in": try encoder.encode(
            BuddyCheckInRecord(
                id: "fixture-buddy",
                threadID: "fixture-thread",
                displayName: "Fixture User",
                statusRaw: BuddyCheckInStatus.planned.rawValue,
                message: nil,
                checkInDate: date,
                dateCreated: date
            )
        ),
        "daily-presence": try encoder.encode(
            DailyPresenceRecord(
                dayKey: "2025-07-23",
                timeZoneIdentifier: "UTC",
                firstOpenDate: date
            )
        ),
        "daily-readiness": try encoder.encode(
            DailyReadinessRecord(
                assessment: readiness,
                timeZone: TimeZone(identifier: "UTC") ?? .current,
                createdAt: date,
                updatedAt: date
            )
        ),
        "daily-coaching-recommendation": try encoder.encode(
            DailyCoachingRecommendationRecord(
                id: "fixture-recommendation",
                recommendationDate: "2025-07-23",
                statusRaw: DailyCoachingStatus.maintain.rawValue,
                title: "Fixture recommendation",
                summary: "A complete fixture",
                primaryActionRaw: DailyCoachingPrimaryAction.rest.rawValue,
                primaryActionTitle: "Rest",
                reasonCodes: [],
                dateCreated: ISO8601DateFormatter().string(from: date)
            )
        ),
        "today-workout-preference": try encoder.encode(
            TodayWorkoutPreferenceRecord(
                id: "fixture-preference",
                dateKey: "2025-07-23",
                preferredMinutes: 30,
                dateCreated: date
            )
        ),
        "workout-completion-check-in": try encoder.encode(
            WorkoutCompletionCheckInRecord(
                id: "fixture-completion-check-in",
                workoutID: "fixture-workout",
                sessionRPE: 7,
                soreness: 2,
                pain: 0,
                wasRightForToday: true,
                dateCreated: date
            )
        ),
        "growth-event": try encoder.encode(
            GrowthEvent(
                id: "fixture-growth",
                name: "fixture_event",
                dateCreated: date,
                source: "tests"
            )
        ),
        "coach-plan-feedback": try encoder.encode(
            CoachPlanFeedbackRecord(
                id: "fixture-feedback",
                rating: .helpful,
                surface: "today",
                workoutID: "fixture-workout",
                copySource: "fixture",
                promptVersion: "v1",
                reasonCodesJSON: nil,
                dateCreated: date
            )
        ),
        "accountability-pod": try encoder.encode(pod),
        "pod-encouragement": try encoder.encode(
            PodEncouragement(
                id: "fixture-encouragement",
                podID: pod.id,
                senderID: "fixture-user",
                senderName: "Fixture User",
                nudgeType: .cheering,
                dateCreated: date
            )
        ),
        "coach-profile": try encoder.encode(
            CoachProfile(lastUpdated: date)
        ),
        "workout-completion-memory": try encoder.encode(
            WorkoutCompletionMemory(
                id: "fixture-memory",
                workoutID: "fixture-workout",
                exerciseNames: ["Squat"],
                dateCreated: date
            )
        ),
        "workout-edit": try encoder.encode(
            WorkoutEdit(editType: .removedExercise, exerciseName: "Burpee", date: date)
        ),
        "accepted-substitution": try encoder.encode(
            AcceptedSubstitution(
                originalExercise: "Barbell Squat",
                substituteExercise: "Goblet Squat",
                accepted: true,
                reason: "Fixture",
                date: date
            )
        ),
        "coach-weekly-summary": try encoder.encode(
            CoachWeeklySummary(
                weekStartDate: date,
                workoutsCompleted: 3,
                totalMinutes: 120,
                muscleGroupsHit: ["legs"],
                observations: ["Fixture observation"],
                recommendations: ["Keep going"],
                generatedAt: date
            )
        ),
        "user-profile": try encoder.encode(
            UserData(
                userID: "fixture-user",
                email: "fixture@example.com",
                givenName: "Fixture",
                familyName: "User",
                createdAt: date
            )
        )
    ]
}

/// Test-only client whose `save` always throws. Used to verify the
/// migrator does not clear the source when a destination write fails.
private final class FailingSaveClient: DataClientProtocol, @unchecked Sendable {
    func fetch<T>(
        recordType: String,
        predicate: NSPredicate,
        sortDescriptors: [NSSortDescriptor]?
    ) async throws -> [T] where T: Decodable & Sendable {
        []
    }

    func save<T>(
        _ records: [T],
        recordType: String
    ) async throws where T: Encodable & Sendable {
        throw DataError.networkError(underlying: nil)
    }

    func delete(recordIDs: [CKRecord.ID], recordType: String) async throws {
        // no-op
    }

    func deleteAllData() async throws {
        // no-op
    }
}

private final class FailOnceForRecordTypeClient: DataClientProtocol, @unchecked Sendable {
    private let storage: MockCloudKitClient
    private let stateQueue = DispatchQueue(label: "GuestDataMigratorTests.failure-injection")
    private var failingRecordType: String?

    init(storage: MockCloudKitClient, failingRecordType: String) {
        self.storage = storage
        self.failingRecordType = failingRecordType
    }

    func stopFailing() {
        stateQueue.sync {
            failingRecordType = nil
        }
    }

    func fetch<T>(
        recordType: String,
        predicate: NSPredicate,
        sortDescriptors: [NSSortDescriptor]?
    ) async throws -> [T] where T: Decodable & Sendable {
        try await storage.fetch(
            recordType: recordType,
            predicate: predicate,
            sortDescriptors: sortDescriptors
        )
    }

    func fetchRawRecords(recordType: String) async throws -> [LifecycleRecord] {
        try await storage.fetchRawRecords(recordType: recordType)
    }

    func save<T>(
        _ records: [T],
        recordType: String
    ) async throws where T: Encodable & Sendable {
        try await storage.save(records, recordType: recordType)
    }

    func saveFromJSON(_ jsonRecords: [Data], recordType: String) async throws {
        let shouldFail = stateQueue.sync { failingRecordType == recordType }
        if shouldFail {
            throw DataError.networkError(underlying: nil)
        }
        try await storage.saveFromJSON(jsonRecords, recordType: recordType)
    }

    func delete(recordIDs: [CKRecord.ID], recordType: String) async throws {
        try await storage.delete(recordIDs: recordIDs, recordType: recordType)
    }

    func deleteAllData() async throws {
        try await storage.deleteAllData()
    }
}

private final class LifecycleFailureClient:
    DataClientProtocol,
    PersistedRecordTypeListing,
    LifecycleWriteControlling,
    @unchecked Sendable {
    enum Failure: Sendable {
        case rawFetch(String)
        case dropRawSave(String)
        case deleteAll
        case skipDeleteAll
    }

    private let base: any DataClientProtocol
    private let failure: Failure

    init(base: any DataClientProtocol, failure: Failure) {
        self.base = base
        self.failure = failure
    }

    func fetch<T>(
        recordType: String,
        predicate: NSPredicate,
        sortDescriptors: [NSSortDescriptor]?
    ) async throws -> [T] where T: Decodable & Sendable {
        try await base.fetch(
            recordType: recordType,
            predicate: predicate,
            sortDescriptors: sortDescriptors
        )
    }

    func fetchRawRecords(recordType: String) async throws -> [LifecycleRecord] {
        if case .rawFetch(let failingType) = failure, failingType == recordType {
            throw DataError.networkError(underlying: nil)
        }
        return try await base.fetchRawRecords(recordType: recordType)
    }

    func save<T>(
        _ records: [T],
        recordType: String
    ) async throws where T: Encodable & Sendable {
        try await base.save(records, recordType: recordType)
    }

    func delete(recordIDs: [CKRecord.ID], recordType: String) async throws {
        try await base.delete(recordIDs: recordIDs, recordType: recordType)
    }

    func deleteAllData() async throws {
        switch failure {
        case .deleteAll:
            throw DataError.networkError(underlying: nil)
        case .skipDeleteAll:
            return
        case .rawFetch, .dropRawSave:
            try await base.deleteAllData()
        }
    }

    func saveFromJSON(_ jsonRecords: [Data], recordType: String) async throws {
        if case .dropRawSave(let failingType) = failure, failingType == recordType {
            return
        }
        try await base.saveFromJSON(jsonRecords, recordType: recordType)
    }

    func persistedRecordTypeNames() async -> Set<String> {
        guard let inventory = base as? any PersistedRecordTypeListing else { return [] }
        return await inventory.persistedRecordTypeNames()
    }

    func freezeWritesForLifecycle() async {
        await (base as? any LifecycleWriteControlling)?.freezeWritesForLifecycle()
    }

    func resumeWritesAfterLifecycleFailure() async {
        await (base as? any LifecycleWriteControlling)?.resumeWritesAfterLifecycleFailure()
    }
}
