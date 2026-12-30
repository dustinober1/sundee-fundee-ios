import CloudKit
import Foundation
import os.log

private let factoryLogger = Logger(subsystem: "com.sundeefundee.app", category: "DataClient")

private final class DataSessionLease: @unchecked Sendable {
    private let lock = NSLock()
    private var valid = true
    var isValid: Bool { lock.withLock { valid } }
    func invalidate() { lock.withLock { valid = false } }
}

// MARK: - DataClientFactory
//
// Singleton that holds the active data client and immutable owner identity for
// the current session.
// Switch between CloudKitClient (signed-in users) and LocalDataClient (guests)
// with `activate(client:ownerID:)` before account-scoped ViewModels resolve it.
//
// Usage:
//   DataClientFactory.shared.client = LocalDataClient()   // guest sign-in
//   DataClientFactory.shared.client = CloudKitClient(...)  // Apple sign-in / restore

public final class DataClientFactory: @unchecked Sendable {
    public struct Session: Sendable {
        public let ownerID: String
        public let client: any DataClientProtocol
        public let generation: UInt64

        public init(
            ownerID: String,
            client: any DataClientProtocol,
            generation: UInt64 = 0
        ) {
            self.ownerID = ownerID
            self.client = client
            self.generation = generation
        }
    }

    // MARK: - Shared Instance

    public static let shared = DataClientFactory()

    private let lock = NSLock()
    // No property-level default: defaults evaluate at the start of *every*
    // init, and constructing a live CKContainer traps under the macOS CI
    // sandbox. The CloudKit boot client belongs to `init()` alone; the test
    // initializer injects a stand-in before any CloudKit type is touched.
    private var _client: any DataClientProtocol
    private var _ownerID = "signed-out"
    private var _generation: UInt64 = 0
    private var lease = DataSessionLease()

    /// Shared for the factory's lifetime rather than one per `activate()` call,
    /// so switching accounts doesn't spin up a new `NWPathMonitor` each time.
    private let networkMonitor = NetworkMonitor()

    /// The active data client. Thread-safe read/write.
    public var client: any DataClientProtocol {
        get { lock.withLock { _client } }
        set {
            let wrapped = install(client: newValue, ownerID: lock.withLock { _ownerID })
            factoryLogger.info("🔀 DataClient switched to: \(String(describing: type(of: newValue)))")
            attachDiagnostics(wrapped)
        }
    }

    /// A single lock-protected snapshot prevents pairing one account's client
    /// with another account's local cache during a concurrent session switch.
    public var session: Session {
        lock.withLock {
            Session(
                ownerID: _ownerID,
                client: _client,
                generation: _generation
            )
        }
    }

    public var ownerID: String {
        lock.withLock { _ownerID }
    }

    public func activate(client: any DataClientProtocol, ownerID: String) {
        let wrapped = install(client: client, ownerID: ownerID)
        factoryLogger.info(
            "🔀 DataClient session switched to owner namespace: \(ownerID, privacy: .private(mask: .hash))"
        )
        attachDiagnostics(wrapped)
    }

    /// Installs an account session with replay disabled before the queue's
    /// connectivity listener can run. Used when resuming interrupted deletion.
    public func activateFrozen(client: any DataClientProtocol, ownerID: String) {
        let wrapped = install(client: client, ownerID: ownerID, initiallyFrozen: true)
        attachDiagnostics(wrapped)
    }

    /// The one path through which `_client`/`_ownerID`/`_generation` change.
    /// Returns the wrapped client so callers act on the value they just
    /// installed rather than re-reading `_client` outside the lock — that
    /// unlocked re-read was a data race this class's `@unchecked Sendable`
    /// conformity hides from the compiler.
    private func install(
        client: any DataClientProtocol,
        ownerID: String,
        initiallyFrozen: Bool = false
    ) -> any DataClientProtocol {
        return lock.withLock {
            lease.invalidate()
            let nextLease = DataSessionLease()
            let wrapped = Self.wrapForSync(
                client,
                ownerID: ownerID,
                monitor: networkMonitor,
                initiallyFrozen: initiallyFrozen,
                sessionIsCurrent: { nextLease.isValid }
            )
            lease = nextLease
            _client = wrapped
            _ownerID = ownerID
            _generation &+= 1
            return wrapped
        }
    }

    private func attachDiagnostics(_ wrapped: any DataClientProtocol) {
        let queue = wrapped as? SyncQueue
        Task { @MainActor in
            SyncQueueDiagnosticsService.shared.attach(queue)
        }
    }

    // MARK: - Sync Queue Wrapping

