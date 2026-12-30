import CloudKit
import XCTest
@testable import SundeeFundeeKit

// MARK: - CloudKitClientTests
//
// NOTE: CloudKit tests require a real iCloud container and cannot run in CI.
// These tests are commented out and should be run manually with proper provisioning.
// Use MockCloudKitClient for unit testing instead.

/*
final class CloudKitClientTests: XCTestCase {
    var sut: CloudKitClient!

    override func setUp() {
        sut = CloudKitClient(containerIdentifier: "iCloud.com.test.container")
    }

    override func tearDown() {
        sut = nil
    }

    func testInit_WithContainerIdentifier_CreatesClient() async {
        let client = CloudKitClient(containerIdentifier: "iCloud.com.example.app")
        XCTAssertNotNil(client)
    }
}
*/

// MARK: - DataError Tests (these can run without CloudKit)

final class DataErrorTests: XCTestCase {
    func testRecordNotFound_Description() {
        let recordID = CKRecord.ID(recordName: "test-record-123")
        let error = DataError.recordNotFound(recordID: recordID)

        let description = error.errorDescription

        XCTAssertNotNil(description)
        XCTAssertTrue(description!.contains("test-record-123"))
    }

    func testNetworkError_WithUnderlying_Description() {
        let underlying = NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Connection failed"])
        let error = DataError.networkError(underlying: underlying)

        let description = error.errorDescription

        XCTAssertNotNil(description)
        XCTAssertTrue(description!.contains("Network error"))
    }

    func testNetworkError_WithoutUnderlying_Description() {
        let error = DataError.networkError(underlying: nil)

        let description = error.errorDescription

        XCTAssertNotNil(description)
        XCTAssertEqual(description, "Network error occurred")
    }

    func testPermissionDenied_Description() {
        let error = DataError.permissionDenied

        let description = error.errorDescription

        XCTAssertNotNil(description)
        XCTAssertTrue(description!.contains("Permission denied"))
    }

    func testInvalidData_Description() {
        let error = DataError.invalidData(description: "Missing required field")

        let description = error.errorDescription

        XCTAssertNotNil(description)
        XCTAssertTrue(description!.contains("Missing required field"))
    }

    func testRecoverySuggestion_RecordNotFound() {
        let error = DataError.recordNotFound(recordID: CKRecord.ID(recordName: "test"))

        let suggestion = error.recoverySuggestion

        XCTAssertNotNil(suggestion)
        XCTAssertTrue(suggestion!.contains("refreshing"))
    }

    func testRecoverySuggestion_NetworkError() {
        let error = DataError.networkError(underlying: nil)

        let suggestion = error.recoverySuggestion

        XCTAssertNotNil(suggestion)
        XCTAssertTrue(suggestion!.contains("internet connection"))
    }

    func testRecoverySuggestion_PermissionDenied() {
        let error = DataError.permissionDenied

        let suggestion = error.recoverySuggestion

        XCTAssertNotNil(suggestion)
        XCTAssertTrue(suggestion!.contains("iCloud"))
    }
}

final class CloudKitConflictResolutionTests: XCTestCase {
    func testDailyPresenceConflictPreservesActionsFromBothDevices() {
        let firstOpen = Date(timeIntervalSince1970: 1)
        let client = DailyPresenceRecord(
            dayKey: "2026-07-26",
            timeZoneIdentifier: "America/New_York",
            firstOpenDate: firstOpen,
            participationLevel: .acted,
            status: .trained,
            actionEvidence: [.trained],
            dateUpdated: Date(timeIntervalSince1970: 3)
        )
        let server = DailyPresenceRecord(
            dayKey: "2026-07-26",
            timeZoneIdentifier: "America/New_York",
            firstOpenDate: firstOpen,
            participationLevel: .acted,
            status: .resting,
            actionEvidence: [.recovered],
            dateUpdated: Date(timeIntervalSince1970: 2)
        )

        let resolved = CloudKitClient.resolveDailyPresenceConflict(
            clientRecord: client,
            serverRecord: server
        )

        XCTAssertEqual(resolved.actionEvidence, [.trained, .recovered])
        XCTAssertEqual(resolved.status, .trained)
    }

    func testReminderConflictKeepsTheNewerRevision() {
        let olderClient = WorkoutReminderSettings(
            isEnabled: true,
            hour: 8,
            dateUpdated: Date(timeIntervalSince1970: 1)
        )
        let newerServer = WorkoutReminderSettings(
            isEnabled: true,
            hour: 10,
            dateUpdated: Date(timeIntervalSince1970: 2)
        )

        let resolved = CloudKitClient.resolveWorkoutReminderSettingsConflict(
            clientRecord: olderClient,
            serverRecord: newerServer
        )

        XCTAssertEqual(resolved, newerServer)
    }

