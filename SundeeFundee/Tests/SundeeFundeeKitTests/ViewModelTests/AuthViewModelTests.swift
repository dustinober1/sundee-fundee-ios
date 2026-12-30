import AuthenticationServices
import CloudKit
import CryptoKit
import Foundation
import Testing
@testable import SundeeFundeeKit

@Suite("Auth view model guest conversion", .serialized)
@MainActor
struct AuthViewModelTests {
    @Test("restored deletion keeps real sidecars fenced after canceled or failed reauthorization",
          arguments: [AuthError.cancelled, .authorizationFailed(underlying: nil)])
    func restoredDeletionReauthorizationKeepsSidecarsFrozen(
        _ authorizationError: AuthError
    ) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let owner = "deletion-sidecars-\(UUID().uuidString)"
        let queueSuite = DataClientFactory.syncQueueSuiteName(for: owner)
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults(suiteName: queueSuite)?.removePersistentDomain(forName: queueSuite)
        }
        let journal = WorkoutSessionStore.production(ownerID: owner, storageRoot: root)
        let presence = PresenceLocalStore(ownerID: owner, baseDirectoryURL: root)
        _ = try await journal.claimEffect(workoutID: "retained-workout", key: "completion")
        let record = DailyPresenceRecord(dayKey: "2026-11-14", timeZoneIdentifier: "UTC",
                                         firstOpenDate: Date(timeIntervalSince1970: 1_794_614_400))
        _ = try await presence.save(record, ownerID: owner)
        let storedFiles = try #require(
            FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }
        )
        let journalURL = try #require(storedFiles.first { $0.pathExtension == "sqlite" })
        let presenceURL = try #require(
            storedFiles.first { $0.lastPathComponent == "daily-presence.json" }
        )
        let journalBytes = try Data(contentsOf: journalURL)
        let presenceBytes = try Data(contentsOf: presenceURL)
        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: owner)
        let intent = """
            {"ownerID":"\(owner)","isGuest":false,"dateCreated":"2026-11-14T00:00:00Z","phase":"deletingData"}
            """
        store.save(key: AuthViewModel.pendingAccountDeletionKey, value: intent)
        let nativeState = try #require(ASAuthorizationAppleIDProvider.CredentialState(rawValue: 999))
        let auth = TestAppleAuthClient(
            result: makeAuthResult(userID: owner), reauthenticationError: authorizationError,
            nativeCredentialClient: AppleAuthClient { _, completion in completion(nativeState, nil) })
        let remote = MockCloudKitClient()
        try await remote.save(makeWorkout(), recordType: "Workout")
        func composition() -> AuthViewModel {
            // Rebuild the real factory too, as a fresh process would after relaunch.
            let manager = DataClientFactory(client: remote, ownerID: "signed-out")
            return AuthViewModel(
                authClient: auth, sessionStore: store, sessionManager: manager,
                destinationClientFactory: { remote }, publicClientFactory: { MockCloudKitClient() },
                localClientFactory: { remote },
                guestMigration: { _, _, _, _, _ in
                    throw DataError.lifecycleFrozen
                },
                presenceCleanup: { _ in
                    Issue.record("Reauthorization failure must not purge retained sidecars")
                },
                localFreeze: { requestedOwner in
                    #expect(requestedOwner == owner)
                    try await AuthViewModel.defaultLocalFreeze(
                        ownerID: requestedOwner, storageRoot: root
                    )
                },
                restoreSessionOnInit: false)
        }
        // Reconstruct auth twice, as after relaunch; neither restore nor retry may reopen files.
        for _ in 0..<2 {
            let viewModel = composition()
            await viewModel.restoreSession()
            await viewModel.deleteAccount()
            #expect(store.read(key: AuthViewModel.pendingAccountDeletionKey) == intent)
            #expect(store.read(key: KeychainHelper.userIDKey) == owner)
            #expect(viewModel.isAuthenticated)
            #expect(viewModel.errorMessage != nil)
            for writer in [
                journal,
                WorkoutSessionStore.production(ownerID: owner, storageRoot: root)
            ] {
                do {
                    _ = try await writer.claimEffect(workoutID: "late-workout", key: "completion")
                    Issue.record("Old and freshly constructed journal writers must remain fenced")
                } catch DataError.lifecycleFrozen {
                    // Cancellation/failure does not authorize local reactivation.
                }
            }
            for writer in [
                presence,
                PresenceLocalStore(ownerID: owner, baseDirectoryURL: root)
            ] {
                do {
                    _ = try await writer.save(record, ownerID: owner)
                    Issue.record("Old and freshly constructed presence writers must remain fenced")
                } catch DataError.lifecycleFrozen {
                    // Persistent fence applies to new file-service instances too.
                }
            }
            #expect(try Data(contentsOf: journalURL) == journalBytes)
            #expect(try Data(contentsOf: presenceURL) == presenceBytes)
            let retained: [Workout] = try await remote.fetchAll(recordType: "Workout")
            #expect(retained.map(\.id) == ["guest-workout"])
        }
        #expect(await auth.signInCount == 2)
        #expect(await auth.revokeCount == 0)
    }

    @Test("unsupported native credential state is not reported as Apple access removed")
    func unsupportedNativeStateKeepsManualRemovalNotice() async throws {
        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: "account-a")
        let intent = """
            {"ownerID":"account-a","isGuest":false,"dateCreated":"2026-11-14T00:00:00Z","phase":"dataDeleted"}
            """
        store.save(key: AuthViewModel.pendingAccountDeletionKey, value: intent)
        let nativeState = try #require(ASAuthorizationAppleIDProvider.CredentialState(rawValue: 999))
        let nativeClient = AppleAuthClient { userID, completion in
            #expect(userID == "account-a")
            completion(nativeState, nil)
        }
        // Only the interactive authorization is mocked; lookup uses the real adapter.
        let auth = TestAppleAuthClient(
            result: makeAuthResult(), reauthenticationError: .cancelled,
            nativeCredentialClient: nativeClient)
        let source = MockCloudKitClient()
        let manager = TestAuthDataSessionManager(ownerID: "signed-out", client: source)
        let viewModel = makeViewModel(
            authClient: auth, sessionStore: store, sessionManager: manager,
            source: source, destination: LifecycleDestinationClient(markerProbe: { true }))
        await viewModel.restoreSession()
        #expect(store.read(key: AuthViewModel.pendingAccountDeletionKey) == nil)
        #expect(store.read(key: KeychainHelper.userIDKey) == nil)
        #expect(!viewModel.isAuthenticated)
        #expect(viewModel.accountDeletionNotice == .completedRemoveAppleAccess)
        #expect(await auth.signInCount == 0)
        #expect(await auth.revokeCount == 0)
    }

    @Test("real local migration receipt survives auth activation failures and relaunch",
          arguments: [KeychainHelper.userIDKey, AuthViewModel.pendingGuestMigrationKey])
    func localReceiptAndAuthActivationComposition(_ failingKey: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "AuthMigrationComposition.\(UUID().uuidString)"
        let destinationOwner = "migration-composition-\(UUID().uuidString)"
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            UserDefaults(suiteName: DataClientFactory.syncQueueSuiteName(for: destinationOwner))?
                .removePersistentDomain(forName: DataClientFactory.syncQueueSuiteName(for: destinationOwner))
            try? FileManager.default.removeItem(at: root)
        }
        let source = try Self.localClient(suite: suite)
        try await source.save(makeWorkout(), recordType: "Workout")
        let sourceURL = root.appendingPathComponent("source.sqlite")
        let destinationURL = root.appendingPathComponent("destination.sqlite")
        let sourceJournal = WorkoutSessionStore(url: sourceURL)
        _ = try await sourceJournal.claimEffect(workoutID: "guest-workout", key: "completion")
        let presence = DailyPresenceRecord(dayKey: "2026-11-14", timeZoneIdentifier: "UTC",
                                           firstOpenDate: Date(timeIntervalSince1970: 1_794_614_400))
        let guestPresence = PresenceLocalStore(ownerID: AuthViewModel.guestUserID, baseDirectoryURL: root)
        _ = try await guestPresence.save(presence, ownerID: AuthViewModel.guestUserID)
        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: AuthViewModel.guestUserID)
        if failingKey == KeychainHelper.userIDKey { store.failedSaveKey = failingKey }
        else { store.failedDeleteKey = failingKey }
        let destination = LifecycleDestinationClient(markerProbe: { true })
        let auth = TestAppleAuthClient(result: makeAuthResult(userID: destinationOwner))
        let migration: GuestMigrationOperation = { source, destination, sourceOwner, owner, progress in
            try await GuestDataMigrator(
                source: source, destination: destination,
                sourcePresenceStore: PresenceLocalStore(ownerID: sourceOwner, baseDirectoryURL: root),
                sourcePresenceOwnerID: sourceOwner,
                destinationPresenceStore: PresenceLocalStore(ownerID: owner, baseDirectoryURL: root),
                destinationPresenceOwnerID: owner,
                sourceWorkoutSessionStore: WorkoutSessionStore(url: sourceURL),
                destinationWorkoutSessionStore: WorkoutSessionStore(url: destinationURL),
                destinationID: owner, progress: progress
            ).migrate()
        }
        func makeComposition() throws -> (AuthViewModel, TestAuthDataSessionManager) {
            let reopenedSource = try Self.localClient(suite: suite)
            let manager = TestAuthDataSessionManager(ownerID: AuthViewModel.guestUserID,
                                                     client: reopenedSource)
            return (AuthViewModel(
                authClient: auth, sessionStore: store, sessionManager: manager,
                destinationClientFactory: { destination },
                publicClientFactory: { MockCloudKitClient() },
                localClientFactory: { reopenedSource },
                guestMigration: migration, presenceCleanup: { _ in },
                restoreSessionOnInit: false), manager)
        }
        let (first, _) = try makeComposition()
        first.isGuest = true
        await first.signInWithApple()
        #expect(first.isGuest)
        #expect(first.guestMigrationFailure?.stage == .activation)
        #expect(try await source.migrationCleanupReceipt() != nil)
        #expect(try await source.fetchRawRecords(recordType: "Workout").isEmpty)
        #expect(!FileManager.default.fileExists(atPath: sourceURL.path))
        store.failedSaveKey = nil
        store.failedDeleteKey = nil
        let (restored, manager) = try makeComposition()
        await restored.restoreSession()
        #expect(!restored.isGuest)
        #expect(manager.session.ownerID == destinationOwner)
        #expect(destination.recordCount(for: "Workout") == 1)
        #expect(destination.recordCount(for: "UserData") == 1)
        #expect(try await source.migrationCleanupReceipt() == nil)
        let migratedClaims = try await WorkoutSessionStore(url: destinationURL).snapshot().completionClaims
        #expect(migratedClaims == [WorkoutEffectClaim(workoutID: "guest-workout", effectKey: "completion")])
        #expect(try await PresenceLocalStore(ownerID: destinationOwner, baseDirectoryURL: root)
            .load(ownerID: destinationOwner) == [presence])
        do {
            _ = try await sourceJournal.claimEffect(workoutID: "stale", key: "completion")
            Issue.record("Account activation must not revive the old guest journal")
        } catch DataError.lifecycleFrozen {
            // Receipt recovery must leave pre-cleanup producers fenced.
        }
    }

    @Test("failed subject commit never attributes the new profile to the old session")
    func failedSubjectCommitIsProfileIsolated() async throws {
        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: "account-a")
        store.save(key: KeychainHelper.userNameKey, value: "Account A")
        store.failedSaveKey = KeychainHelper.userIDKey
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(markerProbe: { true })
        let manager = TestAuthDataSessionManager(ownerID: "account-a", client: source)
        let auth = TestAppleAuthClient(result: makeAuthResult(userID: "account-b"))
        let viewModel = makeViewModel(authClient: auth, sessionStore: store,
                                      sessionManager: manager, source: source, destination: destination)
        await viewModel.signInWithApple()
        #expect(manager.session.ownerID == "account-a")
        #expect(store.read(key: KeychainHelper.userIDKey) == "account-a")
        let restored = makeViewModel(authClient: auth, sessionStore: store,
                                     sessionManager: manager, source: source, destination: destination)
        await restored.restoreSession()
        #expect(restored.userID == "account-a")
        #expect(restored.userName == nil)
        #expect(restored.userEmail == nil)
    }

    @Test("migration activation failures retain the marker and retry stable destination records",
          arguments: [KeychainHelper.userIDKey, AuthViewModel.pendingGuestMigrationKey])
    func migrationActivationFailureRetainsRecovery(_ key: String) async throws {
        let store = TestAuthSessionStore()
        let source = MockCloudKitClient()
        try await source.save(makeWorkout(), recordType: "Workout")
        let destination = LifecycleDestinationClient(markerProbe: { true })
        let manager = TestAuthDataSessionManager(ownerID: "signed-out", client: source)
        let viewModel = makeViewModel(
            authClient: TestAppleAuthClient(result: makeAuthResult()), sessionStore: store,
            sessionManager: manager, source: source, destination: destination)
        viewModel.continueAsGuest()
        if key == KeychainHelper.userIDKey {
            store.failedSaveKey = key
        } else {
            store.failedDeleteKey = key
        }
        await viewModel.signInWithApple()
        #expect(viewModel.isGuest)
        #expect(store.read(key: AuthViewModel.pendingGuestMigrationKey) != nil)
        #expect(viewModel.guestMigrationFailure?.stage == .activation)
        #expect(destination.recordCount(for: "Workout") == 1)
        store.failedSaveKey = nil
        store.failedDeleteKey = nil
        await viewModel.retryGuestMigration()
        #expect(!viewModel.isGuest)
        #expect(manager.session.ownerID == "account-a")
        #expect(destination.recordCount(for: "Workout") == 1)
        #expect(destination.recordCount(for: "UserData") == 1)
        #expect(store.read(key: AuthViewModel.pendingGuestMigrationKey) == nil)
    }

    @Test("relaunch finishes a data-deleted intent and reports Apple access honestly",
          arguments: [AppleCredentialState.transferred, .authorized, .revoked, .notFound])
    func deletionCredentialStateEvidence(_ state: AppleCredentialState) async throws {
        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: "account-a")
        store.save(key: AuthViewModel.pendingAccountDeletionKey, value:
            """
            {"ownerID":"account-a","isGuest":false,"dateCreated":"2026-11-14T00:00:00Z","phase":"dataDeleted"}
            """)
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(markerProbe: { true })
        let manager = TestAuthDataSessionManager(ownerID: "signed-out", client: source)
        let auth = TestAppleAuthClient(result: makeAuthResult(), failRevocation: true,
                                      credentialState: state)
        let viewModel = makeViewModel(authClient: auth, sessionStore: store,
                                      sessionManager: manager, source: source, destination: destination)
        await viewModel.restoreSession()
        let provedRevoked = state == .revoked || state == .notFound
        #expect(store.read(key: AuthViewModel.pendingAccountDeletionKey) == nil)
        #expect(store.read(key: KeychainHelper.userIDKey) == nil)
        #expect(!viewModel.isAuthenticated)
        #expect(viewModel.errorMessage == nil)
        #expect(viewModel.accountDeletionNotice
            == (provedRevoked ? .completed : .completedRemoveAppleAccess))
        #expect(await auth.signInCount == 0)
    }

    @Test("unavailable credential lookup finishes deletion with manual removal steps")
    func unavailableDeletionCredentialStateFinishes() async throws {
        let store = TestAuthSessionStore()
        store.save(key: AuthViewModel.pendingAccountDeletionKey, value:
            """
            {"ownerID":"account-a","isGuest":false,"dateCreated":"2026-11-14T00:00:00Z","phase":"dataDeleted"}
            """)
        let source = MockCloudKitClient()
        let manager = TestAuthDataSessionManager(ownerID: "signed-out", client: source)
        let auth = TestAppleAuthClient(result: makeAuthResult(), failRevocation: true,
                                      credentialLookupFails: true)
        let viewModel = makeViewModel(authClient: auth, sessionStore: store,
                                      sessionManager: manager, source: source,
                                      destination: LifecycleDestinationClient(markerProbe: { true }))
        await viewModel.restoreSession()
        #expect(store.read(key: AuthViewModel.pendingAccountDeletionKey) == nil)
        #expect(!viewModel.isAuthenticated)
        #expect(viewModel.accountDeletionNotice == .completedRemoveAppleAccess)
        #expect(await auth.signInCount == 0)
    }

    @Test("account deletion finishes when Apple access cannot be revoked")
    func accountDeletionFinishesWithoutRevocation() async throws {
        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: "account-a")
        let account = LifecycleDestinationClient(markerProbe: { true })
        try await account.save(makeWorkout(), recordType: "Workout")
        let manager = TestAuthDataSessionManager(ownerID: "account-a", client: account)
        let auth = TestAppleAuthClient(result: makeAuthResult(), failRevocation: true)
        let viewModel = makeViewModel(authClient: auth, sessionStore: store,
                                      sessionManager: manager, source: MockCloudKitClient(),
                                      destination: account)
        await viewModel.restoreSession()
        await viewModel.deleteAccount()

        #expect(account.recordCount(for: "Workout") == 0)
        #expect(store.read(key: AuthViewModel.pendingAccountDeletionKey) == nil)
        #expect(store.read(key: KeychainHelper.userIDKey) == nil)
        #expect(!viewModel.isAuthenticated)
        #expect(viewModel.errorMessage == nil)
        #expect(viewModel.accountDeletionNotice == .completedRemoveAppleAccess)

        // Apple still reports the credential as authorized. Signing in again
        // must start a fresh session, not resume the deletion.
        await viewModel.signInWithApple()
        #expect(viewModel.isAuthenticated)
        #expect(viewModel.accountDeletionNotice == nil)
        #expect(account.recordCount(for: "Workout") == 0)
    }

    @Test("credential cleanup failure after data deletion finishes on relaunch")
    func credentialCleanupFailureFinishesOnRelaunch() async throws {
        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: "account-a")
        let account = LifecycleDestinationClient(markerProbe: { true })
        let auth = TestAppleAuthClient(result: makeAuthResult(), failRevocation: true)
        func launch() -> AuthViewModel {
            makeViewModel(authClient: auth, sessionStore: store,
                          sessionManager: TestAuthDataSessionManager(ownerID: "account-a", client: account),
                          source: MockCloudKitClient(), destination: account)
        }
        let first = launch()
        await first.restoreSession()
        store.failedDeleteKey = KeychainHelper.userIDKey
        await first.deleteAccount()
        #expect(first.isAuthenticated)
        #expect(first.accountDeletionNotice == nil)
        #expect(first.errorMessage?.contains("data was deleted") == true)
        #expect(store.read(key: AuthViewModel.pendingAccountDeletionKey) != nil)

        store.failedDeleteKey = nil
        let relaunched = launch()
        await relaunched.restoreSession()
        #expect(!relaunched.isAuthenticated)
        #expect(store.read(key: AuthViewModel.pendingAccountDeletionKey) == nil)
        #expect(relaunched.accountDeletionNotice == .completedRemoveAppleAccess)
        #expect(await auth.signInCount == 1)
    }

    @Test("another Apple subject never inherits cached profile fields")
    func accountSwitchDoesNotInheritProfile() async throws {
        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: "account-a")
        store.save(key: KeychainHelper.userNameKey, value: "Account A")
        store.save(key: KeychainHelper.userEmailKey, value: "a@example.com")
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(markerProbe: { true })
        let manager = TestAuthDataSessionManager(ownerID: "account-a", client: source)
        let auth = TestAppleAuthClient(result: AppleAuthResult(
            userID: "account-b", email: nil, fullName: nil, identityToken: nil,
            authorizationCode: nil, authorizedScopes: []))
        let viewModel = makeViewModel(authClient: auth, sessionStore: store,
                                      sessionManager: manager, source: source, destination: destination)
        await viewModel.signInWithApple()
        #expect(viewModel.userID == "account-b")
        #expect(viewModel.userName == nil)
        #expect(viewModel.userEmail == nil)
        #expect(store.read(key: KeychainHelper.userNameKey) == nil)
        #expect(store.read(key: KeychainHelper.userEmailKey) == nil)
        let restored = makeViewModel(authClient: auth, sessionStore: store,
                                     sessionManager: manager, source: source, destination: destination)
        await restored.restoreSession()
        #expect(restored.userName == nil)
        #expect(restored.userEmail == nil)
    }

    @Test("failed profile cleanup cannot commit a different Apple subject")
    func accountSwitchProfileCleanupFailureBlocksActivation() async throws {
        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: "account-a")
        store.save(key: KeychainHelper.userEmailKey, value: "a@example.com")
        store.failedDeleteKey = KeychainHelper.userEmailKey
        let source = MockCloudKitClient()
        let manager = TestAuthDataSessionManager(ownerID: "account-a", client: source)
        let viewModel = makeViewModel(
            authClient: TestAppleAuthClient(result: AppleAuthResult(
                userID: "account-b", email: nil, fullName: nil, identityToken: nil,
                authorizationCode: nil, authorizedScopes: [])),
            sessionStore: store, sessionManager: manager, source: source,
            destination: LifecycleDestinationClient(markerProbe: { true }))
        await viewModel.signInWithApple()
        #expect(store.read(key: KeychainHelper.userIDKey) == "account-a")
        #expect(manager.session.ownerID == "account-a")
        #expect(viewModel.errorMessage != nil)
    }

    @Test("Apple profile updates preserve legacy record names and first-sign-in names")
    func legacyAccountProfileIsUpdatedInPlace() async throws {
        let store = TestAuthSessionStore()
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(markerProbe: { true })
        let original = UserData(userID: "account-a", email: "casey@example.com",
                                givenName: "Casey", familyName: "Athlete",
                                createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                id: "historical-random-record")
        try await destination.save(original, recordType: "UserData")
        let manager = TestAuthDataSessionManager(ownerID: "signed-out", client: source)
        let auth = TestAppleAuthClient(result: AppleAuthResult(
            userID: "account-a", email: nil, fullName: nil, identityToken: nil,
            authorizationCode: Data("code".utf8), authorizedScopes: []))
        let viewModel = makeViewModel(authClient: auth, sessionStore: store,
                                      sessionManager: manager, source: source, destination: destination)
        await viewModel.signInWithApple()
        let profiles: [UserData] = try await destination.fetchAll(recordType: "UserData")
        #expect(profiles.count == 1)
        #expect(profiles.first?.id == original.id)
        #expect(profiles.first?.givenName == "Casey")
        #expect(profiles.first?.email == original.email)
        #expect(profiles.first?.createdAt == original.createdAt)
        #expect(viewModel.userName == "Casey")
        var legacy = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(original)) as? [String: Any])
        legacy.removeValue(forKey: "id")
        let decoded = try JSONDecoder().decode(UserData.self,
            from: JSONSerialization.data(withJSONObject: legacy))
        #expect(decoded.id == "account-a")
    }

    @Test("explicit migration retry reports its failed category and keeps stable IDs")
    func explicitMigrationRetry() async throws {
        let store = TestAuthSessionStore()
        let source = MockCloudKitClient()
        try await source.save(makeWorkout(), recordType: "Workout")
        let destination = LifecycleDestinationClient(failWorkoutSaves: true, markerProbe: { true })
        let manager = TestAuthDataSessionManager(ownerID: "signed-out", client: source)
        let auth = TestAppleAuthClient(result: makeAuthResult())
        let viewModel = makeViewModel(authClient: auth, sessionStore: store,
                                      sessionManager: manager, source: source, destination: destination)
        viewModel.continueAsGuest()
        await viewModel.signInWithApple()
        #expect(viewModel.guestMigrationFailure?.stage == .transferring)
        #expect(viewModel.guestMigrationFailure?.category != nil)
        #expect(viewModel.canRetryGuestMigration)
        #expect(viewModel.guestMigrationStage == nil)
        destination.failWorkoutSaves = false
        await viewModel.retryGuestMigration()
        #expect(viewModel.userID == "account-a")
        #expect(viewModel.guestMigrationFailure == nil)
        #expect(viewModel.guestMigrationStage == nil)
        #expect(!viewModel.canRetryGuestMigration)
        #expect(destination.recordCount(for: "Workout") == 1)
        #expect(destination.recordCount(for: "UserData") == 1,
                "Migration retry must not append a new account profile")
        #expect(await auth.signInCount == 1, "Retry uses the persisted authorized destination")
    }

    @Test("sign-out takes the auth lock synchronously before its suspended work")
    func signOutExcludesRestore() async {
        let gate = AuthSuspensionGate()
        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: "account-a")
        let source = MockCloudKitClient()
        let manager = TestAuthDataSessionManager(ownerID: "account-a", client: source)
        let auth = TestAppleAuthClient(result: makeAuthResult(), signOutGate: gate)
        let viewModel = makeViewModel(
            authClient: auth, sessionStore: store, sessionManager: manager, source: source,
            destination: LifecycleDestinationClient(markerProbe: { true }))
        viewModel.signOut()
        #expect(viewModel.isLoading)
        await gate.waitUntilEntered()
        await viewModel.restoreSession()
        await viewModel.signInWithApple()
        #expect(await auth.signInCount == 0)
        await gate.release()
        while viewModel.isLoading { await Task.yield() }
        #expect(manager.session.ownerID == "signed-out")
        #expect(!viewModel.isAuthenticated)
    }

    @Test("sign-out freezes retained local writers through reactivation")
    func signOutFreezesRetainedLocalWriters() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let journalURL = root.appendingPathComponent("account-a.sqlite")
        let presenceURL = root.appendingPathComponent("presence.json")
        let owner = "account-a"

        // Seed data through the instances a session would hold.
        let journal = WorkoutSessionStore(url: journalURL)
        let presence = PresenceLocalStore(fileURL: presenceURL, ownerID: owner)
        _ = try await journal.claimEffect(workoutID: "retained-workout", key: "completion")
        let record = DailyPresenceRecord(dayKey: "2026-11-14", timeZoneIdentifier: "UTC",
                                         firstOpenDate: Date(timeIntervalSince1970: 1_794_614_400))
        _ = try await presence.save(record, ownerID: owner)
        let journalBytes = try Data(contentsOf: journalURL)
        let presenceBytes = try Data(contentsOf: presenceURL)

        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: owner)
        store.save(key: KeychainHelper.userEmailKey, value: "a@example.com")
        store.save(key: KeychainHelper.userNameKey, value: "Account A")
        let auth = TestAppleAuthClient(result: makeAuthResult(userID: owner))
        let manager = TestAuthDataSessionManager(ownerID: owner, client: MockCloudKitClient())

        let viewModel = AuthViewModel(
            authClient: auth,
            sessionStore: store,
            sessionManager: manager,
            destinationClientFactory: { MockCloudKitClient() },
            publicClientFactory: { MockCloudKitClient() },
            localClientFactory: { MockCloudKitClient() },
            guestMigration: { _, _, _, _, _ in throw DataError.lifecycleFrozen },
            presenceCleanup: { _ in },
            localFreeze: { requestedOwner in
                #expect(requestedOwner == owner)
                try await WorkoutSessionStore(url: journalURL).freezeWrites()
                try await PresenceLocalStore(fileURL: presenceURL, ownerID: owner).freezeWrites()
            },
            restoreSessionOnInit: false
        )

        viewModel.signOut()
        #expect(viewModel.isLoading)
        while viewModel.isLoading { await Task.yield() }

        // Session state is reset; snapshots and credentials are cleared.
        #expect(!viewModel.isAuthenticated)
        #expect(!viewModel.isGuest)
        #expect(viewModel.userID == nil)
        #expect(viewModel.errorMessage == nil)

        // Retained writers cannot write after sign-out: the factory lease does
        // not cover the file-service lifetime. The persisted fence blocks them.
        do {
            _ = try await journal.claimEffect(workoutID: "late-workout", key: "completion")
            Issue.record("Retained journal writer must be frozen after sign-out")
        } catch DataError.lifecycleFrozen {}
        do {
            _ = try await presence.save(record, ownerID: owner)
            Issue.record("Retained presence writer must be frozen after sign-out")
        } catch DataError.lifecycleFrozen {}

        // Freshly constructed writers for the same files are frozen too.
        do {
            _ = try await WorkoutSessionStore(url: journalURL).claimEffect(workoutID: "fresh", key: "completion")
            Issue.record("Fresh journal writer must be frozen after sign-out")
        } catch DataError.lifecycleFrozen {}
        do {
            _ = try await PresenceLocalStore(fileURL: presenceURL, ownerID: owner).save(record, ownerID: owner)
            Issue.record("Fresh presence writer must be frozen after sign-out")
        } catch DataError.lifecycleFrozen {}

        // Sign-out freezes; it does not purge. Data survives for the next sign-in.
        #expect(try Data(contentsOf: journalURL) == journalBytes)
        #expect(try Data(contentsOf: presenceURL) == presenceBytes)
    }

    @Test("sign-out keeps the session authenticated when Keychain cleanup is interrupted")
    func signOutKeychainCleanupInterruptionRetainsState() async throws {
        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: "account-a")
        store.save(key: KeychainHelper.userEmailKey, value: "a@example.com")
        store.save(key: KeychainHelper.userNameKey, value: "Account A")
        // One deletion fails midway; cleanup must not reset state partway.
        store.failedDeleteKey = KeychainHelper.userEmailKey

        let auth = TestAppleAuthClient(result: makeAuthResult(userID: "account-a"))
        let manager = TestAuthDataSessionManager(ownerID: "account-a", client: MockCloudKitClient())

        let viewModel = AuthViewModel(
            authClient: auth,
            sessionStore: store,
            sessionManager: manager,
            destinationClientFactory: { MockCloudKitClient() },
            publicClientFactory: { MockCloudKitClient() },
            localClientFactory: { MockCloudKitClient() },
            guestMigration: { _, _, _, _, _ in throw DataError.lifecycleFrozen },
            presenceCleanup: { _ in },
            localFreeze: { _ in },
            restoreSessionOnInit: false
        )

        // Simulate an already-authenticated session.
        viewModel.isAuthenticated = true
        viewModel.userID = "account-a"
        viewModel.userEmail = "a@example.com"
        viewModel.userName = "Account A"

        viewModel.signOut()
        #expect(viewModel.isLoading)
        while viewModel.isLoading { await Task.yield() }

        // State is NOT reset: still authenticated, error reported, retryable.
        #expect(viewModel.isAuthenticated)
        #expect(viewModel.userID == "account-a")
        #expect(viewModel.errorMessage != nil)
        // First key cleared, failed key remains, subsequent keys remain.
        #expect(store.read(key: KeychainHelper.userIDKey) == nil)
        #expect(store.read(key: KeychainHelper.userEmailKey) == "a@example.com")
        #expect(store.read(key: KeychainHelper.userNameKey) == "Account A")

        // Retry: every key now clears and state resets.
        store.failedDeleteKey = nil
        viewModel.signOut()
        #expect(viewModel.isLoading)
        while viewModel.isLoading { await Task.yield() }
        #expect(!viewModel.isAuthenticated)
        #expect(viewModel.userID == nil)
        #expect(viewModel.errorMessage == nil)
        #expect(store.read(key: KeychainHelper.userIDKey) == nil)
        #expect(store.read(key: KeychainHelper.userEmailKey) == nil)
        #expect(store.read(key: KeychainHelper.userNameKey) == nil)
    }

    @Test("relaunch after an interrupted sign-out reopens retained local sidecars")
    func relaunchAfterInterruptedSignOutReopensSidecars() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let owner = "reactivate-owner-\(UUID().uuidString)"
        let suite = "LifecycleSnapshots.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let previousDefaults = SharedSnapshotStore.defaults
        SharedSnapshotStore.defaults = defaults
        defer {
            SharedSnapshotStore.defaults = previousDefaults
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        // Seed through the exact production sidecar assembly under the
        // isolated root, as a live session would hold it.
        let journal = WorkoutSessionStore.production(ownerID: owner, storageRoot: root)
        let presence = PresenceLocalStore(ownerID: owner, baseDirectoryURL: root)
        _ = try await journal.claimEffect(workoutID: "before", key: "completion")
        let record = DailyPresenceRecord(
            dayKey: "2026-11-14", timeZoneIdentifier: "UTC",
            firstOpenDate: Date(timeIntervalSince1970: 1_794_614_400)
        )
        _ = try await presence.save(record, ownerID: owner)

        let store = TestAuthSessionStore()
        store.save(key: KeychainHelper.userIDKey, value: owner)
        store.save(key: KeychainHelper.userEmailKey, value: "a@example.com")
        store.save(key: KeychainHelper.userNameKey, value: "Account A")
        let auth = TestAppleAuthClient(result: makeAuthResult(userID: owner))
        let manager = TestAuthDataSessionManager(ownerID: owner, client: MockCloudKitClient())
        func composition() -> AuthViewModel {
            AuthViewModel(
                authClient: auth,
                sessionStore: store,
                sessionManager: manager,
                destinationClientFactory: { MockCloudKitClient() },
                publicClientFactory: { MockCloudKitClient() },
                localClientFactory: { MockCloudKitClient() },
                guestMigration: { _, _, _, _, _ in throw DataError.lifecycleFrozen },
                presenceCleanup: { _ in
                    Issue.record("Sign-out must freeze, not purge, retained sidecars")
                },
                localFreeze: { requested in
                    #expect(requested == owner)
                    try await AuthViewModel.defaultLocalFreeze(
                        ownerID: requested, storageRoot: root
                    )
                },
                localReopen: { requested in
                    #expect(requested == owner)
                    try await AuthViewModel.defaultLocalReopen(
                        ownerID: requested, storageRoot: root
                    )
                },
                restoreSessionOnInit: false
            )
        }

        // The first Keychain deletion fails: the freeze is durable and the
        // session stays authenticated, as after an interrupted sign-out.
        let signingOut = composition()
        signingOut.isAuthenticated = true
        signingOut.userID = owner
        store.failedDeleteKey = KeychainHelper.userIDKey
        signingOut.signOut()
        #expect(signingOut.isLoading)
        while signingOut.isLoading { await Task.yield() }
        #expect(signingOut.isAuthenticated)
        #expect(store.read(key: KeychainHelper.userIDKey) == owner)
        do {
            _ = try await WorkoutSessionStore.production(ownerID: owner, storageRoot: root)
                .claimEffect(workoutID: "frozen", key: "completion")
            Issue.record("The interrupted sign-out must leave a durable freeze")
        } catch DataError.lifecycleFrozen {
            // Expected: credentials survived, so relaunch restores the account.
        }

        // Relaunch: the stored session must reopen its own sidecars.
        store.failedDeleteKey = nil
        let relaunched = composition()
        await relaunched.restoreSession()
        #expect(relaunched.isAuthenticated)
        #expect(relaunched.userID == owner)

        let reopenedJournal = WorkoutSessionStore.production(ownerID: owner, storageRoot: root)
        _ = try await reopenedJournal.claimEffect(workoutID: "after", key: "completion")
        _ = try await PresenceLocalStore(ownerID: owner, baseDirectoryURL: root)
            .save(record, ownerID: owner)
        let snapshot = try await reopenedJournal.snapshot()
        #expect(snapshot.completionClaims.count == 2)

        // The pre-relaunch handle keeps its old generation and stays fenced.
        do {
            _ = try await journal.claimEffect(workoutID: "stale", key: "completion")
            Issue.record("A handle from the interrupted session must not revive")
        } catch DataError.lifecycleFrozen {
            // A reopen must not revive any previously opened handle.
        }
    }

    @Test("restore owns the auth operation until delayed credential checks finish")
    func restoreExcludesSignOutAndDeletion() async throws {
        let gate = AuthSuspensionGate()
        let sessionStore = TestAuthSessionStore()
        sessionStore.save(key: KeychainHelper.userIDKey, value: "account-a")
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(markerProbe: { true })
        let manager = TestAuthDataSessionManager(ownerID: "signed-out", client: source)
        let auth = TestAppleAuthClient(result: makeAuthResult(), credentialGate: gate)
        let viewModel = makeViewModel(authClient: auth, sessionStore: sessionStore,
                                      sessionManager: manager, source: source, destination: destination)
        let restore = Task { await viewModel.restoreSession() }
        await gate.waitUntilEntered()
        #expect(viewModel.isLoading)
        viewModel.signOut()
        await viewModel.deleteAccount()
        await viewModel.signInWithApple()
        #expect(sessionStore.read(key: AuthViewModel.pendingAccountDeletionKey) == nil)
        #expect(await auth.signOutCount == 0)
        #expect(await auth.signInCount == 0)
        await gate.release()
        await restore.value
        #expect(manager.session.ownerID == "account-a")
        #expect(!viewModel.isLoading)
    }

    @Test("guest restore reopens isolated sidecars before migrating legacy presence")
    func guestRestoreAfterInterruptedSignOutUsesIsolatedLegacyPresenceRoot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "guest-restore-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let previousDefaults = SharedSnapshotStore.defaults
        SharedSnapshotStore.defaults = defaults
        defer {
            SharedSnapshotStore.defaults = previousDefaults
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        let owner = AuthViewModel.guestUserID
        let legacyURL = root
            .appendingPathComponent("SundeeFundee", isDirectory: true)
            .appendingPathComponent("daily-presence.json")
        try FileManager.default.createDirectory(
            at: legacyURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let legacyRecord = DailyPresenceRecord(
            dayKey: "2026-11-14",
            timeZoneIdentifier: "UTC",
            firstOpenDate: Date(timeIntervalSince1970: 1_794_614_400)
        )
        let legacyEncoder = JSONEncoder()
        legacyEncoder.dateEncodingStrategy = .iso8601
        let encodedRecord = try legacyEncoder.encode(legacyRecord)
        let records = try #require(
            JSONSerialization.jsonObject(with: encodedRecord) as? [String: Any]
        )
        let legacyEnvelope: [String: Any] = [
            "ownerID": "",
            "records": [records],
            "pendingRevisions": [:],
            "nextRevision": 1
        ]
        try JSONSerialization.data(withJSONObject: legacyEnvelope)
            .write(to: legacyURL, options: .atomic)

        // Model a sidecar freeze left by sign-out before its Keychain cleanup
        // was interrupted. Both production file stores use only this test root.
        try await AuthViewModel.defaultLocalFreeze(ownerID: owner, storageRoot: root)
        let sessionStore = TestAuthSessionStore()
        sessionStore.save(key: KeychainHelper.userIDKey, value: owner)
        let client = MockCloudKitClient()
        let manager = TestAuthDataSessionManager(ownerID: "signed-out", client: client)
        let viewModel = AuthViewModel(
            authClient: TestAppleAuthClient(result: makeAuthResult(userID: owner)),
            sessionStore: sessionStore,
            sessionManager: manager,
            destinationClientFactory: { client },
            localClientFactory: { client },
            guestMigration: { _, _, _, _, _ in throw DataError.lifecycleFrozen },
            presenceCleanup: { _ in },
            localReopen: { requestedOwner in
                try await AuthViewModel.defaultLocalReopen(
                    ownerID: requestedOwner,
                    storageRoot: root
                )
            },
            legacyPresenceMigration: { requestedOwner in
                try await AuthViewModel.migrateLegacyPresenceIfNeeded(
                    to: PresenceLocalStore(ownerID: requestedOwner, baseDirectoryURL: root),
                    ownerID: requestedOwner,
                    storageRoot: root
                )
            },
            restoreSessionOnInit: false
        )

        await viewModel.restoreSession()

        #expect(viewModel.isAuthenticated)
        #expect(viewModel.isGuest)
        #expect(viewModel.userID == owner)
        #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
        let restored = try await PresenceLocalStore(ownerID: owner, baseDirectoryURL: root)
            .load(ownerID: owner)
        #expect(restored.map(\.dayKey) == ["2026-11-14"])
        let nextRecord = DailyPresenceRecord(
            dayKey: "2026-11-15",
            timeZoneIdentifier: "UTC",
            firstOpenDate: Date(timeIntervalSince1970: 1_794_700_800)
        )
        _ = try await PresenceLocalStore(ownerID: owner, baseDirectoryURL: root)
            .save(nextRecord, ownerID: owner)
    }

    @Test("orphaned cached profile fields are cleared before another subject signs in")
    func partialSignOutCacheCleanupPreventsCrossSubjectInheritance() async {
        let sessionStore = TestAuthSessionStore()
        sessionStore.save(key: AuthViewModel.profileOwnerKey, value: "account-a")
        sessionStore.save(key: KeychainHelper.userEmailKey, value: "a@example.com")
        sessionStore.save(key: KeychainHelper.userNameKey, value: "Account A")
        let client = MockCloudKitClient()
        let manager = TestAuthDataSessionManager(ownerID: "signed-out", client: client)
        let viewModel = AuthViewModel(
            authClient: TestAppleAuthClient(result: makeAuthResult(userID: "account-b")),
            sessionStore: sessionStore,
            sessionManager: manager,
            destinationClientFactory: { client },
            localClientFactory: { client },
            guestMigration: { _, _, _, _, _ in throw DataError.lifecycleFrozen },
            presenceCleanup: { _ in },
            restoreSessionOnInit: false
        )

        // This is the residue when resetState deleted userID and was
        // interrupted before its remaining profile-cache deletions.
        await viewModel.restoreSession()
        #expect(sessionStore.read(key: AuthViewModel.profileOwnerKey) == nil)
        #expect(sessionStore.read(key: KeychainHelper.userEmailKey) == nil)
        #expect(sessionStore.read(key: KeychainHelper.userNameKey) == nil)
        #expect(viewModel.userEmail == nil)
        #expect(viewModel.userName == nil)

        await viewModel.signInWithApple()
        #expect(viewModel.userID == "account-b")
        #expect(viewModel.userEmail == "avery@example.com")
        #expect(viewModel.userName == "Avery")
        #expect(sessionStore.read(key: AuthViewModel.profileOwnerKey) == "account-b")
    }

    @Test("corrupt migration marker cannot be bypassed by guest entry")
    func corruptMigrationBlocksGuestEntry() {
        let store = TestAuthSessionStore()
        store.save(key: AuthViewModel.pendingGuestMigrationKey, value: "corrupt")
        let source = MockCloudKitClient()
        let manager = TestAuthDataSessionManager(ownerID: "signed-out", client: source)
        let viewModel = makeViewModel(
            authClient: TestAppleAuthClient(result: makeAuthResult()), sessionStore: store,
            sessionManager: manager, source: source,
            destination: LifecycleDestinationClient(markerProbe: { true }))
        viewModel.continueAsGuest()
        #expect(!viewModel.isAuthenticated)
        #expect(manager.session.ownerID == "signed-out")
        #expect(viewModel.errorMessage != nil)
    }

    @Test("direct Apple conversion marks migration pending before upload and activates after success")
    func directGuestConversionActivatesOnlyAfterMigration() async throws {
        let sessionStore = TestAuthSessionStore()
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(
            markerProbe: {
                sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) != nil
            }
        )
        let sessionManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient(),
            activationProbe: { ownerID in
                ownerID != "account-a"
                    || source.recordCount(for: "Workout") == 0
            }
        )
        let authClient = TestAppleAuthClient(result: makeAuthResult())
        try await source.save(makeWorkout(), recordType: "Workout")
        let viewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: sessionManager,
            source: source,
            destination: destination
        )

        viewModel.continueAsGuest()
        await viewModel.signInWithApple()

        let signOutCount = await authClient.signOutCount
        #expect(signOutCount == 0)
        #expect(destination.markerWasPresentAtFirstSave)
        #expect(source.recordCount(for: "Workout") == 0)
        #expect(destination.recordCount(for: "Workout") == 1)
        #expect(sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) == nil)
        #expect(sessionStore.read(key: KeychainHelper.userIDKey) == "account-a")
        #expect(sessionManager.session.ownerID == "account-a")
        #expect(sessionManager.accountActivationWasSafe)
        #expect(viewModel.userID == "account-a")
        #expect(viewModel.isAuthenticated)
        #expect(!viewModel.isGuest)
    }

    @Test("failed conversion stays guest and relaunch retries before account activation")
    func failedGuestConversionResumesOnRelaunch() async throws {
        let sessionStore = TestAuthSessionStore()
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(
            failWorkoutSaves: true,
            markerProbe: {
                sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) != nil
            }
        )
        let firstSessionManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient(),
            activationProbe: { ownerID in
                ownerID != "account-a"
                    || source.recordCount(for: "Workout") == 0
            }
        )
        let authClient = TestAppleAuthClient(result: makeAuthResult())
        try await source.save(makeWorkout(), recordType: "Workout")
        let firstViewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: firstSessionManager,
            source: source,
            destination: destination
        )

        firstViewModel.continueAsGuest()
        await firstViewModel.signInWithApple()

        #expect(destination.markerWasPresentAtFirstSave)
        #expect(sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) != nil)
        #expect(sessionStore.read(key: KeychainHelper.userIDKey) == AuthViewModel.guestUserID)
        #expect(firstSessionManager.session.ownerID == AuthViewModel.guestUserID)
        #expect(firstViewModel.userID == AuthViewModel.guestUserID)
        #expect(firstViewModel.isGuest)
        #expect(source.recordCount(for: "Workout") == 1)
        #expect(destination.recordCount(for: "Workout") == 0)

        // Simulate interruption after a destination credential was persisted.
        // The durable migration marker must still take precedence on launch.
        _ = sessionStore.save(
            key: KeychainHelper.userIDKey,
            value: "account-a"
        )
        destination.failWorkoutSaves = false
        let restoredSessionManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient(),
            activationProbe: { ownerID in
                ownerID != "account-a"
                    || source.recordCount(for: "Workout") == 0
            }
        )
        let restoredViewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: restoredSessionManager,
            source: source,
            destination: destination
        )

        await restoredViewModel.restoreSession()

        #expect(source.recordCount(for: "Workout") == 0)
        #expect(destination.recordCount(for: "Workout") == 1)
        #expect(sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) == nil)
        #expect(sessionStore.read(key: KeychainHelper.userIDKey) == "account-a")
        #expect(restoredSessionManager.session.ownerID == "account-a")
        #expect(restoredSessionManager.accountActivationWasSafe)
        #expect(restoredViewModel.userID == "account-a")
        #expect(restoredViewModel.isAuthenticated)
        #expect(!restoredViewModel.isGuest)
    }

    @Test("guest conversion reopens a destination frozen by an earlier sign-out")
    func guestConversionReopensFrozenDestination() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let suite = "conversion-frozen-destination-\(UUID().uuidString)"
        let guestOwner = AuthViewModel.guestUserID
        let destinationOwner = "account-a"
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let snapshotSuite = "LifecycleSnapshots.\(UUID().uuidString)"
        let snapshotDefaults = try #require(UserDefaults(suiteName: snapshotSuite))
        let previousSnapshotDefaults = SharedSnapshotStore.defaults
        SharedSnapshotStore.defaults = snapshotDefaults
        defer {
            SharedSnapshotStore.defaults = previousSnapshotDefaults
            snapshotDefaults.removePersistentDomain(forName: snapshotSuite)
        }

        // Seed the guest through the exact production sidecar assembly.
        let source = Self.freshLocalClient(suite: suite)
        try await source.save(makeWorkout(), recordType: "Workout")
        let sourceJournal = WorkoutSessionStore.production(
            ownerID: guestOwner, storageRoot: root
        )
        _ = try await sourceJournal.claimEffect(workoutID: "guest-workout", key: "completion")
        let record = DailyPresenceRecord(
            dayKey: "2026-11-14", timeZoneIdentifier: "UTC",
            firstOpenDate: Date(timeIntervalSince1970: 1_794_614_400)
        )
        _ = try await PresenceLocalStore(ownerID: guestOwner, baseDirectoryURL: root)
            .save(record, ownerID: guestOwner)

        // The destination account signed out earlier on this device; its
        // sidecars are still frozen.
        try await AuthViewModel.defaultLocalFreeze(
            ownerID: destinationOwner, storageRoot: root
        )
        do {
            _ = try await WorkoutSessionStore.production(
                ownerID: destinationOwner, storageRoot: root
            ).claimEffect(workoutID: "pre", key: "completion")
            Issue.record("The destination must still be frozen before conversion")
        } catch DataError.lifecycleFrozen {}

        let store = TestAuthSessionStore()
        let destination = MockCloudKitClient()
        let manager = TestAuthDataSessionManager(ownerID: guestOwner, client: source)
        let auth = TestAppleAuthClient(result: makeAuthResult(userID: destinationOwner))
        let viewModel = AuthViewModel(
            authClient: auth,
            sessionStore: store,
            sessionManager: manager,
            destinationClientFactory: { destination },
            publicClientFactory: { MockCloudKitClient() },
            localClientFactory: { source },
            guestMigration: { source, destination, sourceOwnerID, destinationOwnerID, progress in
                try await AuthViewModel.defaultGuestMigration(
                    source: source,
                    destination: destination,
                    sourceOwnerID: sourceOwnerID,
                    destinationOwnerID: destinationOwnerID,
                    progress: progress,
                    storageRoot: root
                )
            },
            presenceCleanup: { _ in },
            localFreeze: { owner in
                try await AuthViewModel.defaultLocalFreeze(ownerID: owner, storageRoot: root)
            },
            localReopen: { owner in
                try await AuthViewModel.defaultLocalReopen(ownerID: owner, storageRoot: root)
            },
            restoreSessionOnInit: false
        )
        viewModel.isGuest = true
        viewModel.isAuthenticated = true
        viewModel.userID = guestOwner

        await viewModel.signInWithApple()

        #expect(store.read(key: AuthViewModel.pendingGuestMigrationKey) == nil)
        #expect(viewModel.userID == destinationOwner)
        #expect(viewModel.isAuthenticated)
        #expect(!viewModel.isGuest)
        #expect(destination.recordCount(for: "Workout") == 1)
        #expect(destination.recordCount(for: "UserData") == 1)

        // The destination sidecars are writable again after conversion.
        _ = try await WorkoutSessionStore.production(
            ownerID: destinationOwner, storageRoot: root
        ).claimEffect(workoutID: "after", key: "completion")
        _ = try await PresenceLocalStore(ownerID: destinationOwner, baseDirectoryURL: root)
            .save(record, ownerID: destinationOwner)

        // The migrated guest sidecars stay frozen.
        do {
            _ = try await sourceJournal.claimEffect(workoutID: "late", key: "completion")
            Issue.record("Migrated guest sidecars must stay frozen")
        } catch DataError.lifecycleFrozen {}
    }

    @Test("legacy pending marker without a phase still resumes migration")
    func legacyPendingMarkerResumesMigration() async throws {
        let sessionStore = TestAuthSessionStore()
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(
            failWorkoutSaves: true,
            markerProbe: {
                sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) != nil
            }
        )
        let firstSessionManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient()
        )
        let authClient = TestAppleAuthClient(result: makeAuthResult())
        try await source.save(makeWorkout(), recordType: "Workout")
        let firstViewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: firstSessionManager,
            source: source,
            destination: destination
        )
        firstViewModel.continueAsGuest()
        await firstViewModel.signInWithApple()

        let encoded = try #require(
            sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey)
        )
        let data = try #require(encoded.data(using: .utf8))
        var legacyJSON = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        legacyJSON.removeValue(forKey: "phase")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyJSON)
        let legacyEncoded = try #require(
            String(data: legacyData, encoding: .utf8)
        )
        _ = sessionStore.save(
            key: AuthViewModel.pendingGuestMigrationKey,
            value: legacyEncoded
        )

        destination.failWorkoutSaves = false
        let restoredSessionManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient()
        )
        let restoredViewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: restoredSessionManager,
            source: source,
            destination: destination
        )

        await restoredViewModel.restoreSession()

        #expect(destination.recordCount(for: "Workout") == 1)
        #expect(restoredSessionManager.session.ownerID == "account-a")
        #expect(!restoredViewModel.isGuest)
        #expect(sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) == nil)
    }

    @Test("deleting a pending conversion clears guest and Apple data before removing its marker")
    func pendingConversionDeletionCleansBothAccounts() async throws {
        let presenceDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: presenceDirectory) }

        let sessionStore = TestAuthSessionStore()
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(
            failWorkoutSaves: true,
            markerProbe: {
                sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) != nil
            }
        )
        let sessionManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient()
        )
        let authClient = TestAppleAuthClient(result: makeAuthResult())
        let guestPresenceStore = PresenceLocalStore(
            ownerID: AuthViewModel.guestUserID,
            baseDirectoryURL: presenceDirectory
        )
        let destinationPresenceStore = PresenceLocalStore(
            ownerID: "account-a",
            baseDirectoryURL: presenceDirectory
        )
        let presence = DailyPresenceRecord(
            dayKey: "2026-07-26",
            timeZoneIdentifier: "America/New_York",
            firstOpenDate: Date(timeIntervalSince1970: 1_753_528_400)
        )
        _ = try await guestPresenceStore.save(
            presence,
            ownerID: AuthViewModel.guestUserID
        )
        _ = try await destinationPresenceStore.save(
            presence,
            ownerID: "account-a"
        )
        try await source.save(makeWorkout(), recordType: "Workout")
        let viewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: sessionManager,
            source: source,
            destination: destination,
            presenceCleanup: { ownerID in
                try await PresenceLocalStore(
                    ownerID: ownerID,
                    baseDirectoryURL: presenceDirectory
                ).clear(ownerID: ownerID)
            }
        )
        viewModel.continueAsGuest()
        await viewModel.signInWithApple()
        #expect(sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) != nil)
        #expect(destination.recordCount(for: "UserData") == 1)

        await viewModel.deleteAccount()

        let revokeCount = await authClient.revokeCount
        #expect(source.recordCount(for: "Workout") == 0)
        #expect(destination.recordCount(for: "UserData") == 0)
        #expect(
            try await guestPresenceStore.load(
                ownerID: AuthViewModel.guestUserID
            ).isEmpty
        )
        #expect(
            try await destinationPresenceStore.load(ownerID: "account-a").isEmpty
        )
        #expect(revokeCount == 1)
        #expect(sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) == nil)
        #expect(!viewModel.isAuthenticated)
    }

    @Test("account deletion persists intent and resumes before auth is cleared")
    func interruptedAccountDeletionResumesSafely() async throws {
        let previousSnapshotDefaults = SharedSnapshotStore.defaults
        let snapshotSuiteName = "AuthDeletionSnapshots.\(UUID().uuidString)"
        let snapshotDefaults = try #require(UserDefaults(suiteName: snapshotSuiteName))
        SharedSnapshotStore.defaults = snapshotDefaults
        defer {
            SharedSnapshotStore.clear()
            SharedSnapshotStore.defaults = previousSnapshotDefaults
            snapshotDefaults.removePersistentDomain(forName: snapshotSuiteName)
        }
        let sessionStore = TestAuthSessionStore()
        _ = sessionStore.save(key: KeychainHelper.userIDKey, value: "account-a")
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(
            failDeleteAllData: true,
            markerProbe: {
                sessionStore.read(key: AuthViewModel.pendingAccountDeletionKey) != nil
            }
        )
        let publicClient = MockCloudKitClient()
        let inviteTemplate = ChallengeShareTemplate(
            challengeType: .lifetimeVolume,
            title: "Account-owned invite",
            createdByUserID: "account-a"
        )
        try await publicClient.save(
            [
                ChallengeInvite(
                    id: "invite-a",
                    inviteToken: "ACCOUNTAA",
                    template: inviteTemplate,
                    createdByUserID: "account-a"
                ),
                ChallengeInvite(
                    id: "invite-b",
                    inviteToken: "ACCOUNTBB",
                    template: ChallengeShareTemplate(
                        challengeType: .lifetimeVolume,
                        title: "Other account invite",
                        createdByUserID: "account-b"
                    ),
                    createdByUserID: "account-b"
                )
            ],
            recordType: "ChallengeInvite"
        )
        try await publicClient.save(
            [
                ChallengeParticipant(
                    id: "participant-a",
                    inviteToken: "ACCOUNTAA",
                    userID: "account-a"
                ),
                ChallengeParticipant(
                    id: "participant-b",
                    inviteToken: "ACCOUNTBB",
                    userID: "account-b"
                ),
            ],
            recordType: "ChallengeParticipant"
        )
        try await publicClient.save(
            [
                ChallengeReaction(
                    id: "reaction-a",
                    inviteToken: "ACCOUNTAA",
                    userID: "account-a",
                    reaction: "strong"
                ),
                ChallengeReaction(
                    id: "reaction-b",
                    inviteToken: "ACCOUNTBB",
                    userID: "account-b",
                    reaction: "strong"
                ),
            ],
            recordType: "ChallengeReaction"
        )
        try await publicClient.save(
            [
                SocialChallengeProgressSnapshot(
                    id: "progress-a",
                    inviteToken: "ACCOUNTAA",
                    userID: "account-a",
                    accumulatedVolumeLbs: 1_000,
                    percentComplete: 0.5
                ),
                SocialChallengeProgressSnapshot(
                    id: "progress-b",
                    inviteToken: "ACCOUNTBB",
                    userID: "account-b",
                    accumulatedVolumeLbs: 2_000,
                    percentComplete: 0.75
                ),
            ],
            recordType: "SocialChallengeProgressSnapshot"
        )
        try await destination.save(makeWorkout(), recordType: "Workout")
        let sessionManager = TestAuthDataSessionManager(
            ownerID: "account-a",
            client: destination
        )
        let authClient = TestAppleAuthClient(result: makeAuthResult())
        let firstViewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: sessionManager,
            source: source,
            destination: destination,
            publicClient: publicClient
        )

        await firstViewModel.restoreSession()
        SharedSnapshotStore.writeCycle(
            CyclePhaseSnapshot(
                phaseRaw: "luteal",
                cycleDay: 23,
                capturedAt: Date(),
                isSharkWeek: false
            )
        )
        SharedSnapshotStore.writeReadiness(
            DailyReadinessSnapshot(
                stateRaw: "recover",
                totalScore: 42,
                confidenceRaw: "medium",
                modelVersion: "test",
                assessmentDate: Date(),
                capturedAt: Date()
            )
        )
        SharedSnapshotStore.writeNextWorkout(
            NextWorkoutSnapshot(
                workoutName: "Account workout",
                recommendationRaw: "train",
                guidanceDetail: "Snapshot"
            )
        )
        await firstViewModel.deleteAccount()

        #expect(sessionStore.read(key: AuthViewModel.pendingAccountDeletionKey) != nil)
        #expect(sessionStore.read(key: KeychainHelper.userIDKey) == "account-a")
        #expect(destination.recordCount(for: "Workout") == 1)
        #expect(firstViewModel.isAuthenticated)
        #expect(firstViewModel.errorMessage != nil)
        // Privacy projections disappear when deletion begins, even if the
        // remote purge is interrupted and authentication must remain.
        #expect(SharedSnapshotStore.readCycle() == nil)
        #expect(SharedSnapshotStore.readReadiness() == nil)
        #expect(SharedSnapshotStore.readNextWorkout() == nil)

        destination.failDeleteAllData = false
        let restoredManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient()
        )
        let restoredViewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: restoredManager,
            source: source,
            destination: destination,
            publicClient: publicClient
        )
        await restoredViewModel.restoreSession()
        #expect(restoredManager.session.ownerID == "account-a")
        #expect(restoredViewModel.isAuthenticated)
        #expect(restoredViewModel.errorMessage != nil)

        await restoredViewModel.deleteAccount()

        let remainingInvites: [ChallengeInvite] = try await publicClient.fetchAll(
            recordType: "ChallengeInvite"
        )
        let remainingParticipants: [ChallengeParticipant] = try await publicClient.fetchAll(
            recordType: "ChallengeParticipant"
        )
        let remainingReactions: [ChallengeReaction] = try await publicClient.fetchAll(
            recordType: "ChallengeReaction"
        )
        let remainingProgress: [SocialChallengeProgressSnapshot] = try await publicClient.fetchAll(
            recordType: "SocialChallengeProgressSnapshot"
        )
        #expect(destination.recordCount(for: "Workout") == 0)
        #expect(remainingInvites.map(\.id) == ["invite-b"])
        #expect(remainingParticipants.map(\.id) == ["participant-b"])
        #expect(remainingReactions.map(\.id) == ["reaction-b"])
        #expect(remainingProgress.map(\.id) == ["progress-b"])
        #expect(sessionStore.read(key: AuthViewModel.pendingAccountDeletionKey) == nil)
        #expect(sessionStore.read(key: KeychainHelper.userIDKey) == nil)
        #expect(!restoredViewModel.isAuthenticated)
        #expect(restoredViewModel.errorMessage == nil)
        #expect(await authClient.revokeCount == 1)
        #expect(SharedSnapshotStore.readCycle() == nil)
        #expect(SharedSnapshotStore.readReadiness() == nil)
        #expect(SharedSnapshotStore.readNextWorkout() == nil)
    }

    @Test("account deletion resumes after private cleanup and partial public cleanup")
    func accountDeletionResumesAfterPublicCleanupFailure() async throws {
        let sessionStore = TestAuthSessionStore()
        _ = sessionStore.save(key: KeychainHelper.userIDKey, value: "account-a")
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(
            markerProbe: {
                sessionStore.read(key: AuthViewModel.pendingAccountDeletionKey) != nil
            }
        )
        let publicClient = MockCloudKitClient()
        try await publicClient.save(
            [
                ChallengeInvite(
                    id: "owned-invite",
                    inviteToken: "OWNED",
                    template: ChallengeShareTemplate(
                        challengeType: .lifetimeVolume,
                        title: "Owned",
                        createdByUserID: "account-a"
                    ),
                    createdByUserID: "account-a"
                ),
                ChallengeInvite(
                    id: "other-invite",
                    inviteToken: "OTHER",
                    template: ChallengeShareTemplate(
                        challengeType: .lifetimeVolume,
                        title: "Other",
                        createdByUserID: "account-b"
                    ),
                    createdByUserID: "account-b"
                ),
            ],
            recordType: "ChallengeInvite"
        )
        try await publicClient.save(
            ChallengeReaction(
                id: "owned-reaction",
                inviteToken: "OWNED",
                userID: "account-a",
                reaction: "strong"
            ),
            recordType: "ChallengeReaction"
        )
        try await destination.save(makeWorkout(), recordType: "Workout")
        publicClient.setFetchFailure(true, for: "ChallengeReaction")

        let sessionManager = TestAuthDataSessionManager(
            ownerID: "account-a",
            client: destination
        )
        let authClient = TestAppleAuthClient(result: makeAuthResult())
        let firstViewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: sessionManager,
            source: source,
            destination: destination,
            publicClient: publicClient
        )

        await firstViewModel.restoreSession()
        await firstViewModel.deleteAccount()

        #expect(destination.recordCount(for: "Workout") == 0)
        #expect(sessionStore.read(key: AuthViewModel.pendingAccountDeletionKey) != nil)
        #expect(sessionStore.read(key: KeychainHelper.userIDKey) == "account-a")
        let invitesAfterPartialCleanup: [ChallengeInvite] = try await publicClient.fetchAll(
            recordType: "ChallengeInvite"
        )
        #expect(invitesAfterPartialCleanup.map(\.id) == ["other-invite"])
        #expect(firstViewModel.isAuthenticated)

        publicClient.setFetchFailure(false, for: "ChallengeReaction")
        let restoredManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient()
        )
        let restoredViewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: restoredManager,
            source: source,
            destination: destination,
            publicClient: publicClient
        )

        await restoredViewModel.restoreSession()
        await restoredViewModel.deleteAccount()

        let remainingReactions: [ChallengeReaction] = try await publicClient.fetchAll(
            recordType: "ChallengeReaction"
        )
        #expect(remainingReactions.isEmpty)
        #expect(sessionStore.read(key: AuthViewModel.pendingAccountDeletionKey) == nil)
        #expect(sessionStore.read(key: KeychainHelper.userIDKey) == nil)
        #expect(restoredManager.session.ownerID == "signed-out")
        #expect(!restoredViewModel.isAuthenticated)
    }

    @Test("pending marker survives destination cleanup failure")
    func pendingConversionDeletionRetainsMarkerWhenDestinationFails() async throws {
        let sessionStore = TestAuthSessionStore()
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(
            failWorkoutSaves: true,
            failDeleteAllData: true,
            markerProbe: {
                sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) != nil
            }
        )
        let sessionManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient()
        )
        let authClient = TestAppleAuthClient(result: makeAuthResult())
        try await source.save(makeWorkout(), recordType: "Workout")
        let viewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: sessionManager,
            source: source,
            destination: destination
        )
        viewModel.continueAsGuest()
        await viewModel.signInWithApple()

        await viewModel.deleteAccount()

        let revokeCount = await authClient.revokeCount
        #expect(destination.recordCount(for: "UserData") == 1)
        #expect(revokeCount == 0)
        #expect(sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) != nil)
        #expect(pendingPhase(in: sessionStore) == "deleting")
        #expect(viewModel.isAuthenticated)
        #expect(viewModel.errorMessage != nil)

        let restoredSessionManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient()
        )
        let restoredViewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: restoredSessionManager,
            source: source,
            destination: destination
        )

        await restoredViewModel.restoreSession()

        #expect(destination.recordCount(for: "UserData") == 1)
        #expect(restoredSessionManager.session.ownerID == AuthViewModel.guestUserID)
        #expect(restoredViewModel.isGuest)
        #expect(restoredViewModel.errorMessage != nil)
        #expect(sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) != nil)

        let signInCountBeforeRetry = await authClient.signInCount
        await restoredViewModel.signInWithApple()
        let signInCountAfterRetry = await authClient.signInCount

        #expect(signInCountAfterRetry == signInCountBeforeRetry)
        #expect(destination.recordCount(for: "UserData") == 1)
        #expect(restoredSessionManager.session.ownerID == AuthViewModel.guestUserID)
        #expect(restoredViewModel.isGuest)
        #expect(pendingPhase(in: sessionStore) == "deleting")
    }

    @Test("pending conversion deletion finishes when Apple access cannot be revoked")
    func pendingConversionDeletionFinishesWithoutRevocation() async throws {
        let sessionStore = TestAuthSessionStore()
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(
            failWorkoutSaves: true,
            markerProbe: {
                sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) != nil
            }
        )
        let sessionManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient()
        )
        let authClient = TestAppleAuthClient(
            result: makeAuthResult(),
            failRevocation: true
        )
        try await source.save(makeWorkout(), recordType: "Workout")
        let viewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: sessionManager,
            source: source,
            destination: destination
        )
        viewModel.continueAsGuest()
        await viewModel.signInWithApple()

        await viewModel.deleteAccount()

        let revokeCount = await authClient.revokeCount
        #expect(destination.recordCount(for: "UserData") == 0)
        #expect(revokeCount == 1)
        #expect(sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) == nil)
        #expect(!viewModel.isAuthenticated)
        #expect(viewModel.errorMessage == nil)
        #expect(viewModel.accountDeletionNotice == .completedRemoveAppleAccess)
    }

    @Test(
        "pending deletion authorization failure leaves every store untouched",
        arguments: [
            PendingDeletionAuthorizationFailure.wrongUser,
            .cancelled,
        ]
    )
    func pendingDeletionAuthorizationFailureIsNonDestructive(
        _ failure: PendingDeletionAuthorizationFailure
    ) async throws {
        let presenceDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: presenceDirectory) }

        let sessionStore = TestAuthSessionStore()
        let source = MockCloudKitClient()
        let destination = LifecycleDestinationClient(
            failWorkoutSaves: true,
            markerProbe: {
                sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) != nil
            }
        )
        let sessionManager = TestAuthDataSessionManager(
            ownerID: "signed-out",
            client: MockCloudKitClient()
        )
        let authClient: TestAppleAuthClient
        switch failure {
        case .wrongUser:
            authClient = TestAppleAuthClient(
                result: makeAuthResult(),
                reauthenticationResult: makeAuthResult(userID: "account-b")
            )
        case .cancelled:
            authClient = TestAppleAuthClient(
                result: makeAuthResult(),
                reauthenticationError: .cancelled
            )
        }
        let guestPresenceStore = PresenceLocalStore(
            ownerID: AuthViewModel.guestUserID,
            baseDirectoryURL: presenceDirectory
        )
        let destinationPresenceStore = PresenceLocalStore(
            ownerID: "account-a",
            baseDirectoryURL: presenceDirectory
        )
        let presence = DailyPresenceRecord(
            dayKey: "2026-07-26",
            timeZoneIdentifier: "America/New_York",
            firstOpenDate: Date(timeIntervalSince1970: 1_753_528_400)
        )
        _ = try await guestPresenceStore.save(
            presence,
            ownerID: AuthViewModel.guestUserID
        )
        _ = try await destinationPresenceStore.save(
            presence,
            ownerID: "account-a"
        )
        try await source.save(makeWorkout(), recordType: "Workout")
        let viewModel = makeViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: sessionManager,
            source: source,
            destination: destination,
            presenceCleanup: { ownerID in
                try await PresenceLocalStore(
                    ownerID: ownerID,
                    baseDirectoryURL: presenceDirectory
                ).clear(ownerID: ownerID)
            }
        )
        viewModel.continueAsGuest()
        await viewModel.signInWithApple()
        #expect(destination.recordCount(for: "UserData") == 1)

        await viewModel.deleteAccount()

        let revokeCount = await authClient.revokeCount
        #expect(source.recordCount(for: "Workout") == 1)
        #expect(destination.recordCount(for: "UserData") == 1)
        #expect(
            try await guestPresenceStore.load(
                ownerID: AuthViewModel.guestUserID
            ) == [presence]
        )
        #expect(
            try await destinationPresenceStore.load(ownerID: "account-a")
                == [presence]
        )
        #expect(revokeCount == 0)
        #expect(pendingPhase(in: sessionStore) == "deleting")
        #expect(viewModel.isAuthenticated)
        #expect(viewModel.errorMessage != nil)
    }

    private nonisolated static func localClient(suite: String) throws -> LocalDataClient {
        guard let defaults = UserDefaults(suiteName: suite) else { throw WorkoutStoreError.unavailable }
        return LocalDataClient(userDefaults: defaults)
    }

    private nonisolated static func freshLocalClient(suite: String) -> LocalDataClient {
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return LocalDataClient(userDefaults: defaults)
    }

    private func makeViewModel(
        authClient: TestAppleAuthClient,
        sessionStore: TestAuthSessionStore,
        sessionManager: TestAuthDataSessionManager,
        source: MockCloudKitClient,
        destination: LifecycleDestinationClient,
        publicClient: MockCloudKitClient = MockCloudKitClient(),
        presenceCleanup: @escaping @Sendable (String) async throws -> Void = { _ in }
    ) -> AuthViewModel {
        AuthViewModel(
            authClient: authClient,
            sessionStore: sessionStore,
            sessionManager: sessionManager,
            destinationClientFactory: { destination },
            publicClientFactory: { publicClient },
            localClientFactory: { source },
            guestMigration: { source, destination, _, _, progress in
                try await GuestDataMigrator(
                    source: source,
                    destination: destination,
                    progress: progress
                ).migrate()
            },
            presenceCleanup: presenceCleanup,
            restoreSessionOnInit: false
        )
    }

    private func makeAuthResult(userID: String = "account-a") -> AppleAuthResult {
        var name = PersonNameComponents()
        name.givenName = "Avery"
        name.familyName = "Athlete"
        return AppleAuthResult(
            userID: userID,
            email: "avery@example.com",
            fullName: name,
            identityToken: nil,
            authorizationCode: Data("code".utf8),
            authorizedScopes: [.email, .fullName]
        )
    }

    private func makeWorkout() -> Workout {
        Workout(
            id: "guest-workout",
            date: Date(timeIntervalSince1970: 1_753_528_400),
            name: "Guest Session",
            exercises: [],
            duration: 30
        )
    }

    private func pendingPhase(
        in sessionStore: TestAuthSessionStore
    ) -> String? {
        guard let encoded = sessionStore.read(
            key: AuthViewModel.pendingGuestMigrationKey
        ), let data = encoded.data(using: .utf8),
        let json = try? JSONSerialization.jsonObject(with: data)
            as? [String: Any] else {
            return nil
        }
        return json["phase"] as? String
    }

    // MARK: - Default guest migration storage-root injection

    /// The production SQLite URL for an owner under a given storage root, mirroring
    /// `WorkoutSessionStore.workoutURL` so tests can locate injected files without
    /// duplicating the migration assembly itself.
    private nonisolated static func migrationWorkoutURL(root: URL, ownerID: String) -> URL {
        let owner = SHA256.hash(data: Data(ownerID.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent("WorkoutSessions", isDirectory: true)
            .appendingPathComponent("\(owner).sqlite")
    }

    /// Writes an owner-less (legacy) daily-presence envelope, as produced by a
    /// pre-account global cache, to `url`.
    private nonisolated static func writeLegacyPresenceFile(
        at url: URL, id: String, dayKey: String
    ) throws {
        let record: [String: Any] = [
            "actionEvidenceRaw": ["trained"],
            "dateCreated": "2026-03-01T00:00:00Z",
            "dateUpdated": "2026-03-01T00:00:00Z",
            "dayKey": dayKey,
            "firstOpenDate": "2026-03-01T00:00:00Z",
            "id": id,
            "modelVersion": 2,
            "mostRecentOpenDate": "2026-03-01T00:00:00Z",
            "participationLevelRaw": "showedUp",
            "statusRaw": "ready",
            "timeZoneIdentifier": "UTC",
        ]
        let envelope: [String: Any] = [
            "nextRevision": 1,
            "ownerID": "",
            "pendingRevisions": [:],
            "records": [record],
        ]
        let data = try JSONSerialization.data(withJSONObject: envelope)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url)
    }

    @Test("default guest migration without a cleanup receipt recovers and migrates legacy presence")
    func defaultGuestMigrationNoReceiptMigratesLegacyPresence() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "migration-no-receipt-\(UUID().uuidString)"
        let source = Self.freshLocalClient(suite: suite)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let destination = MockCloudKitClient()
        let sourceOwner = "guest-owner"
        let destinationOwner = "account-owner"

        // Model a process interruption after the source sidecars were frozen
        // for migration but before cleanup produced its receipt. Recovery in
        // defaultGuestMigration must reopen these exact production stores.
        try await AuthViewModel.defaultLocalFreeze(ownerID: sourceOwner, storageRoot: root)

        // Seed a legacy (owner-less) presence file under the storage root.
        let legacyURL = root.appendingPathComponent("SundeeFundee", isDirectory: true)
            .appendingPathComponent("daily-presence.json")
        try Self.writeLegacyPresenceFile(at: legacyURL, id: "legacy-1", dayKey: "2026-11-01")

        let destinationPresenceStore = PresenceLocalStore(
            ownerID: destinationOwner, baseDirectoryURL: root
        )
        let result = try await AuthViewModel.defaultGuestMigration(
            source: source,
            destination: destination,
            sourceOwnerID: sourceOwner,
            destinationOwnerID: destinationOwner,
            progress: { _ in },
            storageRoot: root
        )

        // No receipt means interrupted preparation is recovered, legacy presence is
        // discovered, and the migration completes.
        #expect(result.totalCount > 0)
        #expect(result.presencesMigrated == 1)
        // Legacy presence was copied to the destination presence cache.
        let destinationPresences = try await destinationPresenceStore.load(ownerID: destinationOwner)
        #expect(destinationPresences.contains { $0.dayKey == "2026-11-01" })
        // The legacy file was consumed by the migration, not left behind.
        #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
        // The destination workout journal was constructed under the injected root.
        #expect(FileManager.default.fileExists(atPath: Self.migrationWorkoutURL(root: root, ownerID: destinationOwner).path))
        // A cleanup receipt was written so the next migration takes the receipt path.
        #expect(try await source.migrationCleanupReceipt() != nil)
    }

    @Test("default guest migration with a cleanup receipt skips legacy presence migration")
    func defaultGuestMigrationWithReceiptSkipsLegacyMigration() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "migration-receipt-\(UUID().uuidString)"
        let source = Self.freshLocalClient(suite: suite)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let destination = MockCloudKitClient()
        let sourceOwner = "guest-owner"
        let destinationOwner = "account-owner"

        // First migration: no receipt, nothing to migrate → a cleanup receipt is saved.
        _ = try await AuthViewModel.defaultGuestMigration(
            source: source, destination: destination,
            sourceOwnerID: sourceOwner, destinationOwnerID: destinationOwner,
            progress: { _ in }, storageRoot: root)
        #expect(try await source.migrationCleanupReceipt() != nil)

        // Model interruption after the cleanup receipt was persisted but before
        // cleanup finished. Receipt recovery must not reopen either source sidecar.
        let retainedSourceJournal = WorkoutSessionStore.production(
            ownerID: sourceOwner, storageRoot: root
        )
        let retainedSourcePresence = PresenceLocalStore(
            ownerID: sourceOwner, baseDirectoryURL: root
        )
        try await AuthViewModel.defaultLocalFreeze(ownerID: sourceOwner, storageRoot: root)

        // A legacy presence file appears after the receipt already exists.
        let legacyURL = root.appendingPathComponent("SundeeFundee", isDirectory: true)
            .appendingPathComponent("daily-presence.json")
        try Self.writeLegacyPresenceFile(at: legacyURL, id: "legacy-2", dayKey: "2026-11-02")
        let destinationPresenceStore = PresenceLocalStore(
            ownerID: destinationOwner, baseDirectoryURL: root
        )

        // Second migration: receipt present → legacy migration must be skipped.
        _ = try await AuthViewModel.defaultGuestMigration(
            source: source, destination: destination,
            sourceOwnerID: sourceOwner, destinationOwnerID: destinationOwner,
            progress: { _ in }, storageRoot: root)
        #expect(FileManager.default.fileExists(atPath: legacyURL.path))
        let destinationPresences = try await destinationPresenceStore.load(ownerID: destinationOwner)
        #expect(destinationPresences.isEmpty)
        for writer in [
            retainedSourceJournal,
            WorkoutSessionStore.production(ownerID: sourceOwner, storageRoot: root)
        ] {
            do {
                _ = try await writer.claimEffect(workoutID: "late-workout", key: "completion")
                Issue.record("Receipt recovery must not reopen the frozen source journal")
            } catch DataError.lifecycleFrozen {
                // Receipt-backed cleanup keeps the source namespace fenced.
            }
        }
        for writer in [
            retainedSourcePresence,
            PresenceLocalStore(ownerID: sourceOwner, baseDirectoryURL: root)
        ] {
            do {
                _ = try await writer.save(
                    DailyPresenceRecord(
                        dayKey: "2026-11-03",
                        timeZoneIdentifier: "UTC",
                        firstOpenDate: Date(timeIntervalSince1970: 1_794_614_400)
                    ),
                    ownerID: sourceOwner
                )
                Issue.record("Receipt recovery must not reopen the frozen source presence store")
            } catch DataError.lifecycleFrozen {
                // Receipt-backed cleanup keeps the source namespace fenced.
            }
        }
    }

    @Test("default guest migration fails closed on an unreadable cleanup receipt")
    func defaultGuestMigrationFailsOnUnreadableReceipt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "migration-bad-receipt-\(UUID().uuidString)"
        let source = Self.freshLocalClient(suite: suite)
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(Data("not a receipt".utf8), forKey: "guest_migration_cleanup_receipt")
        defer { defaults.removePersistentDomain(forName: suite) }
        let destination = MockCloudKitClient()

        do {
            _ = try await AuthViewModel.defaultGuestMigration(
                source: source, destination: destination,
                sourceOwnerID: "guest-owner", destinationOwnerID: "account-owner",
                progress: { _ in }, storageRoot: root)
            Issue.record("Expected an unreadable receipt to fail the migration.")
        } catch {
            // The receipt read failure propagates before any source cleanup or migration.
        }
    }

    @Test("guest migration is never started while an account deletion is pending")
    func guestMigrationNeverStartedDuringPendingDeletion() async throws {
        let sessionStore = TestAuthSessionStore()
        sessionStore.save(key: KeychainHelper.userIDKey, value: "account-a")
        let intent = #"""
        {"ownerID":"account-a","isGuest":false,"dateCreated":"2026-11-14T00:00:00Z","phase":"deletingData"}
        """#
        sessionStore.save(key: AuthViewModel.pendingAccountDeletionKey, value: intent)
        let destination = MockCloudKitClient()
        let auth = TestAppleAuthClient(result: makeAuthResult(userID: "account-a"))
        let manager = TestAuthDataSessionManager(ownerID: "account-a", client: MockCloudKitClient())
        let counter = GuestMigrationCallCounter()
        let viewModel = AuthViewModel(
            authClient: auth,
            sessionStore: sessionStore,
            sessionManager: manager,
            destinationClientFactory: { destination },
            publicClientFactory: { MockCloudKitClient() },
            localClientFactory: { MockCloudKitClient() },
            guestMigration: { _, _, _, _, _ in
                await counter.increment()
                throw DataError.lifecycleFrozen
            },
            presenceCleanup: { _ in },
            restoreSessionOnInit: false
        )
        await viewModel.signInWithApple()
        #expect(await counter.value == 0)
        #expect(viewModel.errorMessage != nil)
        #expect(sessionStore.read(key: AuthViewModel.pendingAccountDeletionKey) == intent)
        #expect(!viewModel.isAuthenticated)
    }

    @Test("guest migration does not start when the pending marker cannot be saved")
    func guestMigrationDoesNotStartWhenMarkerSaveFails() async throws {
        let sessionStore = TestAuthSessionStore()
        let intent = #"""
        {"sourceOwnerID":"guest-local","destinationUserID":"account-a","email":null,"givenName":null,"familyName":null,"dateCreated":"2026-11-14T00:00:00Z","phase":"migrating"}
        """#
        sessionStore.save(key: AuthViewModel.pendingGuestMigrationKey, value: intent)
        sessionStore.failedSaveKey = AuthViewModel.pendingGuestMigrationKey
        let destination = MockCloudKitClient()
        let auth = TestAppleAuthClient(result: makeAuthResult(userID: "account-a"))
        let manager = TestAuthDataSessionManager(ownerID: "signed-out", client: MockCloudKitClient())
        let counter = GuestMigrationCallCounter()
        let viewModel = AuthViewModel(
            authClient: auth,
            sessionStore: sessionStore,
            sessionManager: manager,
            destinationClientFactory: { destination },
            publicClientFactory: { MockCloudKitClient() },
            localClientFactory: { MockCloudKitClient() },
            guestMigration: { _, _, _, _, _ in
                await counter.increment()
                throw DataError.lifecycleFrozen
            },
            presenceCleanup: { _ in },
            restoreSessionOnInit: false
        )
        await viewModel.signInWithApple()
        #expect(await counter.value == 0)
        #expect(viewModel.errorMessage != nil)
        #expect(sessionStore.read(key: AuthViewModel.pendingGuestMigrationKey) == intent)
        // A marker that cannot be saved is a safe failure: the guest session is
        // not activated and migration never starts.
        #expect(!viewModel.isGuest)
    }
}

private actor GuestMigrationCallCounter {
    private(set) var calls = 0
    func increment() { calls += 1 }
    var value: Int { calls }
}

enum PendingDeletionAuthorizationFailure: Sendable {
    case wrongUser
    case cancelled
}

private final class TestAuthSessionStore: AuthSessionStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    var failedSaveKey: String? {
        get { lock.withLock { saveFailure } }
        set { lock.withLock { saveFailure = newValue } }
    }
    private var saveFailure: String?
    var failedDeleteKey: String? {
        get { lock.withLock { deleteFailure } }
        set { lock.withLock { deleteFailure = newValue } }
    }
    private var deleteFailure: String?

    func read(key: String) -> String? {
        lock.withLock { values[key] }
    }

    @discardableResult
    func save(key: String, value: String) -> Bool {
        lock.withLock {
            guard key != saveFailure else { return false }
            values[key] = value
            return true
        }
    }

    @discardableResult
    func delete(key: String) -> Bool {
        lock.withLock {
            guard key != deleteFailure else { return false }
            values.removeValue(forKey: key)
            return true
        }
    }
}

private final class TestAuthDataSessionManager: AuthDataSessionManaging, @unchecked Sendable {
    private let lock = NSLock()
    private let activationProbe: @Sendable (String) -> Bool
    private var currentSession: DataClientFactory.Session
    private var didActivateAccountSafely = true

    init(
        ownerID: String,
        client: any DataClientProtocol,
        activationProbe: @escaping @Sendable (String) -> Bool = { _ in true }
    ) {
        currentSession = DataClientFactory.Session(ownerID: ownerID, client: client)
        self.activationProbe = activationProbe
    }

    var session: DataClientFactory.Session {
        lock.withLock { currentSession }
    }

    var accountActivationWasSafe: Bool {
        lock.withLock { didActivateAccountSafely }
    }

    func activate(client: any DataClientProtocol, ownerID: String) {
        lock.withLock {
            didActivateAccountSafely = didActivateAccountSafely
                && activationProbe(ownerID)
            currentSession = DataClientFactory.Session(ownerID: ownerID, client: client)
        }
    }
}

private actor TestAppleAuthClient: AppleAuthClientProtocol {
    private let credentialGate: AuthSuspensionGate?
    private let signOutGate: AuthSuspensionGate?
    private let result: AppleAuthResult
    private let failRevocation: Bool
    private let reauthenticationResult: AppleAuthResult?
    private let reauthenticationError: AuthError?
    private let credentialState: AppleCredentialState
    private let credentialLookupFails: Bool
    private let nativeCredentialClient: AppleAuthClient?
    private(set) var signOutCount = 0
    private(set) var revokeCount = 0
    private(set) var signInCount = 0

    init(
        result: AppleAuthResult,
        failRevocation: Bool = false,
        reauthenticationResult: AppleAuthResult? = nil,
        reauthenticationError: AuthError? = nil,
        credentialGate: AuthSuspensionGate? = nil,
        signOutGate: AuthSuspensionGate? = nil,
        credentialState: AppleCredentialState = .authorized,
        credentialLookupFails: Bool = false,
        nativeCredentialClient: AppleAuthClient? = nil
    ) {
        self.result = result
        self.failRevocation = failRevocation
        self.reauthenticationResult = reauthenticationResult
        self.reauthenticationError = reauthenticationError
        self.credentialGate = credentialGate
        self.signOutGate = signOutGate
        self.credentialState = credentialState
        self.credentialLookupFails = credentialLookupFails
        self.nativeCredentialClient = nativeCredentialClient
    }

    func signIn(scopes: AppleAuthScope) async throws -> AppleAuthResult {
        signInCount += 1
        if scopes.isEmpty {
            if let reauthenticationError {
                throw reauthenticationError
            }
            if let reauthenticationResult {
                return reauthenticationResult
            }
        }
        return result
    }

    func getCredentialState(forUserID userID: String) async throws -> AppleCredentialState {
        await credentialGate?.suspend()
        if let nativeCredentialClient {
            return try await nativeCredentialClient.getCredentialState(forUserID: userID)
        }
        if credentialLookupFails { throw AuthError.authorizationFailed(underlying: nil) }
        return credentialState
    }

    func signOut() async {
        signOutCount += 1
        await signOutGate?.suspend()
    }

    func revokeToken(authorizationCode: Data?) async throws {
        revokeCount += 1
        if failRevocation {
            throw AuthError.authorizationFailed(underlying: nil)
        }
    }
}

private actor AuthSuspensionGate {
    private var entered = false
    private var continuation: CheckedContinuation<Void, Never>?
    func suspend() async {
        entered = true
        await withCheckedContinuation { continuation = $0 }
    }
    func waitUntilEntered() async {
        while !entered { await Task.yield() }
    }
    func release() {
        continuation?.resume()
        continuation = nil
    }
}

private final class LifecycleDestinationClient: DataClientProtocol, @unchecked Sendable {
    private let backing = MockCloudKitClient()
    private let lock = NSLock()
    private let markerProbe: @Sendable () -> Bool
    private var hasObservedFirstSave = false
    private var didSeeMarker = false
    private var shouldFailWorkoutSaves: Bool
    private var shouldFailDeleteAllData: Bool

    init(
        failWorkoutSaves: Bool = false,
        failDeleteAllData: Bool = false,
        markerProbe: @escaping @Sendable () -> Bool
    ) {
        shouldFailWorkoutSaves = failWorkoutSaves
        shouldFailDeleteAllData = failDeleteAllData
        self.markerProbe = markerProbe
    }

    var failWorkoutSaves: Bool {
        get { lock.withLock { shouldFailWorkoutSaves } }
        set { lock.withLock { shouldFailWorkoutSaves = newValue } }
    }

    var failDeleteAllData: Bool {
        get { lock.withLock { shouldFailDeleteAllData } }
        set { lock.withLock { shouldFailDeleteAllData = newValue } }
    }

    var markerWasPresentAtFirstSave: Bool {
        lock.withLock { didSeeMarker }
    }

    func recordCount(for recordType: String) -> Int {
        backing.recordCount(for: recordType)
    }

    func fetch<T>(
        recordType: String,
        predicate: NSPredicate,
        sortDescriptors: [NSSortDescriptor]?
    ) async throws -> [T] where T: Decodable & Sendable {
        try await backing.fetch(
            recordType: recordType,
            predicate: predicate,
            sortDescriptors: sortDescriptors
        )
    }

    func save<T>(
        _ records: [T],
        recordType: String
    ) async throws where T: Encodable & Sendable {
        observeFirstSave()
        if recordType == "Workout", failWorkoutSaves {
            throw DataError.networkError(underlying: nil)
        }
        try await backing.save(records, recordType: recordType)
    }

    private func observeFirstSave() {
        lock.withLock {
            if !hasObservedFirstSave {
                hasObservedFirstSave = true
                didSeeMarker = markerProbe()
            }
        }
    }

    func saveFromJSON(
        _ jsonRecords: [Data],
        recordType: String
    ) async throws {
        observeFirstSave()
        if recordType == "Workout", failWorkoutSaves {
            throw DataError.networkError(underlying: nil)
        }
        try await backing.saveFromJSON(jsonRecords, recordType: recordType)
    }

    func delete(
        recordIDs: [CKRecord.ID],
        recordType: String
    ) async throws {
        try await backing.delete(recordIDs: recordIDs, recordType: recordType)
    }

    func deleteAllData() async throws {
        if failDeleteAllData {
            throw DataError.networkError(underlying: nil)
        }
        try await backing.deleteAllData()
    }

}
