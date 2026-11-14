@testable import SundeeFundeeKit
import XCTest
import CloudKit
import SQLite3

final class UnitSafeWorkoutTests: XCTestCase {
    private func workout(weight: Double, unit: WeightUnit?) -> Workout {
        Workout(date: Date(), name: "Units", exercises: [
            Exercise(id: "lift", name: "Squat", category: .compound, bodyweight: 0, targetSets: [
                ExerciseSet(reps: 5, prescribedWeight: weight, type: .fixed,
                            completedWeight: weight, actualReps: 5, isComplete: true)
            ])
        ], completedAt: Date(), weightUnit: unit)
    }

    func testEquivalentInputsAndRepeatedPreferenceChangesPreservePhysicalLoad() throws {
        for kilograms in stride(from: 2.5, through: 300.0, by: 2.5) {
            let pounds = WeightQuantity(value: kilograms, unit: .kg).value(in: .lbs)
            XCTAssertEqual(WeightQuantity(value: pounds, unit: .lbs).kilograms, kilograms, accuracy: 0.00001)
            let original = workout(weight: kilograms, unit: .kg)
            var converted = original
            for _ in 0..<20 {
                converted = try XCTUnwrap(converted.converted(to: .lbs)?.converted(to: .kg))
            }
            XCTAssertEqual(converted.exercises[0].targetSets[0].prescribedWeight, kilograms, accuracy: 0.00001)
            XCTAssertEqual(original.exercises[0].targetSets[0].prescribedWeight, kilograms)
        }
    }

    func testLegacyDecodeStaysUnknownAndExportRoundTripRetainsProvenance() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let tagged = workout(weight: 100, unit: .kg)
        XCTAssertEqual(try decoder.decode(Workout.self, from: encoder.encode(tagged)), tagged)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(tagged)) as? [String: Any])
        json.removeValue(forKey: "weightUnit")
        let legacy = try decoder.decode(Workout.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(legacy.weightUnit)
        XCTAssertNil(legacy.converted(to: .kg))
        XCTAssertNil(legacy.totalVolume(in: .lbs))
        XCTAssertEqual(legacy.exercises[0].targetSets[0].prescribedWeight, 100)
    }

    func testMixedUnitVolumeAndOverloadUseEquivalentPhysicalQuantities() throws {
        let kg = workout(weight: 100, unit: .kg)
        let pounds = try XCTUnwrap(kg.converted(to: .lbs))
        XCTAssertEqual(try XCTUnwrap(kg.totalVolume(in: .kg)), 500, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(pounds.totalVolume(in: .kg)), 500, accuracy: 0.00001)
        let a = ProgressiveOverloadEngine.evaluate(exerciseName: "Squat", workouts: [kg], unit: .kg)
        let b = ProgressiveOverloadEngine.evaluate(exerciseName: "Squat", workouts: [pounds], unit: .kg)
        XCTAssertEqual(try XCTUnwrap(a?.recommendedWeight), try XCTUnwrap(b?.recommendedWeight), accuracy: 0.00001)
        XCTAssertNil(ProgressiveOverloadEngine.evaluate(
            exerciseName: "Squat", workouts: [workout(weight: 100, unit: nil)], unit: .kg))
    }

    func testEquipmentIncrementIsAppliedAfterConversion() {
        let physical = WeightQuantity(value: 100, unit: .kg)
        XCTAssertEqual(physical.roundedValue(in: .lbs, increment: 5), 220)
        XCTAssertEqual(calculatePrescribedWeight(max: 100, reps: 5, unit: .kg), 80)
        XCTAssertEqual(calculatePrescribedWeight(
            max: 100, reps: 5, unit: .kg, increment: WeightIncrement(value: 3, unit: .kg)), 81)
    }

    func testExplicitUnloadedAndBodyweightDoNotCreditPrescribedExternalWeight() {
        let set = ExerciseSet(reps: 5, prescribedWeight: 100, type: .fixed, completedWeight: 0, actualReps: 5, isComplete: true)
        let exercise = Exercise(id: "body", name: "Squat", category: .compound, bodyweight: 0, targetSets: [set])
        XCTAssertEqual(set.volumeWeight, 0)
        XCTAssertEqual(exercise.load(for: set, unit: .kg), .unloaded)
        var bodyweight = exercise
        bodyweight.bodyweight = 1
        XCTAssertEqual(bodyweight.load(for: set, unit: .kg), .bodyweight)
    }
}

