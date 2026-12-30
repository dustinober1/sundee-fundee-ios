import Foundation
import os.log
import SwiftUI

private let authLogger = Logger(subsystem: "com.sundeefundee.app", category: "AppleAuth")

protocol AuthSessionStoring: Sendable {
    func read(key: String) -> String?

    @discardableResult
    func save(key: String, value: String) -> Bool

    @discardableResult
    func delete(key: String) -> Bool
}

private struct KeychainAuthSessionStore: AuthSessionStoring {
    func read(key: String) -> String? {
        KeychainHelper.read(key: key)
    }

    func save(key: String, value: String) -> Bool {
        KeychainHelper.save(key: key, value: value)
    }

    func delete(key: String) -> Bool {
        KeychainHelper.delete(key: key)
    }
}

protocol AuthDataSessionManaging: Sendable {
    var session: DataClientFactory.Session { get }
    func activate(client: any DataClientProtocol, ownerID: String)
    func activateFrozen(client: any DataClientProtocol, ownerID: String)
}

extension AuthDataSessionManaging {
    func activateFrozen(client: any DataClientProtocol, ownerID: String) {
        activate(client: client, ownerID: ownerID)
    }
}

extension DataClientFactory: AuthDataSessionManaging {}

private enum PendingGuestMigrationPhase: String, Codable, Sendable {
    case migrating
    case deleting
    case dataDeleted
}

private struct PendingGuestMigration: Codable, Sendable {
    let sourceOwnerID: String
    let destinationUserID: String
    let email: String?
    let givenName: String?
    let familyName: String?
    let dateCreated: Date
    let phase: PendingGuestMigrationPhase

    init(
        sourceOwnerID: String,
        destinationUserID: String,
        email: String?,
        givenName: String?,
        familyName: String?,
        dateCreated: Date,
        phase: PendingGuestMigrationPhase = .migrating
    ) {
        self.sourceOwnerID = sourceOwnerID
        self.destinationUserID = destinationUserID
        self.email = email
        self.givenName = givenName
        self.familyName = familyName
        self.dateCreated = dateCreated
        self.phase = phase
    }

    private enum CodingKeys: String, CodingKey {
        case sourceOwnerID
        case destinationUserID
        case email
        case givenName
        case familyName
        case dateCreated
        case phase
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sourceOwnerID = try container.decode(String.self, forKey: .sourceOwnerID)
        destinationUserID = try container.decode(
            String.self,
            forKey: .destinationUserID
        )
        email = try container.decodeIfPresent(String.self, forKey: .email)
        givenName = try container.decodeIfPresent(String.self, forKey: .givenName)
        familyName = try container.decodeIfPresent(String.self, forKey: .familyName)
        dateCreated = try container.decode(Date.self, forKey: .dateCreated)
        phase = try container.decodeIfPresent(
            PendingGuestMigrationPhase.self,
            forKey: .phase
        ) ?? .migrating
    }

    func transitioning(
        to phase: PendingGuestMigrationPhase
    ) -> PendingGuestMigration {
        PendingGuestMigration(
            sourceOwnerID: sourceOwnerID,
            destinationUserID: destinationUserID,
            email: email,
            givenName: givenName,
            familyName: familyName,
            dateCreated: dateCreated,
            phase: phase
        )
    }
}

private enum PendingAccountDeletionPhase: String, Codable, Sendable {
    case deletingData
    case dataDeleted
}

private struct PendingAccountDeletion: Codable, Sendable {
    let ownerID: String
    let isGuest: Bool
    let dateCreated: Date
    let phase: PendingAccountDeletionPhase

    init(
        ownerID: String,
        isGuest: Bool,
        dateCreated: Date = Date(),
        phase: PendingAccountDeletionPhase = .deletingData
    ) {
        self.ownerID = ownerID
        self.isGuest = isGuest
        self.dateCreated = dateCreated
        self.phase = phase
    }

    func transitioning(to phase: PendingAccountDeletionPhase) -> Self {
        Self(
            ownerID: ownerID,
            isGuest: isGuest,
            dateCreated: dateCreated,
            phase: phase
        )
    }
}

private enum AuthLifecycleError: Error {
    case pendingMigrationCouldNotBeSaved
    case authenticatedSessionCouldNotBeSaved
    case pendingMigrationCouldNotBeCleared
    case pendingAccountDidNotMatch
    case pendingDeletionCouldNotBeSaved
    case pendingDeletionCouldNotBeCleared
    case credentialsCouldNotBeCleared
}

/// What to tell the user once their account and data are gone.
public enum AccountDeletionNotice: Sendable, Equatable {
    case completed
    /// Apple still lists the app under Sign in with Apple. Only the user can
    /// remove it, because revocation needs a server-held signing key.
    case completedRemoveAppleAccess

    public var message: String {
        switch self {
        case .completed:
            "Your account and app data were deleted."
        case .completedRemoveAppleAccess:
            "Your account and app data were deleted. To remove Sundee Fundee from your Apple Account too, "
                + "open Settings, tap your name, then Sign in with Apple. "
                + "Choose Sundee Fundee and stop using it."
        }
    }
}

typealias GuestMigrationOperation = @Sendable (
    _ source: any DataClientProtocol,
    _ destination: any DataClientProtocol,
    _ sourceOwnerID: String,
    _ destinationOwnerID: String,
    _ progress: @escaping @Sendable (GuestMigrationStage) async -> Void
) async throws -> GuestMigrationResult

// MARK: - AuthViewModel
//
// View model for authentication operations.
// Manages Sign in with Apple flow and authentication state.

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
@MainActor
public class AuthViewModel: ObservableObject {
    // MARK: - Published Properties

    @Published public var isAuthenticated: Bool = false
    @Published public var isLoading: Bool = false
    @Published public var errorMessage: String?
    @Published public var userID: String?
    @Published public var userEmail: String?
    @Published public var userName: String?
    @Published public var needsOnboarding: Bool = false
    @Published public var needsFeatureTour: Bool = false
    @Published public var isGuest: Bool = false
    @Published public private(set) var accountDeletionNotice: AccountDeletionNotice?
    @Published public private(set) var guestMigrationResult: GuestMigrationResult?
    @Published public private(set) var guestMigrationStage: GuestMigrationStage?
    @Published public private(set) var guestMigrationFailure: GuestMigrationFailure?
    public var canRetryGuestMigration: Bool {
        loadPendingGuestMigration()?.phase == .migrating && !isLoading
    }

    public nonisolated static let guestUserID = "guest_local"
    nonisolated static let pendingGuestMigrationKey = "guest_migration_pending"
    nonisolated static let pendingAccountDeletionKey = "account_deletion_pending"
    nonisolated static let profileOwnerKey = "auth_profile_owner"

