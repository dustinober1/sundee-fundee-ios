import CloudKit
import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

/// Performs the data portion of account deletion. Auth credentials are
/// deliberately owned by `AuthViewModel` and removed only after this succeeds.
public struct AccountDeletionCoordinator: Sendable {
    private let ownerID: String
    private let accountClient: any DataClientProtocol
    private let publicClient: any DataClientProtocol
    private let clearLocalState: @Sendable () async throws -> Void
    private let freezeLocalState: @Sendable () async throws -> Void
    private let includePublicRecords: Bool

    public init(
        ownerID: String,
        accountClient: any DataClientProtocol,
        publicClient: any DataClientProtocol,
        includePublicRecords: Bool = true,
        clearLocalState: @escaping @Sendable () async throws -> Void = {},
        freezeLocalState: @escaping @Sendable () async throws -> Void = {}
    ) {
        self.ownerID = ownerID
        self.accountClient = accountClient
        self.publicClient = publicClient
        self.includePublicRecords = includePublicRecords
        self.clearLocalState = clearLocalState
        self.freezeLocalState = freezeLocalState
    }

    /// Freezes all write paths, deletes private and owner-scoped public data,
    /// then removes local sidecars and shared snapshots. Every remote step is
    /// repeatable so an interrupted deletion can resume safely.
    public func deleteData() async throws {
        guard !ownerID.isEmpty, ownerID != "signed-out" else {
            throw DataError.invalidData(description: "Account deletion has no active owner.")
        }
        SharedSnapshotStore.freezeAccountSnapshots()
        if let writeController = accountClient as? any LifecycleWriteControlling {
            await writeController.freezeWritesForLifecycle()
        }
        await DataClientFactory.freezeAndPurgeQueue(
            client: accountClient,
            ownerID: ownerID
        )
        try await freezeLocalState()

        try await accountClient.deleteAllData()
        if includePublicRecords { try await deletePublicRecordsOwnedByAccount() }
        try await clearLocalState()

        await MainActor.run {
            SharedSnapshotStore.clear()
        }
        #if canImport(ActivityKit) && os(iOS)
        await LiveWorkoutActivityManager.endAllImmediately()
        #endif
    }

    private func deletePublicRecordsOwnedByAccount() async throws {
        guard !ownerID.isEmpty else {
            throw DataError.invalidData(description: "Account deletion has no owner ID.")
        }

        for descriptor in RecordLifecycleRegistry.publicOwnerDeletionDescriptors {
            guard case .publicRecordsOwnedBy(let field) = descriptor.deletionPolicy else {
                continue
            }
            let records = try await publicClient.fetchRawRecords(
                recordType: descriptor.cloudKitRecordType
            )
            let ownedIDs = records.compactMap { record -> CKRecord.ID? in
                guard case .string(let recordOwner)? = record.fields[field],
                      recordOwner == ownerID else {
                    return nil
                }
                return CKRecord.ID(recordName: record.id)
            }
            if !ownedIDs.isEmpty {
                try await publicClient.delete(
                    recordIDs: ownedIDs,
                    recordType: descriptor.cloudKitRecordType
                )
            }

            let remaining = try await publicClient.fetchRawRecords(
                recordType: descriptor.cloudKitRecordType
            )
            let stillOwned = remaining.contains { record in
                guard case .string(let recordOwner)? = record.fields[field] else {
                    return false
                }
                return recordOwner == ownerID
            }
            guard !stillOwned else {
                throw DataError.invalidData(
                    description: "Owner-scoped cleanup could not be verified for "
                        + "\(descriptor.cloudKitRecordType)."
                )
            }
        }
    }
}