final class WorkoutSessionStoreTests: XCTestCase {
    private func checkpoint() -> WorkoutSessionCheckpoint {
        WorkoutSessionCheckpoint(workout: Workout(
            id: "session", date: Date(timeIntervalSince1970: 1_700_000_000),
            name: "Recovery fixture", exercises: []),
            startedAt: Date(timeIntervalSince1970: 1_700_000_000), elapsedSeconds: 42)
    }

    func testReopenRestoresExactWorkoutAndPendingRevision() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("owner.sqlite")
        let first = WorkoutSessionStore(url: url)
        let expected = checkpoint()
        try await first.save(expected)
        let reopened = WorkoutSessionStore(url: url)
        let actual = try await reopened.load(id: expected.workout.id)
        XCTAssertEqual(actual?.workout, expected.workout)
        XCTAssertEqual(actual?.revision, expected.revision)
        XCTAssertEqual(actual?.elapsedSeconds, 42)
        XCTAssertEqual(actual?.needsSync, true)
    }

    func testOldAcknowledgementCannotClearNewerPendingWrite() async throws {
        let store = WorkoutSessionStore()
        let older = checkpoint()
        var newer = older
        newer.revision = "newer"
        try await store.save(older)
        try await store.save(newer)
        try await store.acknowledge(id: older.workout.id, revision: older.revision)
        let saved = try await store.load(id: older.workout.id)
        XCTAssertEqual(saved?.needsSync, true)
        XCTAssertEqual(saved?.revision, "newer")
    }

    func testTwoConnectionsClaimAnEffectAtMostOnceAcrossRelaunch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("owner.sqlite")
        let first = WorkoutSessionStore(url: url)
        let second = WorkoutSessionStore(url: url)
        async let a = first.claimEffect(workoutID: "session", key: "completion")
        async let b = second.claimEffect(workoutID: "session", key: "completion")
        let claims = try await [a, b]
        XCTAssertEqual(claims.filter { $0 }.count, 1)
        let reopened = WorkoutSessionStore(url: url)
        let repeated = try await reopened.claimEffect(workoutID: "session", key: "completion")
        XCTAssertFalse(repeated)
    }

    func testCorruptionIsNotReadAsEmptyOrOverwritten() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("corrupt.sqlite")
        let corrupt = Data("not a database".utf8)
        try corrupt.write(to: url)
        do {
            _ = try await WorkoutSessionStore(url: url).recoverable()
            XCTFail("Corruption must throw, not return empty history.")
        } catch {
            XCTAssertEqual(try Data(contentsOf: url), corrupt)
        }
    }

    func testClearRemovesSessionsAndClaims() async throws {
        let store = WorkoutSessionStore()
        try await store.save(checkpoint())
        _ = try await store.claimEffect(workoutID: "session", key: "completion")
        try await store.clear()
        let records = try await store.recoverable()
        let claim = try await store.claimEffect(workoutID: "session", key: "completion")
        XCTAssertTrue(records.isEmpty)
        XCTAssertTrue(claim)
    }

    func testOwnerStoresAreIsolatedAndGuestCopyPreservesClaims() async throws {
        let source = WorkoutSessionStore()
        let destination = WorkoutSessionStore()
        let other = WorkoutSessionStore()
        let record = checkpoint()
        try await source.save(record)
        _ = try await source.claimEffect(workoutID: record.workout.id, key: "completion")
        try await source.copy(to: destination)
        try await source.copy(to: destination)
        let imported = try await destination.load(id: record.workout.id)
        let isolated = try await other.load(id: record.workout.id)
        let duplicate = try await destination.claimEffect(workoutID: record.workout.id, key: "completion")
        XCTAssertEqual(imported?.workout, record.workout)
        XCTAssertNil(isolated)
        XCTAssertFalse(duplicate)
        try await source.clear()
        let retained = try await destination.load(id: record.workout.id)
        XCTAssertNotNil(retained)
    }

    func testFutureSchemaIsRejectedWithoutReset() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("future.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA user_version=99", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let bytes = try Data(contentsOf: url)
        do {
            _ = try await WorkoutSessionStore(url: url).recoverable()
            XCTFail("Future schema must not be silently downgraded.")
        } catch WorkoutStoreError.incompatibleSchema {
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }
    }

    func testUnwritableDestinationFailsInsteadOfReportingSuccess() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("file, not directory".utf8).write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try await WorkoutSessionStore(url: root.appendingPathComponent("owner.sqlite")).save(checkpoint())
            XCTFail("Must propagate local storage failure.")
        } catch { }
    }
}