    // MARK: - Dependencies

    private let authClient: AppleAuthClientProtocol
    private let sessionStore: any AuthSessionStoring
    private let sessionManager: any AuthDataSessionManaging
    private let destinationClientFactory: @Sendable () -> any DataClientProtocol
    private let publicClientFactory: @Sendable () -> any DataClientProtocol
    private let localClientFactory: @Sendable () -> any DataClientProtocol
    private let newGuestClientFactory: (@Sendable () -> any DataClientProtocol)?
    private let guestMigration: GuestMigrationOperation
    private let presenceCleanup: @Sendable (String) async throws -> Void
    private let localFreeze: @Sendable (String) async throws -> Void
    private let localReopen: @Sendable (String) async throws -> Void
    private let legacyPresenceMigration: @Sendable (String) async throws -> Void

    // MARK: - Initialization

    public convenience init(
        authClient: AppleAuthClientProtocol = AppleAuthClient(),
        dataClient: DataClientProtocol = DataClientFactory.shared.client,
        migrationStorageRoot: URL? = nil
    ) {
        _ = dataClient
        self.init(
            authClient: authClient,
            sessionStore: KeychainAuthSessionStore(),
            sessionManager: DataClientFactory.shared,
            destinationClientFactory: {
                CloudKitClient(containerIdentifier: "iCloud.com.sundeefundee.app")
            },
            publicClientFactory: {
                DataClientFactory.publicChallengeClient(forLifecycleCleanup: true)
            },
            localClientFactory: { LocalDataClient() },
            newGuestClientFactory: { LocalDataClient(newLifecycle: true) },
            guestMigration: { source, destination, sourceOwnerID, destinationOwnerID, progress in
                try await Self.defaultGuestMigration(
                    source: source,
                    destination: destination,
                    sourceOwnerID: sourceOwnerID,
                    destinationOwnerID: destinationOwnerID,
                    progress: progress,
                    storageRoot: migrationStorageRoot
                )
            },
            presenceCleanup: Self.defaultPresenceCleanup,
            localFreeze: { ownerID in
                try await Self.defaultLocalFreeze(ownerID: ownerID)
            },
            localReopen: { ownerID in
                try await Self.defaultLocalReopen(ownerID: ownerID)
            },
            legacyPresenceMigration: { ownerID in
                try await Self.migrateLegacyPresenceIfNeeded(
                    to: PresenceLocalStore(ownerID: ownerID),
                    ownerID: ownerID,
                    storageRoot: migrationStorageRoot
                )
            },
            restoreSessionOnInit: true
        )
    }

    init(
        authClient: any AppleAuthClientProtocol,
        sessionStore: any AuthSessionStoring,
        sessionManager: any AuthDataSessionManaging,
        destinationClientFactory: @escaping @Sendable () -> any DataClientProtocol,
        publicClientFactory: @escaping @Sendable () -> any DataClientProtocol = {
            DataClientFactory.publicChallengeClient(forLifecycleCleanup: true)
        },
        localClientFactory: @escaping @Sendable () -> any DataClientProtocol,
        newGuestClientFactory: (@Sendable () -> any DataClientProtocol)? = nil,
        guestMigration: @escaping GuestMigrationOperation,
        presenceCleanup: @escaping @Sendable (String) async throws -> Void,
        localFreeze: @escaping @Sendable (String) async throws -> Void = { _ in },
        localReopen: @escaping @Sendable (String) async throws -> Void = { _ in },
        legacyPresenceMigration: @escaping @Sendable (String) async throws -> Void = { _ in },
        restoreSessionOnInit: Bool
    ) {
        self.authClient = authClient
        self.sessionStore = sessionStore
        self.sessionManager = sessionManager
        self.destinationClientFactory = destinationClientFactory
        self.publicClientFactory = publicClientFactory
        self.localClientFactory = localClientFactory
        self.newGuestClientFactory = newGuestClientFactory
        self.guestMigration = guestMigration
        self.presenceCleanup = presenceCleanup
        self.localFreeze = localFreeze
        self.localReopen = localReopen
        self.legacyPresenceMigration = legacyPresenceMigration

        if restoreSessionOnInit {
            Task { [weak self] in
                await self?.restoreSession()
            }
        }
    }

    // MARK: - Public Methods

    /// Signs in with Apple
    public func signInWithApple() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        accountDeletionNotice = nil
        defer { isLoading = false }

        if sessionStore.read(key: Self.pendingAccountDeletionKey) != nil {
            errorMessage = "Account deletion is waiting to finish. "
                + "Retry Delete Account from Settings."
            return
        }
        if sessionStore.read(key: Self.pendingGuestMigrationKey) != nil,
           loadPendingGuestMigration() == nil {
            errorMessage = "Guest data recovery needs attention. Contact support before changing accounts."
            return
        }
        if let pending = loadPendingGuestMigration(), pending.phase != .migrating {
            errorMessage = "Account deletion is waiting to finish. "
                + "Retry Delete Account from Settings."
            return
        }

        let pendingMigration = loadPendingGuestMigration()
        let wasGuest = isGuest || pendingMigration != nil
        let migrationSession = sessionManager.session
        let migrationSource: any DataClientProtocol = pendingMigration == nil
            ? migrationSession.client : localClientFactory()