    /// Wraps a freshly-activated client so CloudKit writes survive being
    /// offline. Everything except `LocalDataClient` (guest mode) is wrapped —
    /// guest mode never throws a network error, so queuing it would be a
    /// no-op. Checking what to exclude rather than what to include means a
    /// future non-CloudKit, non-local client defaults to being wrapped
    /// instead of silently bypassing the offline queue.
    ///
    /// Each `ownerID` gets its own on-device storage (an arbitrary
    /// `UserDefaults` suite name, not a real App Group — no entitlement
    /// needed). Without this, every account would share one pending-mutation
    /// store: if Account A queued a write offline and then Account B signed
    /// in on the same device before reconnecting, Account B's queue would
    /// replay Account A's write into Account B's CloudKit data on the next
    /// successful flush. Namespacing by owner makes that impossible by
    /// construction rather than by detecting and clearing on account switch,
    /// which would require `activate` to become async.
    static func wrapForSync(
        _ client: any DataClientProtocol,
        ownerID: String,
        monitor: NetworkMonitor,
        initiallyFrozen: Bool = false,
        sessionIsCurrent: @escaping @Sendable () -> Bool = { true }
    ) -> any DataClientProtocol {
        guard !(client is LocalDataClient) else { return client }
        let suiteName = syncQueueSuiteName(for: ownerID)
        let store = SyncQueueStore(
            userDefaults: UserDefaults(suiteName: suiteName) ?? .standard,
            initiallyFrozen: initiallyFrozen
        )
        return SyncQueue(wrapping: client, store: store, monitor: monitor,
                         sessionIsCurrent: sessionIsCurrent)
    }

    public static func freezeAndPurgeQueue(ownerID: String) async {
        let suiteName = syncQueueSuiteName(for: ownerID)
        let store = SyncQueueStore(userDefaults: UserDefaults(suiteName: suiteName) ?? .standard)
        await store.freezeAndPurge()
    }

    /// Freezes the live queue instance when available, then persists the same
    /// barrier in the owner's queue suite. The live instance must be stopped
    /// too; freezing only a newly constructed store would leave it replaying.
    public static func freezeAndPurgeQueue(
        client: any DataClientProtocol,
        ownerID: String
    ) async {
        if let queue = client as? SyncQueue {
            await queue.freezeAndPurge()
        } else {
            await freezeAndPurgeQueue(ownerID: ownerID)
        }
    }

    public static func unfreezeQueueForNewAuthenticatedSession(ownerID: String) async {
        let suiteName = syncQueueSuiteName(for: ownerID)
        let store = SyncQueueStore(userDefaults: UserDefaults(suiteName: suiteName) ?? .standard)
        await store.unfreezeForNewAuthenticatedSession()
    }

    /// The app's iCloud container, declared once so the private boot client
    /// and the public-database social client can never drift apart.
    static let cloudContainerIdentifier = "iCloud.com.sundeefundee.app"

    /// CloudKit client scoped to the PUBLIC database for social-challenge
    /// records (invites, participants, reactions) — data signed-out users
    /// must be able to read. `SocialChallengeService` takes this as an
    /// injected `DataClientProtocol` so DomainLayer never imports CloudKit.
    public static func publicChallengeClient(forLifecycleCleanup: Bool = false) -> any DataClientProtocol {
        let client = CloudKitClient(
            containerIdentifier: cloudContainerIdentifier,
            databaseScope: .public
        )
        // Cleanup intentionally bypasses ordinary writes AFTER the owner's
        // shared private/public drain has settled.
        if forLifecycleCleanup { return client }
        let factory = shared
        let (owner, lease) = factory.lock.withLock { (factory._ownerID, factory.lease) }
        let store = SyncQueueStore(userDefaults: UserDefaults(suiteName: syncQueueSuiteName(for: owner)) ?? .standard)
        return AccountScopedPublicClient(wrapped: client, store: store, sessionIsCurrent: {
            lease.isValid && owner != "signed-out" && owner != "guest_local"
        })
    }

    /// Separated from `wrapForSync` as its own function so tests can verify
    /// the isolation-by-owner naming scheme directly, without needing a real
    /// `CloudKitClient` round trip to observe it.
    static func syncQueueSuiteName(for ownerID: String) -> String {
        "com.sundeefundee.syncqueue.\(ownerID)"
    }

    // MARK: - Initialization

    private init() {
        _client = CloudKitClient(containerIdentifier: Self.cloudContainerIdentifier)
    }

    /// Non-singleton initializer for tests. Production code uses `shared`,
    /// which boots with a live CloudKit client — constructing a real
    /// CKContainer traps in the macOS CI sandbox, so tests must inject a
    /// stand-in client explicitly.
    init(client: any DataClientProtocol, ownerID: String = "test-owner") {
        _client = client
        _ownerID = ownerID
    }
}
