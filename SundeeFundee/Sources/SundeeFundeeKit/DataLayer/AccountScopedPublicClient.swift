import CloudKit
import Foundation

/// Public collaboration writes share the private owner's lifecycle drain but
/// are never put in the private outbox (which would replay to the wrong scope).
struct AccountScopedPublicClient: DataClientProtocol {
    let wrapped: any DataClientProtocol
    let store: SyncQueueStore
    let sessionIsCurrent: @Sendable () -> Bool

    func fetch<T: Decodable & Sendable>(
        recordType: String, predicate: NSPredicate, sortDescriptors: [NSSortDescriptor]?
    ) async throws -> [T] {
        try await wrapped.fetch(recordType: recordType, predicate: predicate, sortDescriptors: sortDescriptors)
    }

    func fetchRawRecords(recordType: String) async throws -> [LifecycleRecord] {
        try await wrapped.fetchRawRecords(recordType: recordType)
    }

    func save<T: Encodable & Sendable>(_ records: [T], recordType: String) async throws {
        try await mutate { try await wrapped.save(records, recordType: recordType) }
    }

    func delete(recordIDs: [CKRecord.ID], recordType: String) async throws {
        try await mutate { try await wrapped.delete(recordIDs: recordIDs, recordType: recordType) }
    }

    func saveFromJSON(_ jsonRecords: [Data], recordType: String) async throws {
        try await mutate { try await wrapped.saveFromJSON(jsonRecords, recordType: recordType) }
    }

    func deleteAllData() async throws { throw DataError.permissionDenied }

    private func mutate(_ operation: @Sendable () async throws -> Void) async throws {
        try store.operationBarrier.acquire()
        defer { store.operationBarrier.release() }
        guard sessionIsCurrent(), !(await store.isFrozen) else { throw DataError.lifecycleFrozen }
        try await operation()
    }
}