        do {
            let result = try await authClient.signIn(scopes: [.fullName, .email])
            if let pending = loadPendingGuestMigration(),
               pending.destinationUserID != result.userID {
                errorMessage = "Finish copying your guest data to the original Apple account before switching accounts."
                return
            }
            let destination = destinationClientFactory()
            let email = resolvedEmail(for: result)
            let name = await resolvedName(for: result, using: destination)

            if wasGuest {
                let marker = PendingGuestMigration(
                    sourceOwnerID: pendingMigration?.sourceOwnerID ?? migrationSession.ownerID,
                    destinationUserID: result.userID,
                    email: email,
                    givenName: result.givenName ?? name,
                    familyName: result.familyName,
                    dateCreated: Date()
                )
                try savePendingGuestMigration(marker)
                try persistProfile(ownerID: result.userID, email: email, name: name)

                do {
                    // The destination may have been frozen by an earlier
                    // sign-out on this device. A verified, non-deleting
                    // conversion must reopen its sidecars before the migrator
                    // writes presence/journal data, or every write fails.
                    try await localReopen(marker.destinationUserID)
                    try await saveUserToCloudKit(marker, using: destination)
                    let migrationResult = try await guestMigration(
                        migrationSource,
                        destination,
                        marker.sourceOwnerID,
                        marker.destinationUserID,
                        migrationProgress()
                    )
                    guestMigrationResult = migrationResult
                    authLogger.info(
                        "✅ Migrated \(migrationResult.totalCount) guest records to CloudKit"
                    )
                    try await activateMigratedAccount(
                        marker,
                        destination: destination,
                        source: migrationSource,
                        displayName: name
                    )
                } catch {
                    authLogger.error("❌ Guest migration failed: \(error.localizedDescription)")
                    keepGuestSession(
                        source: migrationSource,
                        ownerID: marker.sourceOwnerID
                    )
                    reportMigrationFailure(error)
                    return
                }
            } else {
                try await saveUserToCloudKit(result, using: destination)
                try persistProfile(ownerID: result.userID, email: email, name: name)
                await DataClientFactory.unfreezeQueueForNewAuthenticatedSession(
                    ownerID: result.userID
                )
                // Reopen the account's durable sidecars before committing the
                // session. A prior interrupted sign-out may have left the
                // namespace frozen; activation alone would silently drop every
                // local checkpoint/presence write for the new session.
                try await localReopen(result.userID)
                try persistAuthenticatedUserID(result.userID)
                SharedSnapshotStore.beginAccountSession()
                sessionManager.activate(
                    client: destination,
                    ownerID: result.userID
                )
                publishAuthenticatedAccount(
                    userID: result.userID,
                    email: email,
                    name: name
                )
            }

            isAuthenticated = true
            needsOnboarding = sessionStore.read(key: "onboarding_complete") == nil
            needsFeatureTour = !needsOnboarding && sessionStore.read(key: "feature_tour_complete") == nil
        } catch {
            self.errorMessage = "Sign in failed. Please try again."
        }
    }

    /// Signs in as a guest (local-only, no CloudKit, no Apple auth)
    public func continueAsGuest() {
        if sessionStore.read(key: Self.pendingGuestMigrationKey) != nil,
           loadPendingGuestMigration() == nil {
            errorMessage = "Guest data recovery needs attention. Contact support before changing accounts."
            return
        }
        guard loadPendingGuestMigration() == nil else {
            errorMessage = "Finish recovering your guest data before starting another guest session. Retry from Settings or sign in with the original Apple account."
            return
        }
        guard !isLoading, sessionStore.read(key: Self.pendingAccountDeletionKey) == nil,
              loadPendingGuestMigration().map({ $0.phase == .migrating }) ?? true else {
            errorMessage = "Finish the pending account deletion before starting a guest session."
            return
        }
        accountDeletionNotice = nil
        SharedSnapshotStore.beginAccountSession()
        let localClient: any DataClientProtocol
        if let newGuestClientFactory {
            do {
                try WorkoutSessionStore.reopenForNewSession(ownerID: Self.guestUserID)
            } catch {
                errorMessage = "Local account storage could not be reopened. Please try again."
                return
            }
            localClient = newGuestClientFactory()
        } else {
            localClient = localClientFactory()
        }
        sessionManager.activate(
            client: localClient,
            ownerID: Self.guestUserID
        )
        if newGuestClientFactory != nil { isLoading = true }
        Task {
            defer {
                if newGuestClientFactory != nil { isLoading = false }
            }
            if newGuestClientFactory != nil {
                try? await PresenceLocalStore.reopenForNewSession(ownerID: Self.guestUserID)
            }
            let store = PresenceLocalStore(ownerID: Self.guestUserID)
            try? await Self.migrateLegacyPresenceIfNeeded(
                to: store,
                ownerID: Self.guestUserID
            )
        }

        isGuest = true
        userID = AuthViewModel.guestUserID
        userName = "Guest"
        userEmail = nil

        // Persist guest session so it survives app restarts
        _ = sessionStore.save(
            key: KeychainHelper.userIDKey,
            value: AuthViewModel.guestUserID
        )

        isAuthenticated = true
        needsOnboarding = sessionStore.read(key: "onboarding_complete") == nil
        needsFeatureTour = !needsOnboarding && sessionStore.read(key: "feature_tour_complete") == nil
    }

    /// Retries the persisted destination without offering an account switch.
    public func retryGuestMigration() async {
        guard canRetryGuestMigration else { return }
        await restoreSession()
    }

    private func migrationProgress() -> @Sendable (GuestMigrationStage) async -> Void {
        guestMigrationFailure = nil
        guestMigrationStage = .preparing
        return { [weak self] stage in
            await self?.updateMigrationStage(stage)
        }
    }

    private func updateMigrationStage(_ stage: GuestMigrationStage) {
        guestMigrationStage = stage
    }

    private func reportMigrationFailure(_ error: any Error) {
        let failure = (error as? GuestMigrationFailure)
            ?? GuestMigrationFailure(stage: guestMigrationStage ?? .preparing,
                                     category: nil, cleanupStarted: false)
        guestMigrationFailure = failure
        guestMigrationStage = nil
        let category = failure.category.map { " (\($0))" } ?? ""
        errorMessage = "\(failure.stage.rawValue)\(category) couldn't finish. "
            + (failure.cleanupStarted
                ? "Recovery evidence is retained on this device. Retry Guest Data Recovery before logging more workouts."
                : "Your guest data is retained on this device. Check your connection and retry Guest Data Recovery in Settings. If it keeps failing, contact support; don't reinstall the app.")
    }

    /// Marks onboarding as complete
    public func completeOnboarding() {
        _ = sessionStore.save(key: "onboarding_complete", value: "true")
        needsOnboarding = false
        // Check if feature tour is needed
        needsFeatureTour = sessionStore.read(key: "feature_tour_complete") == nil
    }
    
    /// Marks feature tour as complete
    public func completeFeatureTour() {
        _ = sessionStore.save(key: "feature_tour_complete", value: "true")
        needsFeatureTour = false
    }

    /// Signs out the current user
    public func signOut() {
        guard !isLoading else { return }
        isLoading = true
        SharedSnapshotStore.freezeAccountSnapshots()
        Task {
            defer { isLoading = false }
            await authClient.signOut()
            do {
                try await resetState()
            } catch {
                errorMessage = "Sign out couldn't finish. Please retry before changing accounts."
            }
        }
    }

    /// Deletes the user's account and all associated data.
    ///
    /// This is a destructive operation that cannot be undone.
    /// Required for App Store compliance. Apple authorization is revoked when
    /// possible; otherwise deletion still completes and the user is told how to
    /// remove it themselves, as Apple's TN3194 describes.
    public func deleteAccount() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        if (sessionStore.read(key: Self.pendingAccountDeletionKey) != nil
                && loadPendingAccountDeletion() == nil)
            || (sessionStore.read(key: Self.pendingGuestMigrationKey) != nil
                && loadPendingGuestMigration() == nil) {
            errorMessage = "An account recovery record could not be read. Contact support before deleting data."
            return
        }

        do {
            let notice: AccountDeletionNotice
            if let pendingMigration = loadPendingGuestMigration() {
                notice = try await deletePendingGuestConversion(pendingMigration)
            } else {
                notice = try await deleteCurrentAccount()
            }
            await finishDeletion(notice)
        } catch {
            self.errorMessage = "We couldn't delete your account. Check your connection and try again."
        }
    }

    // MARK: - Private Methods

    /// Signs out once account data is verifiably gone. If credential cleanup
    /// fails, the persisted marker lets the next launch finish it.
    private func finishDeletion(_ notice: AccountDeletionNotice) async {
        do {
            try await resetState(clearLifecycleMarkers: true)
            accountDeletionNotice = notice
        } catch {
            authLogger.error("Deletion sign-out failed: \(String(describing: error))")
            errorMessage = "Your app data was deleted, but we couldn't finish signing you out. "
                + "Close and reopen the app to finish."
        }
    }

    private func revokeAppleAccess(
        _ authorization: AppleAuthResult
    ) async -> AccountDeletionNotice {
        do {
            try await authClient.revokeToken(authorizationCode: authorization.authorizationCode)
            return .completed
        } catch {
            authLogger.info("Apple access was not revoked; showing manual removal steps")
            return .completedRemoveAppleAccess
        }
    }

    /// Only an explicit revoked or not-found state proves access is gone.
    private func appleAccessNotice(forUserID userID: String) async -> AccountDeletionNotice {
        switch try? await authClient.getCredentialState(forUserID: userID) {
        case .revoked, .notFound: .completed
        default: .completedRemoveAppleAccess
        }
    }

    /// Resets the authentication state and clears stored credentials
    ///
    /// Local account files are frozen for the current owner before credentials
    /// are cleared. The `DataClientFactory` lease only covers the active data
    /// client — retained or delayed `WorkoutSessionStore`/`PresenceLocalStore`
    /// writers (whose lifetimes are independent of the factory lease) must be
    /// blocked by the persisted file fence, not by the session lease.
    private func resetState(clearLifecycleMarkers: Bool = false) async throws {
        // Capture the owner before credentials are cleared so local files can
        // be frozen for the duration of credential cleanup.
        let ownerID = sessionManager.session.ownerID
        try await localFreeze(ownerID)

        // Clear every Keychain credential before resetting published state.
        // A deletion failure throws before state is reset, so the session
        // stays authenticated and retryable instead of being partway cleared.
        for key in [KeychainHelper.userIDKey, KeychainHelper.userEmailKey,
                    KeychainHelper.userNameKey, Self.profileOwnerKey,
                    "onboarding_complete", "feature_tour_complete"] {
            if sessionStore.read(key: key) != nil, !sessionStore.delete(key: key) {
                throw AuthLifecycleError.credentialsCouldNotBeCleared
            }
        }

        await MainActor.run {
            SharedSnapshotStore.clearAccountSnapshots()
            // Reset to CloudKit for the next sign-in
            sessionManager.activate(
                client: destinationClientFactory(),
                ownerID: "signed-out"
            )
            isAuthenticated = false
            isGuest = false
            userID = nil
            userEmail = nil
            userName = nil
            errorMessage = nil
            needsOnboarding = false
            guestMigrationResult = nil
            guestMigrationStage = nil
            guestMigrationFailure = nil
        }

        guard clearLifecycleMarkers else { return }
        if sessionStore.read(key: Self.pendingGuestMigrationKey) != nil,
           !sessionStore.delete(key: Self.pendingGuestMigrationKey) {
            throw AuthLifecycleError.pendingMigrationCouldNotBeCleared
        }
        if sessionStore.read(key: Self.pendingAccountDeletionKey) != nil,
           !sessionStore.delete(key: Self.pendingAccountDeletionKey) {
            throw AuthLifecycleError.pendingDeletionCouldNotBeCleared
        }
    }

    /// Restores a guest, signed-in, or interrupted guest-conversion session.
    ///
    /// A pending conversion always wins over the stored user ID so a process
    /// interruption cannot activate the destination account before local data
    /// has finished migrating.
    func restoreSession() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        if hasUnreadableLifecycleMarker() {
            SharedSnapshotStore.freezeAccountSnapshots()
            errorMessage = "An account recovery record could not be read. Contact support before changing accounts."
            return
        }
        if let pendingMigration = loadPendingGuestMigration() {
            switch pendingMigration.phase {
            case .migrating:
                await resumePendingGuestMigration(pendingMigration)
            case .deleting, .dataDeleted:
                SharedSnapshotStore.freezeAccountSnapshots()
                let source = localClientFactory()
                keepGuestSession(source: source, ownerID: pendingMigration.sourceOwnerID)
                await freezeClientForDeletion(
                    source,
                    ownerID: pendingMigration.sourceOwnerID
                )
                await DataClientFactory.freezeAndPurgeQueue(
                    ownerID: pendingMigration.destinationUserID
                )
                do {
                    try await localFreeze(pendingMigration.sourceOwnerID)
                    try await localFreeze(pendingMigration.destinationUserID)
                } catch {
                    errorMessage = "Local deletion recovery couldn't be locked. Retry Delete Account before logging more workouts."
                    return
                }
                if pendingMigration.phase == .dataDeleted {
                    await finishDeletion(appleAccessNotice(forUserID: pendingMigration.destinationUserID))
                    return
                }
                errorMessage = "Account deletion is waiting to finish. "
                    + "Retry Delete Account from Settings."
            }
            return
        }

        if let pendingDeletion = loadPendingAccountDeletion() {
            await restorePendingAccountDeletion(pendingDeletion)
            return
        }

        if let userID = await fetchStoredUserID() {
            self.userID = userID

            // Restore guest state and local data client if this was a guest session
            if userID == AuthViewModel.guestUserID {
                // A previous sign-out freezes the guest sidecars before its
                // Keychain cleanup. If that cleanup was interrupted, the stored
                // guest session restores as a new process; it must reopen the
                // namespace or every local write stays fenced for the session.
                guard await reopenLocalSession(AuthViewModel.guestUserID) else { return }
                isGuest = true
                SharedSnapshotStore.beginAccountSession()
                sessionManager.activate(
                    client: localClientFactory(),
                    ownerID: Self.guestUserID
                )
                try? await legacyPresenceMigration(Self.guestUserID)
                isAuthenticated = true
                needsOnboarding = sessionStore.read(key: "onboarding_complete") == nil
                needsFeatureTour = !needsOnboarding && sessionStore.read(key: "feature_tour_complete") == nil
                return
            }

            if await cachedSessionNeedsReauthorization(userID) {
                await clearSignedInSession()
                errorMessage = "Your Apple sign-in needs to be refreshed. Please sign in again."
                return
            }

            // Same reopen-before-activation rule as sign-in: an interrupted
            // sign-out leaves a persisted freeze that only a verified,
            // non-deleting session may clear.
            guard await reopenLocalSession(userID) else { return }

            // If userName wasn't in Keychain, try fetching from CloudKit
            let restoredClient = destinationClientFactory()
            SharedSnapshotStore.beginAccountSession()
            sessionManager.activate(client: restoredClient, ownerID: userID)
            if userName == nil || userName?.isEmpty == true {
                if let cloudName = await fetchUserNameFromCloudKit(
                    userID: userID,
                    using: restoredClient
                ) {
                    self.userName = cloudName
                    try? persistProfile(ownerID: userID, email: userEmail, name: cloudName)
                }
            }

            isAuthenticated = true
            needsOnboarding = sessionStore.read(key: "onboarding_complete") == nil
            needsFeatureTour = !needsOnboarding && sessionStore.read(key: "feature_tour_complete") == nil
        } else {
            clearOrphanedProfileCache()
        }
    }

    /// A revoked/transferred/not-found credential means the cached session must
    /// be cleared. A lookup failure is not revocation evidence: the cached
    /// session is kept.
    private func cachedSessionNeedsReauthorization(_ userID: String) async -> Bool {
        do {
            let credentialState = try await authClient.getCredentialState(forUserID: userID)
            switch credentialState {
            case .authorized:
                return false
            case .revoked, .notFound, .transferred:
                return true
            }
        } catch {
            authLogger.info(
                "Credential state check failed during restore: \(error.localizedDescription)"
            )
            return false
        }
    }

    /// A lifecycle marker that exists but cannot be decoded is not permission to
    /// start a new session; every entry point must fail closed.
    private func hasUnreadableLifecycleMarker() -> Bool {
        (sessionStore.read(key: Self.pendingAccountDeletionKey) != nil
            && loadPendingAccountDeletion() == nil)
            || (sessionStore.read(key: Self.pendingGuestMigrationKey) != nil
                && loadPendingGuestMigration() == nil)
    }

    /// Reopens the owner's durable sidecars before a verified, non-deleting
    /// activation. A failure leaves the namespace frozen and the session
    /// uncommitted; it must never be treated as a successful restore.
    private func reopenLocalSession(_ ownerID: String) async -> Bool {
        do {
            try await localReopen(ownerID)
            return true
        } catch {
            authLogger.error(
                "Local storage could not be reopened during restore: \(String(describing: error))"
            )
            self.userID = nil
            errorMessage = "Local account storage could not be reopened. Please try again."
            return false
        }
    }

    private func restorePendingAccountDeletion(
        _ marker: PendingAccountDeletion
    ) async {
        let client = marker.isGuest ? localClientFactory() : destinationClientFactory()
        SharedSnapshotStore.freezeAccountSnapshots()
        sessionManager.activateFrozen(client: client, ownerID: marker.ownerID)
        await freezeClientForDeletion(
            sessionManager.session.client,
            ownerID: marker.ownerID
        )
        userID = marker.ownerID
        userEmail = nil
        userName = marker.isGuest ? "Guest" : userName
        isGuest = marker.isGuest
        isAuthenticated = true
        needsOnboarding = false
        needsFeatureTour = false
        do {
            try await localFreeze(marker.ownerID)
        } catch {
            errorMessage = "Local deletion recovery couldn't be locked. Retry Delete Account before logging more workouts."
            return
        }
        if marker.phase == .dataDeleted {
            await finishDeletion(
                marker.isGuest ? .completed : appleAccessNotice(forUserID: marker.ownerID)
            )
            return
        }
        errorMessage = "Account deletion is waiting to finish. "
            + "Retry Delete Account from Settings."
    }

    private func clearSignedInSession() async {
        // This is a forced sign-out (revoked/transferred/not-found). Freeze the
        // account's durable sidecars before clearing credentials so retained
        // writers from the restored session cannot keep writing after the
        // account is no longer authorized on this device. The next verified
        // sign-in reopens the namespace.
        let ownerID = userID ?? sessionManager.session.ownerID
        if ownerID != "signed-out", !ownerID.isEmpty {
            do {
                try await localFreeze(ownerID)
            } catch {
                authLogger.error(
                    "Forced sign-out could not freeze local storage: \(String(describing: error))"
                )
            }
        }
        _ = sessionStore.delete(key: KeychainHelper.userIDKey)
        _ = sessionStore.delete(key: KeychainHelper.userEmailKey)
        _ = sessionStore.delete(key: KeychainHelper.userNameKey)
        _ = sessionStore.delete(key: Self.profileOwnerKey)
        _ = sessionStore.delete(key: "onboarding_complete")
        SharedSnapshotStore.freezeAccountSnapshots()
        sessionManager.activate(
            client: destinationClientFactory(),
            ownerID: "signed-out"
        )
        isAuthenticated = false
        isGuest = false
        userID = nil
        userEmail = nil
        userName = nil
        needsOnboarding = false
    }

    private func deleteCurrentAccount() async throws -> AccountDeletionNotice {
        let initialSession = sessionManager.session
        let marker = loadPendingAccountDeletion() ?? PendingAccountDeletion(
            ownerID: userID ?? initialSession.ownerID,
            isGuest: isGuest || (userID ?? initialSession.ownerID) == Self.guestUserID
        )
        guard !marker.ownerID.isEmpty, marker.ownerID != "signed-out" else {
            throw DataError.invalidData(description: "Account deletion has no active owner.")
        }
        if loadPendingAccountDeletion() == nil {
            try savePendingAccountDeletion(marker)
        }

        if sessionManager.session.ownerID != marker.ownerID {
            let client = marker.isGuest ? localClientFactory() : destinationClientFactory()
            sessionManager.activate(client: client, ownerID: marker.ownerID)
        }
        let accountSession = sessionManager.session
        await freezeClientForDeletion(accountSession.client, ownerID: marker.ownerID)
        try await localFreeze(marker.ownerID)

        if marker.phase == .dataDeleted {
            return marker.isGuest ? .completed : await appleAccessNotice(forUserID: marker.ownerID)
        }

        var authorization: AppleAuthResult?
        if !marker.isGuest {
            let result = try await authClient.signIn(scopes: [])
            guard result.userID == marker.ownerID else {
                throw AuthLifecycleError.pendingAccountDidNotMatch
            }
            authorization = result
        }

        let cleanup = presenceCleanup
        let freeze = localFreeze
        try await AccountDeletionCoordinator(
            ownerID: marker.ownerID,
            accountClient: accountSession.client,
            publicClient: publicClientFactory(),
            includePublicRecords: !marker.isGuest,
            clearLocalState: {
                try await cleanup(marker.ownerID)
            },
            freezeLocalState: {
                try await freeze(marker.ownerID)
            }
        ).deleteData()
        try savePendingAccountDeletion(
            marker.transitioning(to: .dataDeleted)
        )

        guard let authorization else { return .completed }
        return await revokeAppleAccess(authorization)
    }

    private func freezeClientForDeletion(
        _ client: any DataClientProtocol,
        ownerID: String
    ) async {
        SharedSnapshotStore.freezeAccountSnapshots()
        SharedSnapshotStore.clear()
        if let writeController = client as? any LifecycleWriteControlling {
            await writeController.freezeWritesForLifecycle()
        }
        await DataClientFactory.freezeAndPurgeQueue(
            client: client,
            ownerID: ownerID
        )
    }

    private func resumePendingGuestMigration(
        _ marker: PendingGuestMigration
    ) async {
        let source = localClientFactory()
        keepGuestSession(source: source, ownerID: marker.sourceOwnerID)

        do {
            let credentialState = try await authClient.getCredentialState(
                forUserID: marker.destinationUserID
            )
            guard credentialState == .authorized else {
                errorMessage = "Your Apple sign-in needs to be refreshed before we can finish copying your guest data."
                return
            }
        } catch {
            authLogger.info(
                "Credential state check failed while resuming guest migration: \(error.localizedDescription)"
            )
            errorMessage = "We couldn't verify your Apple sign-in. Your guest data is still on this device. Try again when connected."
            return
        }

        let destination = destinationClientFactory()
        do {
            // Relaunch can resume after a crash that left the destination
            // frozen by an earlier sign-out; reopen before migrating.
            try await localReopen(marker.destinationUserID)
            try await saveUserToCloudKit(marker, using: destination)
            let migrationResult = try await guestMigration(
                source,
                destination,
                marker.sourceOwnerID,
                marker.destinationUserID,
                migrationProgress()
            )
            guestMigrationResult = migrationResult
            authLogger.info(
                "✅ Resumed migration of \(migrationResult.totalCount) guest records to CloudKit"
            )
            try await activateMigratedAccount(
                marker,
                destination: destination,
                source: source,
                displayName: marker.givenName
            )
            errorMessage = nil
        } catch {
            authLogger.error(
                "❌ Resuming guest migration failed: \(error.localizedDescription)"
            )
            keepGuestSession(source: source, ownerID: marker.sourceOwnerID)
            reportMigrationFailure(error)
        }
    }

    private func deletePendingGuestConversion(
        _ marker: PendingGuestMigration
    ) async throws -> AccountDeletionNotice {
        if marker.phase == .dataDeleted {
            return await appleAccessNotice(forUserID: marker.destinationUserID)
        }
        let deletingMarker = marker.transitioning(to: .deleting)
        try savePendingGuestMigration(deletingMarker)

        let source = localClientFactory()
        sessionManager.activate(
            client: source,
            ownerID: deletingMarker.sourceOwnerID
        )
        await freezeClientForDeletion(
            sessionManager.session.client,
            ownerID: deletingMarker.sourceOwnerID
        )
        let pendingDestination = destinationClientFactory()
        await DataClientFactory.freezeAndPurgeQueue(
            client: pendingDestination,
            ownerID: deletingMarker.destinationUserID
        )
        try await localFreeze(deletingMarker.sourceOwnerID)
        try await localFreeze(deletingMarker.destinationUserID)

        let result = try await authClient.signIn(scopes: [])
        guard result.userID == deletingMarker.destinationUserID else {
            throw AuthLifecycleError.pendingAccountDidNotMatch
        }

        let cleanup = presenceCleanup
        let freeze = localFreeze
        let publicClient = publicClientFactory()
        try await AccountDeletionCoordinator(
            ownerID: deletingMarker.sourceOwnerID,
            accountClient: sessionManager.session.client,
            publicClient: publicClient,
            includePublicRecords: false,
            clearLocalState: {
                try await cleanup(deletingMarker.sourceOwnerID)
            },
            freezeLocalState: {
                try await freeze(deletingMarker.sourceOwnerID)
            }
        ).deleteData()
        try await AccountDeletionCoordinator(
            ownerID: deletingMarker.destinationUserID,
            accountClient: pendingDestination,
            publicClient: publicClient,
            clearLocalState: {
                try await cleanup(deletingMarker.destinationUserID)
            },
            freezeLocalState: {
                try await freeze(deletingMarker.destinationUserID)
            }
        ).deleteData()

        try savePendingGuestMigration(deletingMarker.transitioning(to: .dataDeleted))
        return await revokeAppleAccess(result)
    }

    private func keepGuestSession(
        source: any DataClientProtocol,
        ownerID: String
    ) {
        sessionManager.activate(client: source, ownerID: ownerID)
        userID = ownerID
        userEmail = nil
        userName = "Guest"
        isGuest = true
        isAuthenticated = true
        needsOnboarding = sessionStore.read(key: "onboarding_complete") == nil
        needsFeatureTour = !needsOnboarding && sessionStore.read(key: "feature_tour_complete") == nil
    }

    private func publishAuthenticatedAccount(
        userID: String,
        email: String?,
        name: String?
    ) {
        self.userID = userID
        userEmail = email
        userName = name
        isGuest = false
        isAuthenticated = true
        needsOnboarding = sessionStore.read(key: "onboarding_complete") == nil
    }

    private func resolvedEmail(for result: AppleAuthResult) -> String? {
        if let email = result.email, !email.isEmpty {
            return email
        }
        if let tokenEmail = result.tokenEmail, !tokenEmail.isEmpty {
            return tokenEmail
        }
        return cachedProfileOwnerID == result.userID
            ? sessionStore.read(key: KeychainHelper.userEmailKey) : nil
    }

    private func resolvedName(
        for result: AppleAuthResult,
        using destination: any DataClientProtocol
    ) async -> String? {
        if let givenName = result.givenName, !givenName.isEmpty {
            return givenName
        }
        if cachedProfileOwnerID == result.userID,
           let stored = sessionStore.read(key: KeychainHelper.userNameKey),
           !stored.isEmpty {
            return stored
        }
        return await fetchUserNameFromCloudKit(
            userID: result.userID,
            using: destination
        )
    }

    private var cachedProfileOwnerID: String? {
        // Legacy caches were bound implicitly to the persisted session subject.
        sessionStore.read(key: Self.profileOwnerKey)
            ?? sessionStore.read(key: KeychainHelper.userIDKey)
    }

    /// A prior sign-out may have deleted the subject before interruption left
    /// cached profile fields behind. With no stored subject they cannot be
    /// restored, so remove them best-effort rather than retaining stale PII.
    private func clearOrphanedProfileCache() {
        for key in [Self.profileOwnerKey, KeychainHelper.userEmailKey, KeychainHelper.userNameKey]
            where sessionStore.read(key: key) != nil {
            _ = sessionStore.delete(key: key)
        }
    }

    private func persistProfile(ownerID: String, email: String?, name: String?) throws {
        // Keychain fields are not a transaction. Invalidate the binding first,
        // then bind only a fully written profile. Interruption/failure must not
        // attribute old fields (or partially written new fields) to any subject.
        guard sessionStore.save(key: Self.profileOwnerKey, value: "") else {
            throw AuthLifecycleError.authenticatedSessionCouldNotBeSaved
        }
        for (key, value) in [(KeychainHelper.userEmailKey, email),
                             (KeychainHelper.userNameKey, name)] {
            if let value, !value.isEmpty {
                guard sessionStore.save(key: key, value: value) else {
                    throw AuthLifecycleError.authenticatedSessionCouldNotBeSaved
                }
            } else if sessionStore.read(key: key) != nil, !sessionStore.delete(key: key) {
                throw AuthLifecycleError.credentialsCouldNotBeCleared
            }
        }
        guard sessionStore.save(key: Self.profileOwnerKey, value: ownerID) else {
            throw AuthLifecycleError.authenticatedSessionCouldNotBeSaved
        }
    }

    private func persistAuthenticatedUserID(_ userID: String) throws {
        guard sessionStore.save(
            key: KeychainHelper.userIDKey,
            value: userID
        ) else {
            throw AuthLifecycleError.authenticatedSessionCouldNotBeSaved
        }
    }

    private func savePendingGuestMigration(
        _ marker: PendingGuestMigration
    ) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(marker)
        guard let encoded = String(data: data, encoding: .utf8),
              sessionStore.save(
                key: Self.pendingGuestMigrationKey,
                value: encoded
              ) else {
            throw AuthLifecycleError.pendingMigrationCouldNotBeSaved
        }
    }

    private func loadPendingGuestMigration() -> PendingGuestMigration? {
        guard let encoded = sessionStore.read(
            key: Self.pendingGuestMigrationKey
        ), let data = encoded.data(using: .utf8) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PendingGuestMigration.self, from: data)
    }

    private func savePendingAccountDeletion(
        _ marker: PendingAccountDeletion
    ) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(marker)
        guard let encoded = String(data: data, encoding: .utf8),
              sessionStore.save(
                key: Self.pendingAccountDeletionKey,
                value: encoded
              ) else {
            throw AuthLifecycleError.pendingDeletionCouldNotBeSaved
        }
    }

    private func loadPendingAccountDeletion() -> PendingAccountDeletion? {
        guard let encoded = sessionStore.read(
            key: Self.pendingAccountDeletionKey
        ), let data = encoded.data(using: .utf8) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PendingAccountDeletion.self, from: data)
    }

    private func activateMigratedAccount(
        _ marker: PendingGuestMigration,
        destination: any DataClientProtocol,
        source: any DataClientProtocol,
        displayName: String?
    ) async throws {
        guestMigrationStage = .activation
        try persistProfile(ownerID: marker.destinationUserID, email: marker.email, name: displayName)
        try persistAuthenticatedUserID(marker.destinationUserID)
        await DataClientFactory.unfreezeQueueForNewAuthenticatedSession(
            ownerID: marker.destinationUserID
        )
        guard sessionStore.delete(key: Self.pendingGuestMigrationKey) else {
            throw AuthLifecycleError.pendingMigrationCouldNotBeCleared
        }
        SharedSnapshotStore.beginAccountSession()
        sessionManager.activate(
            client: destination,
            ownerID: marker.destinationUserID
        )
        publishAuthenticatedAccount(
            userID: marker.destinationUserID,
            email: marker.email,
            name: displayName
        )
        guestMigrationStage = nil
        guestMigrationFailure = nil
        // Auth and its recovery marker have now committed. A retained cleanup
        // snapshot is no longer needed; a crash here is also covered by deletion.
        do {
            try await (source as? LocalDataClient)?.discardMigrationCleanupReceipt(
                destinationID: marker.destinationUserID
            )
        } catch {
            // Activation has committed. Never fall back to an empty, frozen
            // guest after removing its pending marker.
            authLogger.error("Activated account retains cleanup evidence: \(String(describing: error))")
        }
    }

    /// Fetches user's first name from CloudKit UserData record
    private func fetchUserNameFromCloudKit(
        userID: String,
        using client: any DataClientProtocol
    ) async -> String? {
        do {
            let results: [UserData] = try await client.fetch(
                recordType: "UserData",
                predicate: NSPredicate(format: "userID == %@", userID),
                sortDescriptors: nil
            )
            if let user = results.first, !user.givenName.isEmpty {
                return user.givenName
            }
        } catch {
            // Silently fail — will show "Athlete" as fallback
        }
        return nil
    }

    /// Saves user info to CloudKit after successful authentication
    private func saveUserToCloudKit(
        _ result: AppleAuthResult,
        using client: any DataClientProtocol
    ) async throws {
        try await saveAccountProfile(
            userID: result.userID, email: result.email ?? "",
            givenName: result.givenName ?? "", familyName: result.familyName ?? "",
            dateCreated: Date(), using: client
        )
    }

    private func saveUserToCloudKit(
        _ marker: PendingGuestMigration,
        using client: any DataClientProtocol
    ) async throws {
        try await saveAccountProfile(
            userID: marker.destinationUserID, email: marker.email ?? "",
            givenName: marker.givenName ?? "", familyName: marker.familyName ?? "",
            dateCreated: marker.dateCreated, using: client
        )
    }

    private func saveAccountProfile(
        userID: String, email: String, givenName: String, familyName: String,
        dateCreated: Date, using client: any DataClientProtocol
    ) async throws {
        // Preserve legacy random CloudKit record names. A failed read cannot
        // authorize appending a fresh profile on every migration retry.
        let records = try await client.fetchRawRecords(recordType: "UserData")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let profiles = try records.map {
            try decoder.decode(UserData.self, from: $0.encodedRecord())
        }
        let existing = profiles.filter { $0.userID == userID }.sorted {
            if ($0.id == userID) != ($1.id == userID) { return $0.id == userID }
            return $0.id < $1.id
        }.first
        try await client.save(UserData(
            userID: userID,
            email: email.isEmpty ? existing?.email ?? "" : email,
            givenName: givenName.isEmpty ? existing?.givenName ?? "" : givenName,
            familyName: familyName.isEmpty ? existing?.familyName ?? "" : familyName,
            createdAt: existing?.createdAt ?? dateCreated,
            id: existing?.id
        ), recordType: "UserData")
    }

    internal nonisolated static func defaultGuestMigration(
        source: any DataClientProtocol,
        destination: any DataClientProtocol,
        sourceOwnerID: String,
        destinationOwnerID: String,
        progress: @escaping @Sendable (GuestMigrationStage) async -> Void,
        storageRoot: URL? = nil
    ) async throws -> GuestMigrationResult {
        // This operation is called only under the auth lifecycle lock after a
        // .migrating marker was persisted/validated. No receipt means cleanup
        // never began, so a crash's preparation fences can safely be recovered.
        // A non-nil storageRoot redirects the workout/presence files to an
        // isolated location (used by tests); nil keeps the default production
        // path, so default behavior is unchanged.
        let hasCleanupReceipt = try await (source as? LocalDataClient)?.migrationCleanupReceipt() != nil
        if source is LocalDataClient, !hasCleanupReceipt {
            try WorkoutSessionStore.recoverInterruptedMigrationPreparation(
                ownerID: sourceOwnerID, storageRoot: storageRoot
            )
            try await PresenceLocalStore.recoverInterruptedMigrationPreparation(
                ownerID: sourceOwnerID, storageRoot: storageRoot
            )
        }
        let sourcePresenceStore = PresenceLocalStore(
            ownerID: sourceOwnerID, baseDirectoryURL: storageRoot
        )
        let destinationPresenceStore = PresenceLocalStore(
            ownerID: destinationOwnerID, baseDirectoryURL: storageRoot
        )
        if !hasCleanupReceipt {
            try await migrateLegacyPresenceIfNeeded(
                to: sourcePresenceStore,
                ownerID: sourceOwnerID,
                storageRoot: storageRoot
            )
        }
        let sourceWorkouts = WorkoutSessionStore.production(
            ownerID: sourceOwnerID, storageRoot: storageRoot
        )
        let result = try await GuestDataMigrator(
            source: source,
            destination: destination,
            sourcePresenceStore: sourcePresenceStore,
            sourcePresenceOwnerID: sourceOwnerID,
            destinationPresenceStore: destinationPresenceStore,
            destinationPresenceOwnerID: destinationOwnerID,
            sourceWorkoutSessionStore: sourceWorkouts,
            destinationWorkoutSessionStore: WorkoutSessionStore.production(
                ownerID: destinationOwnerID, storageRoot: storageRoot
            ),
            destinationID: destinationOwnerID,
            progress: progress
        ).migrate()
        return result
    }

    private nonisolated static func defaultPresenceCleanup(
        ownerID: String
    ) async throws {
        try await PresenceLocalStore(ownerID: ownerID).purge()
        try await WorkoutSessionStore.production(ownerID: ownerID).purge()
        try await LocalDataClient().discardMigrationCleanupReceipt(destinationID: ownerID)
        let temporary = FileManager.default.temporaryDirectory
        for url in try FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)
        where url.lastPathComponent.hasPrefix("sundee-fundee-export-")
            || url.lastPathComponent.hasPrefix("sundee-fundee-report-")
            || (url.lastPathComponent.hasPrefix("training-summary-") && url.pathExtension == "pdf") {
            try FileManager.default.removeItem(at: url)
        }
    }

    nonisolated static func defaultLocalFreeze(
        ownerID: String,
        storageRoot: URL? = nil
    ) async throws {
        try await WorkoutSessionStore.production(
            ownerID: ownerID, storageRoot: storageRoot
        ).freezeWrites()
        try await PresenceLocalStore(
            ownerID: ownerID, baseDirectoryURL: storageRoot
        ).freezeWrites()
    }

    /// Production assembly for reopening an account's durable sidecars after a
    /// verified, non-deleting activation. Callers must have already rejected any
    /// pending deletion/migration marker; this only restores ordinary writes.
    nonisolated static func defaultLocalReopen(
        ownerID: String,
        storageRoot: URL? = nil
    ) async throws {
        try WorkoutSessionStore.reopenForNewSession(
            ownerID: ownerID, storageRoot: storageRoot
        )
        try await PresenceLocalStore.reopenForNewSession(
            ownerID: ownerID, storageRoot: storageRoot
        )
    }

    nonisolated static func migrateLegacyPresenceIfNeeded(
        to store: PresenceLocalStore,
        ownerID: String,
        storageRoot: URL? = nil
    ) async throws {
        let legacyURL: URL
        if let storageRoot {
            legacyURL = storageRoot
                .appendingPathComponent("SundeeFundee", isDirectory: true)
                .appendingPathComponent("daily-presence.json")
        } else {
            legacyURL = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SundeeFundee", isDirectory: true)
                .appendingPathComponent("daily-presence.json")
        }
        try await store.migrateLegacyCache(
            from: legacyURL,
            ownerID: ownerID
        )
    }

    /// Fetches stored user ID from Keychain
    private func fetchStoredUserID() async -> String? {
        guard let storedID = sessionStore.read(
            key: KeychainHelper.userIDKey
        ) else {
            return nil
        }

        // Restore cached user info from Keychain
        userEmail = cachedProfileOwnerID == storedID
            ? sessionStore.read(key: KeychainHelper.userEmailKey) : nil
        userName = cachedProfileOwnerID == storedID
            ? sessionStore.read(key: KeychainHelper.userNameKey) : nil

        return storedID
    }
}

// MARK: - UserData Model

struct UserData: Codable, Sendable {
    let id: String
    let userID: String
    let email: String
    let givenName: String
    let familyName: String
    let createdAt: Date

    init(userID: String, email: String, givenName: String, familyName: String,
         createdAt: Date, id: String? = nil) {
        self.id = id ?? userID
        self.userID = userID
        self.email = email
        self.givenName = givenName
        self.familyName = familyName
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, userID, email, givenName, familyName, createdAt
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        userID = try values.decode(String.self, forKey: .userID)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? userID
        email = try values.decode(String.self, forKey: .email)
        givenName = try values.decode(String.self, forKey: .givenName)
        familyName = try values.decode(String.self, forKey: .familyName)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
    }
}
