import CryptoKit
import Foundation
import SQLite3

public enum WorkoutStoreError: Error {
    case unavailable
    case incompatibleSchema
    case corrupt
    case busy
    case storageFull
}

public struct WorkoutEffectClaim: Codable, Sendable, Equatable, Hashable {
    public let workoutID: String
    public let effectKey: String

    public init(workoutID: String, effectKey: String) {
        self.workoutID = workoutID
        self.effectKey = effectKey
    }
}

public struct WorkoutSessionStoreSnapshot: Codable, Sendable, Equatable {
    public let checkpoints: [WorkoutSessionCheckpoint]
    public let completionClaims: Set<WorkoutEffectClaim>

    public init(
        checkpoints: [WorkoutSessionCheckpoint],
        completionClaims: Set<WorkoutEffectClaim>
    ) {
        self.checkpoints = checkpoints
        self.completionClaims = completionClaims
    }

    public var checkpointIDs: Set<String> {
        Set(checkpoints.map { $0.workout.id })
    }
}

/// Connection lifetime is owned by one actor; SQLite additionally uses its
/// serialized connection mode. Deinitialization only closes the handle.
private final class WorkoutSQLiteConnection: @unchecked Sendable {
    let handle: OpaquePointer
    init(_ handle: OpaquePointer) { self.handle = handle }
    deinit { sqlite3_close_v2(handle) }
}

