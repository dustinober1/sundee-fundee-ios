import CloudKit
import Foundation
import os.log

private let localLogger = Logger(subsystem: "com.sundeefundee.app", category: "LocalData")

// MARK: - LocalDataClient
//
// UserDefaults-backed persistent data client for guest users.
// Implements the same DataClientProtocol as CloudKitClient so all ViewModels
// work without modification. Data survives app restarts but stays on-device only.

public actor LocalDataClient: @preconcurrency DataClientProtocol, PersistedRecordTypeListing, LifecycleWriteControlling, GuestMigrationJournalStoring {
    // MARK: - Properties

    private let userDefaults: UserDefaults
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let keyPrefix = "local_data_"
    private let lifecycleFreezeKey = "guest_local_data_lifecycle_frozen"
    private let lifecycleGenerationKey = "guest_local_data_lifecycle_generation"
    private let migrationReceiptKey = "guest_migration_cleanup_receipt"
    private let lifecycleGeneration: String
    private var isLifecycleFrozen: Bool

    // MARK: - Initialization

    public init(userDefaults: UserDefaults = .standard, newLifecycle: Bool = false) {
        self.userDefaults = userDefaults
        if newLifecycle {
            userDefaults.set(UUID().uuidString, forKey: lifecycleGenerationKey)
            userDefaults.removeObject(forKey: lifecycleFreezeKey)
            userDefaults.removeObject(forKey: migrationReceiptKey)
        }
        self.lifecycleGeneration = userDefaults.string(forKey: lifecycleGenerationKey) ?? ""
        self.encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.isLifecycleFrozen = userDefaults.bool(forKey: lifecycleFreezeKey)
    }

    // MARK: - DataClientProtocol

    public func fetch<T>(
        recordType: String,
        predicate: NSPredicate,
        sortDescriptors: [NSSortDescriptor]?
    ) async throws -> [T] where T: Decodable & Sendable {
        let records = load(recordType: recordType)
        let filtered = records.filter { predicate.evaluate(with: $0 as NSDictionary) }

        let sorted: [[String: Any]]
        if let descriptors = sortDescriptors, !descriptors.isEmpty {
            sorted = (filtered as NSArray).sortedArray(using: descriptors) as? [[String: Any]] ?? filtered
        } else {
            sorted = filtered
        }

        var decoded: [T] = []
        for record in sorted {
            do {
                let jsonData = try JSONSerialization.data(withJSONObject: record)
                decoded.append(try decoder.decode(T.self, from: jsonData))
            } catch {
                let id = record["id"] as? String ?? "unknown"
                localLogger.error("⚠️ DECODE \(recordType)/\(id): \(error.localizedDescription)")
                await MainActor.run {
                    DiagnosticsService.shared.recordDecodeFailure(
                        recordType: recordType,
                        recordID: id,
                        error: error
                    )
                }
            }
        }
        return decoded
    }

    public func save<T>(
        _ records: [T],
        recordType: String
    ) async throws where T: Encodable & Sendable {
        try checkWritesAllowed()
        guard !records.isEmpty else { return }

        var existing = load(recordType: recordType)

        for record in records {
            let jsonData = try encoder.encode(record)
            guard var jsonDict = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
                throw DataError.invalidData(description: "Failed to serialize record")
            }

            if jsonDict["id"] == nil {
                jsonDict["id"] = UUID().uuidString
            }

            if let id = jsonDict["id"] as? String,
               let idx = existing.firstIndex(where: { $0["id"] as? String == id }) {
                existing[idx] = jsonDict
            } else {
                existing.append(jsonDict)
            }
        }

        persist(existing, recordType: recordType)
    }

    public func delete(
        recordIDs: [CKRecord.ID],
        recordType: String
    ) async throws {
        try checkWritesAllowed()
        let idsToDelete = Set(recordIDs.map { $0.recordName })
        var existing = load(recordType: recordType)
        existing.removeAll { record in
            guard let id = record["id"] as? String else { return false }
            return idsToDelete.contains(id)
        }
        persist(existing, recordType: recordType)
    }

    public func deleteAllData() async throws {
        clearAll()
        userDefaults.removeObject(forKey: migrationReceiptKey)
    }

    public func migrationCleanupReceipt() async throws -> GuestMigrationCleanupReceipt? {
        guard userDefaults.object(forKey: migrationReceiptKey) != nil else { return nil }
        guard let data = userDefaults.data(forKey: migrationReceiptKey) else {
            throw DataError.invalidData(description: "Unreadable migration cleanup receipt.")
        }
        return try decoder.decode(GuestMigrationCleanupReceipt.self, from: data)
    }

    public func saveMigrationCleanupReceipt(_ receipt: GuestMigrationCleanupReceipt) async throws {
        let data = try encoder.encode(receipt)
        userDefaults.set(data, forKey: migrationReceiptKey)
        guard userDefaults.data(forKey: migrationReceiptKey) == data else {
            throw DataError.invalidData(description: "Migration cleanup receipt could not be persisted.")
        }
    }

    public func clearMigratedRecords() async throws { clearAll() }

    public func discardMigrationCleanupReceipt(destinationID: String) async throws {
        guard let receipt = try await migrationCleanupReceipt(),
              receipt.destinationID == destinationID else { return }
        userDefaults.removeObject(forKey: migrationReceiptKey)
    }

    public func persistedRecordTypeNames() async -> Set<String> {
        Set(
            userDefaults.dictionaryRepresentation().keys
                .filter { $0.hasPrefix(keyPrefix) }
                .map { String($0.dropFirst(keyPrefix.count)) }
        )
    }

    public func freezeWritesForLifecycle() async {
        isLifecycleFrozen = true
        userDefaults.set(true, forKey: lifecycleFreezeKey)
    }

    public func resumeWritesAfterLifecycleFailure() async {
        isLifecycleFrozen = false
        userDefaults.removeObject(forKey: lifecycleFreezeKey)
    }

    private func checkWritesAllowed() throws {
        guard !isLifecycleFrozen,
              !userDefaults.bool(forKey: lifecycleFreezeKey),
              lifecycleGeneration == (userDefaults.string(forKey: lifecycleGenerationKey) ?? "") else {
            throw DataError.lifecycleFrozen
        }
    }

    /// Unlike ordinary UI reads, lifecycle reads must fail closed on any
    /// unreadable category or record. Skipping it could authorize source loss.
    public func fetchRawRecords(recordType: String) async throws -> [LifecycleRecord] {
        let key = storageKey(for: recordType)
        guard userDefaults.object(forKey: key) != nil else { return [] }
        guard let data = userDefaults.data(forKey: key) else {
            throw DataError.invalidData(description: "Unreadable guest category: \(recordType)")
        }
        return try decoder.decode([LifecycleRecord].self, from: data)
    }

    // MARK: - Helpers

    /// Removes all locally stored data — call when a guest signs out.
    private func clearAll() {
        userDefaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(keyPrefix) }
            .forEach { userDefaults.removeObject(forKey: $0) }
    }

    // MARK: - Private

    private func storageKey(for recordType: String) -> String {
        "\(keyPrefix)\(recordType)"
    }

    private func load(recordType: String) -> [[String: Any]] {
        guard let data = userDefaults.data(forKey: storageKey(for: recordType)),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return array
    }

    public func saveFromJSON(
        _ jsonRecords: [Data],
        recordType: String
    ) async throws {
        try checkWritesAllowed()
        guard !jsonRecords.isEmpty else { return }
        // For local client, parse each JSON record and a dictionary and save
        for jsonData in jsonRecords {
            guard var dict = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
                throw DataError.invalidData(description: "Failed to parse JSON record for local save")
            }
            var existing = load(recordType: recordType)

            if dict["id"] == nil {
                dict["id"] = UUID().uuidString
            }

            if let id = dict["id"] as? String,
               let idx = existing.firstIndex(where: { $0["id"] as? String == id }) {
                existing[idx] = dict
            } else {
                existing.append(dict)
            }

            persist(existing, recordType: recordType)
        }
    }

    private func persist(_ records: [[String: Any]], recordType: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: records) else { return }
        userDefaults.set(data, forKey: storageKey(for: recordType))
    }
}
