import CloudKit
import Foundation

/// Deletes every record of the given types, then queries again to confirm that
/// nothing new is left. Repeating an interrupted run is safe.
struct PrivateRecordEraser: Sendable {
    /// CloudKit rejects operations with more than 400 records.
    static let batchSize = 200
    static let maximumPasses = 5
    private static let concurrentTypes = 4

    let recordTypes: [String]
    /// Returns the IDs of all stored records, or none if the type doesn't exist.
    let recordIDs: @Sendable (_ recordType: String) async throws -> [CKRecord.ID]
    /// Throws unless every given record is gone afterwards.
    let delete: @Sendable (_ recordIDs: [CKRecord.ID]) async throws -> Void

    func eraseAll() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            var remaining = recordTypes.makeIterator()
            for _ in 0..<Self.concurrentTypes {
                guard let recordType = remaining.next() else { break }
                group.addTask { try await erase(recordType) }
            }
            while try await group.next() != nil {
                guard let recordType = remaining.next() else { continue }
                group.addTask { try await erase(recordType) }
            }
        }
    }

    private func erase(_ recordType: String) async throws {
        var deleted: Set<CKRecord.ID> = []
        for _ in 0..<Self.maximumPasses {
            // Queries can briefly keep listing records that are already deleted.
            let found = try await recordIDs(recordType).filter { !deleted.contains($0) }
            guard !found.isEmpty else { return }

            for start in stride(from: 0, to: found.count, by: Self.batchSize) {
                let batch = Array(found[start..<min(start + Self.batchSize, found.count)])
                try await delete(batch)
                deleted.formUnion(batch)
            }
        }
        throw DataError.invalidData(
            description: "Private data cleanup could not be verified for \(recordType)."
        )
    }
}