private actor FailingSessionStore: WorkoutSessionStoring {
    func save(_ checkpoint: WorkoutSessionCheckpoint) throws { throw WorkoutStoreError.unavailable }
    func load(id: String) -> WorkoutSessionCheckpoint? { nil }
    func recoverable() -> [WorkoutSessionCheckpoint] { [] }
    func acknowledge(id: String, revision: String) {}
    func claimEffect(workoutID: String, key: String) -> Bool { true }
    func clear() {}
}

private actor RecoveringSessionStore: WorkoutSessionStoring {
    private let base = WorkoutSessionStore()
    private var failing = false
    func setFailing(_ value: Bool) { failing = value }
    func save(_ checkpoint: WorkoutSessionCheckpoint) async throws {
        if failing { throw WorkoutStoreError.storageFull }
        try await base.save(checkpoint)
    }
    func load(id: String) async throws -> WorkoutSessionCheckpoint? { try await base.load(id: id) }
    func recoverable() async throws -> [WorkoutSessionCheckpoint] { try await base.recoverable() }
    func acknowledge(id: String, revision: String) async throws { try await base.acknowledge(id: id, revision: revision) }
    func claimEffect(workoutID: String, key: String) async throws -> Bool {
        try await base.claimEffect(workoutID: workoutID, key: key)
    }
    func clear() async throws { try await base.clear() }
}

private actor OfflineWorkoutClient: DataClientProtocol {
    private var online = false
    private let base = MockCloudKitClient()
    func reconnect() { online = true }
    func fetch<T: Decodable & Sendable>(
        recordType: String, predicate: NSPredicate, sortDescriptors: [NSSortDescriptor]?
    ) async throws -> [T] {
        try await base.fetch(recordType: recordType, predicate: predicate, sortDescriptors: sortDescriptors)
    }
    func save<T: Encodable & Sendable>(_ records: [T], recordType: String) async throws {
        guard online else { throw DataError.networkError(underlying: nil) }
        try await base.save(records, recordType: recordType)
    }
    func delete(recordIDs: [CKRecord.ID], recordType: String) async throws {
        try await base.delete(recordIDs: recordIDs, recordType: recordType)
    }
    func deleteAllData() async throws { try await base.deleteAllData() }
}

@MainActor
final class DurableWorkoutCompletionTests: XCTestCase {
    private func workout() -> Workout {
        Workout(id: UUID().uuidString, date: Date(timeIntervalSince1970: 1_700_000_000),
                name: "Completion fixture", exercises: [
                    Exercise(id: "squat", name: "Back Squat", category: .compound, bodyweight: 0,
                             targetSets: [ExerciseSet(reps: 5, prescribedWeight: 100, type: .fixed),
                                          ExerciseSet(reps: 5, prescribedWeight: 100, type: .fixed)])
                ])
    }