/// Transactional, account-scoped workout checkpoints and completion claims.
/// Acknowledgement never erases an unacknowledged newer revision.
public actor WorkoutSessionStore: WorkoutSessionStoring {
    private let url: URL?
    private var lifecycleFence: FileLifecycleFence?
    private let operationLock: NSRecursiveLock
    private var preMigrationFence: FileLifecycleFence?
    private var writesFrozen = false
    private var isPurged = false
    private var connection: WorkoutSQLiteConnection?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let beforeOpeningDatabase: (@Sendable () -> Void)?

    /// nil creates a disposable in-memory store, useful for injected clients.
    public init(url: URL? = nil) {
        self.url = url
        let fence = url.map { FileLifecycleFence(dataURL: $0) }
        lifecycleFence = fence
        operationLock = fence?.operationLock ?? NSRecursiveLock()
        beforeOpeningDatabase = nil
    }

    /// Fault-injection seam for a suspended file open; no production callback.
    init(url: URL, beforeOpeningDatabase: @escaping @Sendable () -> Void) {
        self.url = url
        let fence = FileLifecycleFence(dataURL: url)
        lifecycleFence = fence
        operationLock = fence.operationLock
        self.beforeOpeningDatabase = beforeOpeningDatabase
    }

    public static func production(ownerID: String) -> WorkoutSessionStore {
        production(ownerID: ownerID, storageRoot: nil)
    }

    /// Account-scoped production store. When `storageRoot` is non-nil the SQLite
    /// file is placed under that root instead of the default application support
    /// location, so tests can isolate the exact production assembly without
    /// touching the real account directory. Nil preserves default behavior.
    public static func production(ownerID: String, storageRoot: URL?) -> WorkoutSessionStore {
        WorkoutSessionStore(url: workoutURL(ownerID: ownerID, storageRoot: storageRoot))
    }

    public static func reopenForNewSession(ownerID: String) throws {
        try reopenForNewSession(ownerID: ownerID, storageRoot: nil)
    }

    /// Reopens an account's durable fence after a verified, non-deleting
    /// session activation. `storageRoot` mirrors the freeze/recovery seams so
    /// tests exercise the exact production assembly in isolation; nil keeps the
    /// default application-support path.
    public static func reopenForNewSession(ownerID: String, storageRoot: URL?) throws {
        try FileLifecycleFence(dataURL: workoutURL(ownerID: ownerID, storageRoot: storageRoot))
            .reopen()
    }

    static func recoverInterruptedMigrationPreparation(ownerID: String) throws {
        try recoverInterruptedMigrationPreparation(ownerID: ownerID, storageRoot: nil)
    }

    /// Recover a frozen pre-migration fence for `ownerID` under `storageRoot`
    /// (nil uses the default production path). Callable only when no cleanup
    /// receipt and no deletion intent exist; a frozen namespace stays frozen
    /// otherwise.
    static func recoverInterruptedMigrationPreparation(ownerID: String, storageRoot: URL?) throws {
        try FileLifecycleFence(dataURL: workoutURL(ownerID: ownerID, storageRoot: storageRoot))
            .recoverInterruptedMigrationPreparation()
    }

    private static func workoutURL(ownerID: String, storageRoot: URL?) -> URL {
        let owner = SHA256.hash(data: Data(ownerID.utf8)).map { String(format: "%02x", $0) }.joined()
        let root: URL
        if let storageRoot {
            root = storageRoot.appendingPathComponent("WorkoutSessions", isDirectory: true)
        } else {
            root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SundeeFundee/WorkoutSessions", isDirectory: true)
        }
        return root.appendingPathComponent("\(owner).sqlite")
    }

    public func save(_ checkpoint: WorkoutSessionCheckpoint) throws {
        operationLock.lock()
        defer { operationLock.unlock() }
        try checkWrites()
        // A broken existing payload is evidence, not permission to replace it.
        _ = try load(id: checkpoint.workout.id)
        let data = try encoder.encode(checkpoint)
        try execute("INSERT OR REPLACE INTO sessions (id, payload) VALUES (?, ?)",
                    strings: [checkpoint.workout.id], data: data)
    }

    public func load(id: String) throws -> WorkoutSessionCheckpoint? {
        operationLock.lock()
        defer { operationLock.unlock() }
        return try rows("SELECT payload FROM sessions WHERE id = ?", strings: [id]).first
    }

    public func recoverable() throws -> [WorkoutSessionCheckpoint] {
        operationLock.lock()
        defer { operationLock.unlock() }
        return try rows("SELECT payload FROM sessions").filter {
            $0.workout.completedAt == nil || $0.needsSync
        }.sorted { $0.startedAt > $1.startedAt }
    }

    public func acknowledge(id: String, revision: String) throws {
        operationLock.lock()
        defer { operationLock.unlock() }
        try checkWrites()
        // No await within the transaction: another store/connection also
        // cannot replace a newer revision between this read and write.
        try transaction {
            guard var record = try load(id: id), record.revision == revision else { return }
            record.needsSync = false
            try save(record)
        }
    }

    /// Claims are durable BEFORE secondary effects. This guarantees at-most-
    /// once dispatch across retries/relaunch; ambiguous interrupted dispatch
    /// is not automatically repeated (it requires destination reconciliation).
    public func claimEffect(workoutID: String, key: String) throws -> Bool {
        operationLock.lock()
        defer { operationLock.unlock() }
        try checkWrites()
        try execute("INSERT OR IGNORE INTO effects (workout_id, effect_key) VALUES (?, ?)",
                    strings: [workoutID, key])
        return sqlite3_changes(try database()) == 1
    }

    public func clear() throws {
        operationLock.lock()
        defer { operationLock.unlock() }
        try checkWrites()
        try transaction {
            try execute("DELETE FROM sessions")
            try execute("DELETE FROM effects")
        }
        if let url {
            let quarantine = url.appendingPathExtension("quarantined")
            if FileManager.default.fileExists(atPath: quarantine.path) {
                try FileManager.default.removeItem(at: quarantine)
            }
        }
    }

    /// Invalidates all old handles before removing account files. Purge must
    /// also work for a corrupt/future-schema database without decoding it.
    public func purge() throws {
        operationLock.lock()
        defer { operationLock.unlock() }
        try lifecycleFence?.freeze()
        isPurged = true
        connection = nil
        guard let url else { return }
        for fileURL in [
            url,
            url.appendingPathExtension("quarantined"),
            URL(fileURLWithPath: url.path + "-wal"),
            URL(fileURLWithPath: url.path + "-shm"),
            URL(fileURLWithPath: url.path + "-journal")
        ] where FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    public func freezeWrites() throws {
        operationLock.lock()
        defer { operationLock.unlock() }
        if !writesFrozen { preMigrationFence = lifecycleFence }
        try lifecycleFence?.freeze()
        if let url { lifecycleFence = FileLifecycleFence(dataURL: url) }
        writesFrozen = true
    }

    func resumeWritesAfterMigrationFailure() throws {
        operationLock.lock()
        defer { operationLock.unlock() }
        guard !isPurged else { throw DataError.lifecycleFrozen }
        if let previous = preMigrationFence, let frozen = lifecycleFence {
            try previous.restoreAfterMigrationFailure(frozenBy: frozen)
            lifecycleFence = previous
        }
        preMigrationFence = nil
        writesFrozen = false
    }

    private func checkWrites() throws {
        guard !writesFrozen, !isPurged else { throw DataError.lifecycleFrozen }
        try lifecycleFence?.check()
    }

    /// Copy all checkpoints and dispatch claims before clearing the guest.
    /// Repeated imports preserve IDs and never remove destination claims.
    public func copy(to destination: WorkoutSessionStore) async throws {
        let sourceSnapshot = try snapshot()
        try await destination.importRecords(sourceSnapshot)
        try await verifyCopiedRecords(in: destination, expected: sourceSnapshot)
    }

    public func importAndVerify(_ expected: WorkoutSessionStoreSnapshot) throws {
        operationLock.lock()
        defer { operationLock.unlock() }
        try importRecords(expected)
        let actual = try snapshot()
        let actualByID = Dictionary(uniqueKeysWithValues: actual.checkpoints.map { ($0.workout.id, $0) })
        guard expected.checkpoints.allSatisfy({ actualByID[$0.workout.id] == $0 }),
              expected.completionClaims.isSubset(of: actual.completionClaims) else {
            throw WorkoutStoreError.unavailable
        }
    }

    public func snapshot() throws -> WorkoutSessionStoreSnapshot {
        operationLock.lock()
        defer { operationLock.unlock() }
        let checkpoints = try rows("SELECT payload FROM sessions ORDER BY id")
        let prepared = try statement("SELECT workout_id, effect_key FROM effects ORDER BY workout_id, effect_key")
        var claims = Set<WorkoutEffectClaim>()
        var result = sqlite3_step(prepared)
        while result == SQLITE_ROW {
            guard let id = sqlite3_column_text(prepared, 0),
                  let key = sqlite3_column_text(prepared, 1) else {
                sqlite3_finalize(prepared)
                throw WorkoutStoreError.corrupt
            }
            claims.insert(
                WorkoutEffectClaim(
                    workoutID: String(cString: id),
                    effectKey: String(cString: key)
                )
            )
            result = sqlite3_step(prepared)
        }
        sqlite3_finalize(prepared)
        guard result == SQLITE_DONE else { throw WorkoutStoreError.corrupt }
        return WorkoutSessionStoreSnapshot(
            checkpoints: checkpoints.sorted { $0.workout.id < $1.workout.id },
            completionClaims: claims
        )
    }

    public func verifyCopiedRecords(in destination: WorkoutSessionStore) async throws {
        try await verifyCopiedRecords(in: destination, expected: snapshot())
    }

    private func verifyCopiedRecords(
        in destination: WorkoutSessionStore,
        expected: WorkoutSessionStoreSnapshot
    ) async throws {
        let actual = try await destination.snapshot()
        let actualByID = Dictionary(
            uniqueKeysWithValues: actual.checkpoints.map { ($0.workout.id, $0) }
        )
        for expectedCheckpoint in expected.checkpoints {
            guard actualByID[expectedCheckpoint.workout.id] == expectedCheckpoint else {
                throw WorkoutStoreError.unavailable
            }
        }
        guard expected.completionClaims.isSubset(of: actual.completionClaims) else {
            throw WorkoutStoreError.unavailable
        }
    }

    private func importRecords(_ snapshot: WorkoutSessionStoreSnapshot) throws {
        operationLock.lock()
        defer { operationLock.unlock() }
        try transaction {
            for checkpoint in snapshot.checkpoints {
                if let existing = try load(id: checkpoint.workout.id) {
                    guard existing == checkpoint else { throw WorkoutStoreError.unavailable }
                } else {
                    try save(checkpoint)
                }
            }
            for claim in snapshot.completionClaims {
                _ = try claimEffect(
                    workoutID: claim.workoutID,
                    key: claim.effectKey
                )
            }
        }
    }

    private func database() throws -> OpaquePointer {
        guard !isPurged else { throw DataError.lifecycleFrozen }
        try lifecycleFence?.check(readOnly: true)
        if let connection { return connection.handle }
        beforeOpeningDatabase?()
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(url?.path ?? ":memory:", &handle,
                                    SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let handle else {
            if let handle { sqlite3_close_v2(handle) }
            throw WorkoutStoreError.unavailable
        }
        let opened = WorkoutSQLiteConnection(handle)
        sqlite3_busy_timeout(handle, 5_000)
        do {
            func run(_ sql: String) throws {
                let code = sqlite3_exec(handle, sql, nil, nil, nil)
                guard code == SQLITE_OK else { throw Self.error(for: code) }
            }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "PRAGMA user_version", -1, &statement, nil) == SQLITE_OK else {
                throw WorkoutStoreError.corrupt
            }
            let step = sqlite3_step(statement)
            let version = sqlite3_column_int(statement, 0)
            sqlite3_finalize(statement)
            guard step == SQLITE_ROW else { throw WorkoutStoreError.corrupt }
            guard version <= 1 else { throw WorkoutStoreError.incompatibleSchema }
            var integrity: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "PRAGMA quick_check", -1, &integrity, nil) == SQLITE_OK else {
                throw WorkoutStoreError.corrupt
            }
            let integrityStep = sqlite3_step(integrity)
            let integrityText = sqlite3_column_text(integrity, 0).map { String(cString: $0) }
            sqlite3_finalize(integrity)
            guard integrityStep == SQLITE_ROW, integrityText == "ok" else { throw WorkoutStoreError.corrupt }
            try run("PRAGMA synchronous=FULL")
            try run("PRAGMA secure_delete=ON")
            try run("BEGIN IMMEDIATE")
            do {
                try run("CREATE TABLE IF NOT EXISTS sessions (id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL)")
                try run("CREATE TABLE IF NOT EXISTS effects (workout_id TEXT NOT NULL, effect_key TEXT NOT NULL, PRIMARY KEY(workout_id, effect_key))")
                try run("PRAGMA user_version=1")
                try run("COMMIT")
            } catch {
                try? run("ROLLBACK")
                throw error
            }
            if let url {
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                #if os(iOS) || os(watchOS)
                try FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
                #endif
            }
            connection = opened
            return handle
        } catch {
            // Preserve the original file; never interpret it as an empty store.
            // Keep a diagnostic copy, but do not create a replacement database.
            if let storeError = error as? WorkoutStoreError,
               (storeError == .corrupt || storeError == .incompatibleSchema),
               let url, FileManager.default.fileExists(atPath: url.path) {
                let quarantine = url.appendingPathExtension("quarantined")
                if !FileManager.default.fileExists(atPath: quarantine.path) {
                    try? FileManager.default.copyItem(at: url, to: quarantine)
                }
            }
            throw error
        }
    }

    private func statement(_ sql: String, strings: [String] = [], data: Data? = nil) throws -> OpaquePointer {
        let db = try database()
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let prepared else {
            throw Self.error(for: sqlite3_errcode(db))
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, string) in strings.enumerated() {
            guard sqlite3_bind_text(prepared, Int32(index + 1), string, -1, transient) == SQLITE_OK else {
                sqlite3_finalize(prepared)
                throw WorkoutStoreError.unavailable
            }
        }
        if let data {
            let result = data.withUnsafeBytes {
                sqlite3_bind_blob(prepared, Int32(strings.count + 1), $0.baseAddress, Int32(data.count), transient)
            }
            guard result == SQLITE_OK else {
                sqlite3_finalize(prepared)
                throw WorkoutStoreError.unavailable
            }
        }
        return prepared
    }

    private func execute(_ sql: String, strings: [String] = [], data: Data? = nil) throws {
        let prepared = try statement(sql, strings: strings, data: data)
        defer { sqlite3_finalize(prepared) }
        let result = sqlite3_step(prepared)
        guard result == SQLITE_DONE || result == SQLITE_ROW else { throw Self.error(for: result) }
    }

    private func rows(_ sql: String, strings: [String] = []) throws -> [WorkoutSessionCheckpoint] {
        let prepared = try statement(sql, strings: strings)
        defer { sqlite3_finalize(prepared) }
        var records: [WorkoutSessionCheckpoint] = []
        var result = sqlite3_step(prepared)
        while result == SQLITE_ROW {
            guard let bytes = sqlite3_column_blob(prepared, 0) else { throw WorkoutStoreError.corrupt }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(prepared, 0)))
            records.append(try decoder.decode(WorkoutSessionCheckpoint.self, from: data))
            result = sqlite3_step(prepared)
        }
        guard result == SQLITE_DONE else { throw WorkoutStoreError.corrupt }
        return records
    }

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private static func error(for code: Int32) -> WorkoutStoreError {
        switch code & 0xff {
        case SQLITE_CORRUPT, SQLITE_NOTADB: return .corrupt
        case SQLITE_BUSY, SQLITE_LOCKED: return .busy
        case SQLITE_FULL: return .storageFull
        default: return .unavailable
        }
    }
}
