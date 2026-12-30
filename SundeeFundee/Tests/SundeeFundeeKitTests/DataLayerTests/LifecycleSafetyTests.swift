import CloudKit
import XCTest
@testable import SundeeFundeeKit

final class LifecycleSafetyTests: XCTestCase {
    func testDeletionDrainsAnOpeningJournalBeforeRemovingFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("owner.sqlite")
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let purged = DispatchSemaphore(value: 0)
        let writer = Task.detached {
            try await WorkoutSessionStore(url: url, beforeOpeningDatabase: {
                entered.signal()
                release.wait()
            }).claimEffect(workoutID: "in-flight", key: "test")
        }
        guard await lifecycleWait(entered, seconds: 5) == .success else {
            release.signal()
            XCTFail("Writer did not reach the injected open suspension")
            return
        }
        let deletion = Task.detached {
            try await WorkoutSessionStore(url: url).purge()
            purged.signal()
        }
        let earlyPurge = await lifecycleWait(purged, seconds: 0.5)
        release.signal()
        _ = await writer.result
        try await deletion.value
        XCTAssertEqual(earlyPurge, .timedOut, "Deletion must drain the in-flight file open")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path),
                       "A previously checked open must not recreate a purged journal")
    }

    @MainActor
    func testNewSnapshotProducerCannotPublishAfterDeletion() async throws {
        let previous = SharedSnapshotStore.defaults
        let suite = "LifecycleSnapshots.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        SharedSnapshotStore.defaults = defaults
        defer {
            SharedSnapshotStore.defaults = previous
            defaults.removePersistentDomain(forName: suite)
        }
        try await AccountDeletionCoordinator(
            ownerID: "guest_local", accountClient: MockCloudKitClient(),
            publicClient: MockCloudKitClient(), includePublicRecords: false
        ).deleteData()
        let newToken = SharedSnapshotStore.sessionToken
        SharedSnapshotStore.withSession(newToken) {
            SharedSnapshotStore.writeCycle(CyclePhaseSnapshot(
                phaseRaw: "luteal", cycleDay: 22, capturedAt: Date(), isSharkWeek: false))
        }
        XCTAssertNil(SharedSnapshotStore.readCycle(),
                     "A new service must not publish while deletion is pending")
        SharedSnapshotStore.beginAccountSession()
        SharedSnapshotStore.withSession(newToken) {
            SharedSnapshotStore.writeCycle(CyclePhaseSnapshot(
                phaseRaw: "stale", cycleDay: 1, capturedAt: Date(), isSharkWeek: false))
        }
        XCTAssertNil(SharedSnapshotStore.readCycle(), "Reopening cannot revive a stale producer")
        SharedSnapshotStore.withSession(SharedSnapshotStore.sessionToken) {
            SharedSnapshotStore.writeCycle(CyclePhaseSnapshot(
                phaseRaw: nil, cycleDay: nil, capturedAt: Date(), isSharkWeek: false))
        }
        XCTAssertNotNil(SharedSnapshotStore.readCycle())
    }

    @MainActor
    func testDirectSnapshotWriteBlockedAfterDeletion() async throws {
        let previous = SharedSnapshotStore.defaults
        let suite = "LifecycleDirectSnapshot.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        SharedSnapshotStore.defaults = defaults
        defer {
            SharedSnapshotStore.defaults = previous
            defaults.removePersistentDomain(forName: suite)
        }
        try await AccountDeletionCoordinator(
            ownerID: "guest_local", accountClient: MockCloudKitClient(),
            publicClient: MockCloudKitClient(), includePublicRecords: false
        ).deleteData()
        // A direct write (not routed through `withSession`) must still be
        // blocked by the persisted freeze even with the current token.
        SharedSnapshotStore.writeCycle(CyclePhaseSnapshot(
            phaseRaw: "luteal", cycleDay: 22, capturedAt: Date(), isSharkWeek: false))
        XCTAssertNil(SharedSnapshotStore.readCycle(),
                     "A direct write must not publish while deletion is pending")
    }

    @MainActor
    func testDirectActiveWorkoutWriteBlockedAfterDeletion() async throws {
        let previous = SharedSnapshotStore.defaults
        let suite = "LifecycleActiveWorkoutSnapshot.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        SharedSnapshotStore.defaults = defaults
        defer {
            SharedSnapshotStore.defaults = previous
            defaults.removePersistentDomain(forName: suite)
        }
        // `CompleteSetAppIntent`/`AddRestAppIntent` (including the Watch
        // process) write this key directly, without a session token.
        SharedSnapshotStore.writeActiveWorkoutState(
            ActiveWorkoutState(workoutID: "retained", workoutName: "Retained")
        )
        try await AccountDeletionCoordinator(
            ownerID: "guest_local", accountClient: MockCloudKitClient(),
            publicClient: MockCloudKitClient(), includePublicRecords: false
        ).deleteData()
        SharedSnapshotStore.writeActiveWorkoutState(
            ActiveWorkoutState(workoutID: "late", workoutName: "Late")
        )
        XCTAssertNil(SharedSnapshotStore.readActiveWorkoutState(),
                     "A retained intent producer must not publish after deletion")
        SharedSnapshotStore.beginAccountSession()
        SharedSnapshotStore.writeActiveWorkoutState(
            ActiveWorkoutState(workoutID: "new", workoutName: "New")
        )
        XCTAssertEqual(SharedSnapshotStore.readActiveWorkoutState()?.workoutID, "new")
    }

    @MainActor
    func testDirectSnapshotWriteBlockedAfterFreeze() async throws {
        let previous = SharedSnapshotStore.defaults
        let suite = "LifecycleDirectSnapshot.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        SharedSnapshotStore.defaults = defaults
        defer {
            SharedSnapshotStore.defaults = previous
            defaults.removePersistentDomain(forName: suite)
        }
        SharedSnapshotStore.freezeAccountSnapshots()
        SharedSnapshotStore.writeCycle(CyclePhaseSnapshot(
            phaseRaw: "luteal", cycleDay: 22, capturedAt: Date(), isSharkWeek: false))
        XCTAssertNil(SharedSnapshotStore.readCycle(),
                     "A direct write must not publish while snapshots are frozen")
        SharedSnapshotStore.beginAccountSession()
        SharedSnapshotStore.writeCycle(CyclePhaseSnapshot(
            phaseRaw: "follicular", cycleDay: 9, capturedAt: Date(), isSharkWeek: false))
        XCTAssertNotNil(SharedSnapshotStore.readCycle(),
                        "Reopening must allow a current producer to publish")
    }

    func testCoachProfileLocalNumericCompatibilityDoesNotDiscardFractionalAverage() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let data = try encoder.encode(CoachProfile(avgWorkoutsPerWeek: 2.75))
        let decoded = try decoder.decode(CoachProfile.self, from: data)
        XCTAssertEqual(decoded.avgWorkoutsPerWeek, 2.75)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["avgWorkoutsPerWeek"] = Int64(3)
        let integerData = try JSONSerialization.data(withJSONObject: fields)
        XCTAssertEqual(try decoder.decode(CoachProfile.self, from: integerData).avgWorkoutsPerWeek, 3)
        // This is Codable/JSON compatibility only; no server field-type claim.
    }

    func testInterruptedPreparationRecoveryPreservesJournalButNotStaleHandles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("guest.sqlite")
        let stale = WorkoutSessionStore(url: url)
        _ = try await stale.claimEffect(workoutID: "before", key: "test")
        try await WorkoutSessionStore(url: url).freezeWrites()
        // Models the authorized migration/no-receipt recovery path after launch.
        try FileLifecycleFence(dataURL: url).recoverInterruptedMigrationPreparation()
        let fresh = WorkoutSessionStore(url: url)
        let snapshot = try await fresh.snapshot()
        XCTAssertEqual(snapshot.completionClaims.count, 1)
        let claimed = try await fresh.claimEffect(workoutID: "after", key: "test")
        XCTAssertTrue(claimed)
        do {
            _ = try await stale.claimEffect(workoutID: "stale", key: "test")
            XCTFail("Interrupted recovery must not revive pre-interruption handles")
        } catch {}
    }

    func testMigrationRecoveryCannotUndoALaterDeletionFence() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("guest.sqlite")
        let migrating = WorkoutSessionStore(url: url)
        try await migrating.freezeWrites()
        try await WorkoutSessionStore(url: url).purge()
        do {
            try await migrating.resumeWritesAfterMigrationFailure()
            XCTFail("Migration recovery must not undo deletion")
        } catch {}
        do {
            _ = try await WorkoutSessionStore(url: url).claimEffect(workoutID: "late", key: "test")
            XCTFail("Fresh writers must remain frozen after deletion")
        } catch {}
        let presence = PresenceLocalStore(ownerID: "guest", baseDirectoryURL: root)
        try await presence.freezeWrites()
        try await PresenceLocalStore(ownerID: "guest", baseDirectoryURL: root).purge()
        do {
            try await presence.resumeWritesAfterMigrationFailure()
            XCTFail("Presence recovery must not undo deletion")
        } catch {}
    }

    func testFailedMigrationRestoresExistingGuestSidecarWriters() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "LifecycleSafety.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let source = LocalDataClient(userDefaults: UserDefaults(suiteName: suite)!)
        let url = root.appendingPathComponent("guest.sqlite")
        let existingJournal = WorkoutSessionStore(url: url)
        _ = try await existingJournal.claimEffect(workoutID: "before", key: "test")
        let existingPresence = PresenceLocalStore(ownerID: "guest", baseDirectoryURL: root)
        let presence = DailyPresenceRecord(dayKey: "2026-11-14", timeZoneIdentifier: "UTC",
                                          firstOpenDate: Date())
        _ = try await existingPresence.save(presence, ownerID: "guest")
        try await source.save(EnrolledProgramRecord(id: "program", name: "Program", isActive: true),
                              recordType: "EnrolledProgramRecord")
        let destination = MockCloudKitClient()
        destination.setFetchFailure(true, for: "EnrolledProgramRecord")
        do {
            _ = try await GuestDataMigrator(
                source: source, destination: destination,
                sourcePresenceStore: PresenceLocalStore(ownerID: "guest", baseDirectoryURL: root),
                sourcePresenceOwnerID: "guest",
                sourceWorkoutSessionStore: WorkoutSessionStore(url: url),
                destinationWorkoutSessionStore: WorkoutSessionStore()
            ).migrate()
            XCTFail("Injected destination failure must fail migration")
        } catch {}
        // Already-open workout services must work, not just newly constructed handles.
        let claimed = try await existingJournal.claimEffect(workoutID: "after", key: "test")
        XCTAssertTrue(claimed)
        _ = try await existingPresence.save(presence, ownerID: "guest")
        let snapshot = try await existingJournal.snapshot()
        XCTAssertEqual(snapshot.completionClaims.count, 2)
    }

    func testGuestDeletionDoesNotRequirePublicCloudKitAccess() async throws {
        let suite = "LifecycleSafety.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let local = LocalDataClient(userDefaults: UserDefaults(suiteName: suite)!)
        let unavailablePublic = MockCloudKitClient()
        for descriptor in RecordLifecycleRegistry.publicOwnerDeletionDescriptors {
            unavailablePublic.setFetchFailure(true, for: descriptor.cloudKitRecordType)
        }
        try await local.save(EnrolledProgramRecord(id: "guest", name: "Guest", isActive: true),
                             recordType: "EnrolledProgramRecord")
        try await AccountDeletionCoordinator(
            ownerID: "guest_local", accountClient: local, publicClient: unavailablePublic,
            includePublicRecords: false
        ).deleteData()
        let names = await local.persistedRecordTypeNames()
        XCTAssertTrue(names.isEmpty)
    }

    func testPublicWriterUsesOwnerFreezeWithoutPrivateQueueReplay() async throws {
        let suite = "LifecycleSafety.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let store = SyncQueueStore(userDefaults: UserDefaults(suiteName: suite)!)
        let remote = MockCloudKitClient()
        let writer = AccountScopedPublicClient(wrapped: remote, store: store,
                                              sessionIsCurrent: { true })
        try await writer.save(EnrolledProgramRecord(id: "first", name: "First", isActive: true),
                              recordType: "Fixture")
        await SyncQueueStore(userDefaults: UserDefaults(suiteName: suite)!).freezeAndPurge()
        do {
            try await writer.save(EnrolledProgramRecord(id: "late", name: "Late", isActive: true),
                                  recordType: "Fixture")
            XCTFail("A retained public writer must not recreate records after cleanup")
        } catch {}
        XCTAssertEqual(remote.recordCount(for: "Fixture"), 1)
        let pending = await store.pendingCount
        XCTAssertEqual(pending, 0)
    }

    func testOwnerWideDrainIncludesOperationsFromOtherQueueInstances() async throws {
        let suite = "LifecycleSafety.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let first = SyncQueueStore(userDefaults: UserDefaults(suiteName: suite)!)
        let second = SyncQueueStore(userDefaults: UserDefaults(suiteName: suite)!)
        XCTAssertTrue(first.operationBarrier === second.operationBarrier)
        try first.operationBarrier.acquire()
        let completed = LifecycleDrainProbe()
        let deletion = Task {
            await second.freezeAndPurge()
            completed.finish()
        }
        while !first.operationBarrier.isFrozen { await Task.yield() }
        XCTAssertFalse(completed.isFinished, "Deletion cannot pass an old actor's in-flight write")
        XCTAssertThrowsError(try second.operationBarrier.acquire())
        first.operationBarrier.release()
        await deletion.value
        XCTAssertTrue(completed.isFinished)
    }
    func testNewAuthenticationDoesNotReviveAnOldQueueStore() async throws {
        let suite = "LifecycleSafety.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let stale = SyncQueueStore(userDefaults: UserDefaults(suiteName: suite)!)
        let deleting = SyncQueueStore(userDefaults: UserDefaults(suiteName: suite)!)
        await deleting.freezeAndPurge()
        await deleting.unfreezeForNewAuthenticatedSession()
        let fresh = SyncQueueStore(userDefaults: UserDefaults(suiteName: suite)!)
        let oldFrozen = await stale.isFrozen
        let newFrozen = await fresh.isFrozen
        XCTAssertTrue(oldFrozen)
        XCTAssertFalse(newFrozen)
    }

    func testAccountSwitchInvalidatesRetainedClient() async throws {
        let ownerA = "LifecycleSafety.A.\(UUID().uuidString)"
        let ownerB = "LifecycleSafety.B.\(UUID().uuidString)"
        defer {
            UserDefaults.standard.removePersistentDomain(forName: DataClientFactory.syncQueueSuiteName(for: ownerA))
            UserDefaults.standard.removePersistentDomain(forName: DataClientFactory.syncQueueSuiteName(for: ownerB))
        }
        let remote = MockCloudKitClient()
        let factory = DataClientFactory(client: remote)
        factory.activate(client: remote, ownerID: ownerA)
        let stale = factory.session.client
        factory.activate(client: remote, ownerID: ownerB)
        do {
            try await stale.save(EnrolledProgramRecord(id: "late", name: "Late", isActive: true),
                                 recordType: "EnrolledProgramRecord")
            XCTFail("An old account's client must not accept writes")
        } catch {}
        XCTAssertEqual(remote.recordCount(for: "EnrolledProgramRecord"), 0)
    }

    func testPresencePurgeBlocksRetainedWriter() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let stale = PresenceLocalStore(ownerID: "account", baseDirectoryURL: root)
        let deleting = PresenceLocalStore(ownerID: "account", baseDirectoryURL: root)
        try await deleting.purge()
        do {
            try await stale.importRecords([], ownerID: "account", markPending: true)
            XCTFail("A stale presence cache must not be recreated after deletion")
        } catch {}
    }

    func testLocalJournalAndClaimsAreIncludedInPortableExport() async throws {
        let journal = WorkoutSessionStore()
        _ = try await journal.claimEffect(workoutID: "workout", key: "analytics")
        let data = await DataExportService(dataClient: MockCloudKitClient(),
                                           workoutSessionStore: journal).exportAll()
        XCTAssertEqual(data.exportSections.first { $0.id == "completion-claims" }?.recordCount, 1)
        XCTAssertEqual(data.exportSections.first { $0.id == "completion-claims" }?.status, .complete)
        XCTAssertEqual(data.exportSections.first { $0.id == "workout-journal" }?.status, .empty)
    }

    func testMigrationReceiptResumesAfterSourceJournalWasPurged() async throws {
        let suite = "LifecycleSafety.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("guest.sqlite")
        let destinationURL = root.appendingPathComponent("account.sqlite")
        let source = LocalDataClient(userDefaults: UserDefaults(suiteName: suite)!)
        let destination = MockCloudKitClient()
        let sourceJournal = WorkoutSessionStore(url: sourceURL)
        _ = try await sourceJournal.claimEffect(workoutID: "workout", key: "completion")
        try await source.save(EnrolledProgramRecord(id: "program", name: "Program", isActive: true),
                              recordType: "EnrolledProgram")
        let first = try await GuestDataMigrator(
            source: source, destination: destination, sourceWorkoutSessionStore: sourceJournal,
            destinationWorkoutSessionStore: WorkoutSessionStore(url: destinationURL),
            destinationID: "account-a"
        ).migrate()
        let resumed = try await GuestDataMigrator(
            source: LocalDataClient(userDefaults: UserDefaults(suiteName: suite)!),
            destination: destination, sourceWorkoutSessionStore: WorkoutSessionStore(url: sourceURL),
            destinationWorkoutSessionStore: WorkoutSessionStore(url: destinationURL),
            destinationID: "account-a"
        ).migrate()
        XCTAssertEqual(first, resumed)
        XCTAssertEqual(destination.recordCount(for: "EnrolledProgramRecord"), 1)
        let snapshot = try await WorkoutSessionStore(url: destinationURL).snapshot()
        XCTAssertEqual(snapshot.completionClaims.count, 1)
        do {
            _ = try await GuestDataMigrator(source: source, destination: MockCloudKitClient(),
                                            destinationID: "account-b").migrate()
            XCTFail("A saved cleanup snapshot must never migrate into another owner")
        } catch {}
    }

    func testJournalDeletionDoesNotRequireDecodingCorruptData() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("owner.sqlite")
        try Data("corrupt".utf8).write(to: url)
        try await WorkoutSessionStore(url: url).purge()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        do {
            _ = try await WorkoutSessionStore(url: url).claimEffect(workoutID: "late", key: "completion")
            XCTFail("Relaunch must not reopen a deleted journal")
        } catch {}
    }

    func testCorruptExportCategoryIsFailedNotEmpty() async throws {
        let suite = "LifecycleSafety.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("corrupt".utf8), forKey: "local_data_PeriodLogRecord")
        let data = await DataExportService(dataClient: LocalDataClient(
            userDefaults: UserDefaults(suiteName: suite)!
        )).exportAll()
        XCTAssertEqual(data.exportSections.first { $0.id == "period-log" }?.status, .failed)
    }

    func testCorruptGuestCategoryCannotBeMigratedAsEmpty() async throws {
        let suite = "LifecycleSafety.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("not-json".utf8), forKey: "local_data_Workout")
        let source = LocalDataClient(userDefaults: UserDefaults(suiteName: suite)!)
        do {
            _ = try await GuestDataMigrator(
                source: source, destination: MockCloudKitClient()
            ).migrate()
            XCTFail("Unreadable source must never be cleared as an empty category")
        } catch {}
        XCTAssertNotNil(defaults.data(forKey: "local_data_Workout"))
    }

    func testDeletingOneLocalClientFreezesPreviouslyOpenedClient() async throws {
        let suite = "LifecycleSafety.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let stale = LocalDataClient(userDefaults: UserDefaults(suiteName: suite)!)
        let deleting = LocalDataClient(userDefaults: UserDefaults(suiteName: suite)!)
        await deleting.freezeWritesForLifecycle()
        try await deleting.deleteAllData()
        do {
            try await stale.save(EnrolledProgramRecord(id: "late", name: "Late", isActive: true),
                                 recordType: "EnrolledProgramRecord")
            XCTFail("A stale local client must not resurrect deleted records")
        } catch {}
    }

    func testPurgingJournalInvalidatesAnAlreadyOpenConnection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("owner.sqlite")
        let stale = WorkoutSessionStore(url: url)
        _ = try await stale.claimEffect(workoutID: "before", key: "test")
        let deleting = WorkoutSessionStore(url: url)
        try await deleting.purge()
        do {
            _ = try await stale.claimEffect(workoutID: "after", key: "test")
            XCTFail("An old SQLite handle must not write after deletion")
        } catch {}
    }

    func testFreezeIsVisibleToAnAlreadyConstructedQueueStore() async throws {
        let suite = "LifecycleSafety.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let stale = SyncQueueStore(userDefaults: UserDefaults(suiteName: suite)!)
        let deleting = SyncQueueStore(userDefaults: UserDefaults(suiteName: suite)!)
        await deleting.freezeAndPurge()
        await stale.append(PendingMutation(recordType: "Workout", operation: .save,
                                          encodedData: Data("[]".utf8)))
        let reopened = SyncQueueStore(userDefaults: UserDefaults(suiteName: suite)!)
        let pending = await reopened.pendingCount
        XCTAssertEqual(pending, 0)
        let frozen = await stale.isFrozen
        XCTAssertTrue(frozen)
    }
}

private func lifecycleWait(_ semaphore: DispatchSemaphore, seconds: Double) async -> DispatchTimeoutResult {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            continuation.resume(returning: semaphore.wait(timeout: .now() + seconds))
        }
    }
}

private final class LifecycleDrainProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    var isFinished: Bool { lock.withLock { finished } }
    func finish() { lock.withLock { finished = true } }
}
