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
    private var connection: WorkoutSQLiteConnection?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// nil creates a disposable in-memory store, useful for injected clients.
    public init(url: URL? = nil) {
        self.url = url
    }

    public static func production(ownerID: String) -> WorkoutSessionStore {
        let owner = SHA256.hash(data: Data(ownerID.utf8)).map { String(format: "%02x", $0) }.joined()
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SundeeFundee/WorkoutSessions", isDirectory: true)
        return WorkoutSessionStore(url: root.appendingPathComponent("\(owner).sqlite"))
    }

    public func save(_ checkpoint: WorkoutSessionCheckpoint) throws {
        // A broken existing payload is evidence, not permission to replace it.
        _ = try load(id: checkpoint.workout.id)
        let data = try encoder.encode(checkpoint)
        try execute("INSERT OR REPLACE INTO sessions (id, payload) VALUES (?, ?)",
                    strings: [checkpoint.workout.id], data: data)
    }

    public func load(id: String) throws -> WorkoutSessionCheckpoint? {
        try rows("SELECT payload FROM sessions WHERE id = ?", strings: [id]).first
    }

    public func recoverable() throws -> [WorkoutSessionCheckpoint] {
        try rows("SELECT payload FROM sessions").filter {
            $0.workout.completedAt == nil || $0.needsSync
        }.sorted { $0.startedAt > $1.startedAt }
    }

    public func acknowledge(id: String, revision: String) throws {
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
        try execute("INSERT OR IGNORE INTO effects (workout_id, effect_key) VALUES (?, ?)",
                    strings: [workoutID, key])
        return sqlite3_changes(try database()) == 1
    }

    public func clear() throws {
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

    /// Copy all checkpoints and dispatch claims before clearing the guest.
    /// Repeated imports preserve IDs and never remove destination claims.
    public func copy(to destination: WorkoutSessionStore) async throws {
        let checkpoints = try rows("SELECT payload FROM sessions")
        let prepared = try statement("SELECT workout_id, effect_key FROM effects")
        var effects: [(String, String)] = []
        var result = sqlite3_step(prepared)
        while result == SQLITE_ROW {
            guard let id = sqlite3_column_text(prepared, 0),
                  let key = sqlite3_column_text(prepared, 1) else {
                sqlite3_finalize(prepared)
                throw WorkoutStoreError.corrupt
            }
            effects.append((String(cString: id), String(cString: key)))
            result = sqlite3_step(prepared)
        }
        sqlite3_finalize(prepared)
        guard result == SQLITE_DONE else { throw WorkoutStoreError.corrupt }
        try await destination.importRecords(checkpoints, effects: effects)
    }

    private func importRecords(_ checkpoints: [WorkoutSessionCheckpoint], effects: [(String, String)]) throws {
        try transaction {
            for checkpoint in checkpoints {
                if let existing = try load(id: checkpoint.workout.id) {
                    guard existing.workout == checkpoint.workout else { throw WorkoutStoreError.unavailable }
                } else {
                    try save(checkpoint)
                }
            }
            for (id, key) in effects {
                _ = try claimEffect(workoutID: id, key: key)
            }
        }
    }

    private func database() throws -> OpaquePointer {
        if let connection { return connection.handle }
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