    func testReminderConflictUsesTheServerForEqualRevisions() {
        let revision = Date(timeIntervalSince1970: 2)
        let client = WorkoutReminderSettings(
            isEnabled: true,
            hour: 8,
            dateUpdated: revision
        )
        let server = WorkoutReminderSettings(
            isEnabled: true,
            hour: 10,
            dateUpdated: revision
        )

        let resolved = CloudKitClient.resolveWorkoutReminderSettingsConflict(
            clientRecord: client,
            serverRecord: server
        )

        XCTAssertEqual(resolved, server)
    }
}

// MARK: - MockCloudKitClient Upsert Tests

final class MockCloudKitClientUpsertTests: XCTestCase {
    private var sut: MockCloudKitClient!

    override func setUp() {
        sut = MockCloudKitClient()
    }

    override func tearDown() {
        sut = nil
    }

    func testSave_NewRecord_InsertsSuccessfully() async throws {
        let record = EnrolledProgramRecord(id: "prog-1", name: "Test Program", isActive: true)
        try await sut.save(record, recordType: "EnrolledProgramRecord")

        XCTAssertEqual(sut.recordCount(for: "EnrolledProgramRecord"), 1)

        let fetched: [EnrolledProgramRecord] = try await sut.fetch(
            recordType: "EnrolledProgramRecord",
            predicate: NSPredicate(value: true),
            sortDescriptors: nil
        )
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched.first?.id, "prog-1")
        XCTAssertEqual(fetched.first?.name, "Test Program")
        XCTAssertTrue(fetched.first!.isActive)
    }

    func testSave_ExistingRecord_UpdatesInPlace() async throws {
        let original = EnrolledProgramRecord(id: "prog-1", name: "Test Program", isActive: true)
        try await sut.save(original, recordType: "EnrolledProgramRecord")

        let updated = EnrolledProgramRecord(id: "prog-1", name: "Test Program Updated", isActive: false)
        try await sut.save(updated, recordType: "EnrolledProgramRecord")

        XCTAssertEqual(sut.recordCount(for: "EnrolledProgramRecord"), 1)

        let fetched: [EnrolledProgramRecord] = try await sut.fetch(
            recordType: "EnrolledProgramRecord",
            predicate: NSPredicate(value: true),
            sortDescriptors: nil
        )
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched.first?.name, "Test Program Updated")
        XCTAssertFalse(fetched.first!.isActive)
    }

    func testSave_MultipleRecordsSameID_ResultsInSingleRecord() async throws {
        for i in 0..<3 {
            let record = EnrolledProgramRecord(id: "prog-1", name: "Attempt \(i)", isActive: true)
            try await sut.save(record, recordType: "EnrolledProgramRecord")
        }

        XCTAssertEqual(sut.recordCount(for: "EnrolledProgramRecord"), 1)

        let fetched: [EnrolledProgramRecord] = try await sut.fetch(
            recordType: "EnrolledProgramRecord",
            predicate: NSPredicate(value: true),
            sortDescriptors: nil
        )
        XCTAssertEqual(fetched.first?.name, "Attempt 2")
    }

    func testSave_DifferentRecords_CreatesSeparateEntries() async throws {
        let record1 = EnrolledProgramRecord(id: "prog-1", name: "Program 1", isActive: true)
        let record2 = EnrolledProgramRecord(id: "prog-2", name: "Program 2", isActive: true)
        try await sut.save(record1, recordType: "EnrolledProgramRecord")
        try await sut.save(record2, recordType: "EnrolledProgramRecord")

        XCTAssertEqual(sut.recordCount(for: "EnrolledProgramRecord"), 2)
    }
}

// MARK: - PrivateRecordEraser Tests