    func testFailedPrimarySavePreservesEnteredSetAndNeverCompletesOrCelebrates() async {
        let client = MockCloudKitClient()
        let health = MockHealthKitClient()
        let model = ActiveWorkoutSessionViewModel(
            workout: workout(), dataClient: client, healthClient: health, sessionStore: FailingSessionStore())
        await model.completeSet(actualReps: 3, completedWeight: 95)
        await model.finishWorkout()
        XCTAssertFalse(model.isComplete)
        XCTAssertEqual(model.saveState, .saveFailed)
        XCTAssertNil(model.workout.completedAt)
        XCTAssertEqual(model.workout.exercises[0].targetSets[0].actualReps, 3)
        XCTAssertEqual(model.workout.exercises[0].targetSets[0].completedWeight, 95)
        XCTAssertFalse(model.workout.exercises[0].targetSets[1].isComplete)
        XCTAssertEqual(client.recordCount(for: "GrowthEvent"), 0)
        XCTAssertEqual(health.saveWorkoutCallCount, 0)
        XCTAssertTrue(model.celebrationEvents.isEmpty)
    }

    func testEarlyFinishDoesNotInventPerformedSetsAndRetryDoesNotDuplicateEffects() async {
        let client = MockCloudKitClient()
        let health = MockHealthKitClient()
        let store = WorkoutSessionStore()
        let original = workout()
        let model = ActiveWorkoutSessionViewModel(
            workout: original, dataClient: client, healthClient: health, sessionStore: store)
        await model.finishWorkout()
        await model.finishWorkout()
        XCTAssertTrue(model.isComplete)
        XCTAssertEqual(model.completedSets, 0)
        XCTAssertEqual(model.workout.totalVolume, 0)
        XCTAssertEqual(health.saveWorkoutCallCount, 1)
        let restored = ActiveWorkoutSessionViewModel(
            workout: original, dataClient: client, healthClient: health, sessionStore: store)
        await restored.prepareSession()
        await restored.finishWorkout()
        XCTAssertTrue(restored.isComplete)
        XCTAssertEqual(health.saveWorkoutCallCount, 1)
    }

