import Foundation

/// Process-wide drain shared by every queue actor for the same persisted scope.
/// The durable store freeze handles relaunch; this gate settles operations that
/// were already dispatched by another retained actor before remote deletion.
final class OwnerMutationBarrier: @unchecked Sendable {
    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var registry: [String: OwnerMutationBarrier] = [:]

    static func shared(defaults: UserDefaults, initiallyFrozen: Bool) -> OwnerMutationBarrier {
        registryLock.withLock {
            let key = "sync_queue_barrier_scope"
            let scope = defaults.string(forKey: key) ?? UUID().uuidString
            defaults.set(scope, forKey: key)
            if let existing = registry[scope] { return existing }
            let barrier = OwnerMutationBarrier(frozen: initiallyFrozen)
            registry[scope] = barrier
            return barrier
        }
    }

    private let lock = NSLock()
    private var frozen: Bool
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(frozen: Bool = false) { self.frozen = frozen }
    var isFrozen: Bool { lock.withLock { frozen } }

    func acquire() throws {
        try lock.withLock {
            guard !frozen else { throw SyncQueueError.lifecycleFrozen }
            active += 1
        }
    }

    func release() {
        let completed: [CheckedContinuation<Void, Never>] = lock.withLock {
            active -= 1
            guard active == 0 else { return [] }
            let completed = waiters
            waiters.removeAll()
            return completed
        }
        for waiter in completed { waiter.resume() }
    }

    func freezeAndDrain() async {
        await withCheckedContinuation { continuation in
            let drained = lock.withLock {
                frozen = true
                guard active > 0 else { return true }
                waiters.append(continuation)
                return false
            }
            if drained { continuation.resume() }
        }
    }

    func reopen() {
        lock.withLock { frozen = false }
    }
}