/// In-memory stand-in for a private database.
private actor FakePrivateDatabase {
    private var records: [String: Set<String>]
    private(set) var batchSizes: [Int] = []
    private var staleIDs: [String: Set<String>] = [:]
    private var refillType: String?
    private var failuresLeft: Int
    private let keepsListingDeleted: Bool
    private let unqueryableTypes: Set<String>

    init(
        _ records: [String: Set<String>],
        deleteFailures: Int = 0,
        keepsListingDeleted: Bool = false,
        refillType: String? = nil,
        unqueryableTypes: Set<String> = []
    ) {
        self.records = records
        self.failuresLeft = deleteFailures
        self.keepsListingDeleted = keepsListingDeleted
        self.refillType = refillType
        self.unqueryableTypes = unqueryableTypes
    }

    var isEmpty: Bool { records.values.allSatisfy(\.isEmpty) }

    func list(_ type: String) throws -> [CKRecord.ID] {
        if unqueryableTypes.contains(type) {
            throw DataError.schemaNotDeployed(recordType: type, detail: "not marked queryable")
        }
        if type == refillType { records[type, default: []].insert(UUID().uuidString) }
        return records[type, default: []].union(staleIDs[type, default: []])
            .map { CKRecord.ID(recordName: $0) }
    }

    func delete(_ ids: [CKRecord.ID]) throws {
        if failuresLeft > 0 {
            failuresLeft -= 1
            throw DataError.networkError(underlying: nil)
        }
        batchSizes.append(ids.count)
        let names = Set(ids.map(\.recordName))
        for (type, stored) in records {
            if keepsListingDeleted { staleIDs[type, default: []].formUnion(stored.intersection(names)) }
            records[type] = stored.subtracting(names)
        }
    }

    nonisolated func eraser(_ types: [String]) -> PrivateRecordEraser {
        PrivateRecordEraser(
            recordTypes: types,
            recordIDs: { try await self.list($0) },
            delete: { try await self.delete($0) }
        )
    }
}

final class PrivateRecordEraserTests: XCTestCase {
    func testErasesEveryRegisteredTypeInBatches() async throws {
        let types = RecordLifecycleRegistry.privateDeletionRecordTypes
        var records = Dictionary(uniqueKeysWithValues: types.map { ($0, Set(["\($0)-1"])) })
        records["Workout"] = Set((0..<450).map { "workout-\($0)" })
        let database = FakePrivateDatabase(records)

        try await database.eraser(types).eraseAll()

        let isEmpty = await database.isEmpty
        let batchSizes = await database.batchSizes
        XCTAssertTrue(isEmpty)
        XCTAssertEqual(batchSizes.max(), PrivateRecordEraser.batchSize)
        XCTAssertEqual(batchSizes.reduce(0, +), 450 + types.count - 1)
    }

    func testFinishesWhileQueriesStillListDeletedRecords() async throws {
        let database = FakePrivateDatabase(["Workout": ["a", "b"]], keepsListingDeleted: true)
        try await database.eraser(["Workout"]).eraseAll()
        let isEmpty = await database.isEmpty
        XCTAssertTrue(isEmpty)
    }

    func testFailedDeleteThrowsAndRetrySucceeds() async throws {
        let database = FakePrivateDatabase(["Workout": ["a"]], deleteFailures: 1)
        let eraser = database.eraser(["Workout"])
        await assertThrows { try await eraser.eraseAll() }
        try await eraser.eraseAll()
        let isEmpty = await database.isEmpty
        XCTAssertTrue(isEmpty)
    }

    func testFailsWhenRecordsKeepAppearing() async {
        let eraser = FakePrivateDatabase([:], refillType: "Workout").eraser(["Workout"])
        await assertThrows { try await eraser.eraseAll() }
    }

    func testTypeThatCannotBeQueriedIsNotTreatedAsEmpty() async {
        let eraser = FakePrivateDatabase([:], unqueryableTypes: ["Injury"]).eraser(["Workout", "Injury"])
        await assertThrows { try await eraser.eraseAll() }
    }

    func testOnlyAMissingRecordTypeCountsAsEmpty() {
        func error(_ code: CKError.Code, _ message: String) -> Error {
            NSError(domain: CKErrorDomain, code: code.rawValue, userInfo: [NSLocalizedDescriptionKey: message])
        }
        XCTAssertTrue(CloudKitClient.isMissingRecordTypeError(
            error(.unknownItem, "Did not find record type: AccountabilityPodRecord")))
        XCTAssertFalse(CloudKitClient.isMissingRecordTypeError(
            error(.invalidArguments, "Field 'recordName' is not marked queryable")))
        XCTAssertFalse(CloudKitClient.isMissingRecordTypeError(error(.networkFailure, "Offline")))
        XCTAssertFalse(CloudKitClient.isMissingRecordTypeError(error(.notAuthenticated, "Signed out")))
    }

    func testDeletionCoversLegacyNamesButNotPublicTypes() {
        let types = RecordLifecycleRegistry.privateDeletionRecordTypes
        XCTAssertEqual(Set(types).count, types.count)
        for type in ["UserData", "Workout", "PeriodLogRecord", "Celebration", "EnrolledProgram"] {
            XCTAssertTrue(types.contains(type), "Missing \(type)")
        }
        XCTAssertFalse(types.contains("ChallengeInvite"))
    }

    private func assertThrows(
        _ operation: () async throws -> Void,
        line: UInt = #line
    ) async {
        do {
            try await operation()
            XCTFail("Expected an error", line: line)
        } catch {}
    }
}