    func testRelaunchRecoversEnteredRepsAndLoadFromDurableStore() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("owner.sqlite")
        let original = workout()
        let first = ActiveWorkoutSessionViewModel(
            workout: original, dataClient: MockCloudKitClient(), healthClient: MockHealthKitClient(),
            sessionStore: WorkoutSessionStore(url: url))
        await first.completeSet(actualReps: 4, completedWeight: 97.5)
        first.skipRest()
        let restored = ActiveWorkoutSessionViewModel(
            workout: original, dataClient: MockCloudKitClient(), healthClient: MockHealthKitClient(),
            sessionStore: WorkoutSessionStore(url: url))
        await restored.prepareSession()
        XCTAssertEqual(restored.workout.exercises[0].targetSets[0].actualReps, 4)
        XCTAssertEqual(restored.workout.exercises[0].targetSets[0].completedWeight, 97.5)
        XCTAssertFalse(restored.workout.exercises[0].targetSets[1].isComplete)
        XCTAssertEqual(restored.currentSetIndex, 1)
    }

    func testFailedEarlyFinishRetainsIntentAndRetryCompletesOnlyOnce() async throws {
        let store = RecoveringSessionStore()
        let health = MockHealthKitClient()
        let client = MockCloudKitClient()
        let model = ActiveWorkoutSessionViewModel(
            workout: workout(), dataClient: client, healthClient: health, sessionStore: store)
        await model.prepareSession()
        await model.completeSet(actualReps: 4, completedWeight: 95)
        await store.setFailing(true)
        await model.finishWorkout()
        XCTAssertFalse(model.isComplete)
        XCTAssertEqual(health.saveWorkoutCallCount, 0)
        await store.setFailing(false)
        await model.retrySave()
        await model.retrySave()
        XCTAssertTrue(model.isComplete)
        XCTAssertEqual(model.completedSets, 1)
        XCTAssertEqual(model.workout.totalVolume, 380)
        XCTAssertEqual(health.saveWorkoutCallCount, 1)
        XCTAssertEqual(client.recordCount(for: "Workout"), 1)
    }

    func testOfflineCompletionSurvivesRelaunchAndReconnect() async throws {
        let client = OfflineWorkoutClient()
        let store = WorkoutSessionStore()
        let health = MockHealthKitClient()
        let original = workout()
        let model = ActiveWorkoutSessionViewModel(
            workout: original, dataClient: client, healthClient: health, sessionStore: store)
        await model.finishWorkout()
        XCTAssertTrue(model.isComplete)
        XCTAssertEqual(model.saveState, .syncPending)
        let restored = ActiveWorkoutSessionViewModel(
            workout: original, dataClient: client, healthClient: health, sessionStore: store)
        await restored.prepareSession()
        XCTAssertTrue(restored.isComplete)
        XCTAssertEqual(restored.saveState, .syncPending)
        await client.reconnect()
        await restored.retrySave()
        await restored.retrySave()
        XCTAssertEqual(restored.saveState, .synced)
        XCTAssertEqual(health.saveWorkoutCallCount, 1)
        let saved: [Workout] = try await client.fetchAll(recordType: "Workout")
        XCTAssertEqual(saved.count, 1)
    }

    func testUnknownLegacyUnitRequiresConfirmationWithoutReinterpretingLoad() async {
        var original = workout()
        original.weightUnit = nil
        let model = ActiveWorkoutSessionViewModel(
            workout: original, dataClient: MockCloudKitClient(), healthClient: MockHealthKitClient())
        await model.completeSet(actualReps: 5, completedWeight: 100)
        XCTAssertTrue(model.needsWeightUnitConfirmation)
        XCTAssertEqual(model.completedSets, 0)
        await model.confirmLegacyWeightUnit(.kg)
        XCTAssertFalse(model.needsWeightUnitConfirmation)
        XCTAssertEqual(model.workout.exercises[0].targetSets[0].prescribedWeight,
                       WeightQuantity(value: 100, unit: .kg).value(in: model.weightUnit), accuracy: 0.0001)
        XCTAssertEqual(original.weightUnit, nil)
    }

    func testSharedWorkoutProjectionCarriesTheDisplayedUnitAndPhysicalLoad() async throws {
        for unit in [WeightUnit.kg, .lbs] {
            let client = MockCloudKitClient()
            try await client.save(UserSettingsRecord(
                cycleTrackingEnabled: false, weightUnit: unit.rawValue,
                experienceLevel: "beginner", primaryGoal: "strength"), recordType: "UserSettings")
            var original = workout()
            original.weightUnit = .kg
            let model = ActiveWorkoutSessionViewModel(
                workout: original, dataClient: client, healthClient: MockHealthKitClient())
            await model.prepareSession()
            let snapshot = model.activitySnapshotForTesting()
            XCTAssertEqual(snapshot.weightUnitRaw, unit.rawValue)
            let current = try XCTUnwrap(snapshot.current)
            XCTAssertEqual(WeightQuantity(value: current.prescribedWeight, unit: unit).kilograms, 100, accuracy: 0.00001)
            #if canImport(ActivityKit) && os(iOS)
            let content = LiveWorkoutActivityAttributes.contentState(from: snapshot)
            XCTAssertEqual(content.weightUnitRaw, snapshot.weightUnitRaw)
            XCTAssertEqual(content.current?.prescribedWeight, current.prescribedWeight)
            #endif
        }
    }

    func testStaleOwnerSessionCannotPersistOrDispatchCompletion() async throws {
        #if os(iOS)
        let client = MockCloudKitClient()
        let health = MockHealthKitClient()
        let store = WorkoutSessionStore()
        let original = workout()
        let stale = DataClientFactory.Session(ownerID: "stale-fixture-owner", client: client, generation: .max)
        let model = ActiveWorkoutSessionViewModel(
            workout: original, healthClient: health, sessionStore: store, session: stale)
        await model.completeSet(actualReps: 5, completedWeight: 100)
        await model.finishWorkout()
        let saved = try await store.load(id: original.id)
        XCTAssertNil(saved)
        XCTAssertFalse(model.isComplete)
        XCTAssertEqual(client.recordCount(for: "Workout"), 0)
        XCTAssertEqual(health.saveWorkoutCallCount, 0)
        #else
        throw XCTSkip("Production factory requires a hosted iOS CloudKit identity.")
        #endif
    }
}
