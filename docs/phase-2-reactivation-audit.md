# Phase 2 — reactivation, retained services, and production storage-path assembly

2026-11-14; branch `feature/prd-wave-0`; baseline `198c019a`.
Scope: SF-004 lifecycle reactivation and retained local writers, not training
intelligence or release approval. This is a bounded slice, not exhaustive
clearance.

Prior slices: [follow-up audit](phase-2-followup-audit.md), [profile
isolation](phase-2-profile-isolation-audit.md), [native credential
state](phase-2-native-credential-audit.md).

## Findings and repairs

### 1. An interrupted sign-out left a restored account permanently frozen

`resetState` freezes the owner's workout journal and presence cache before
clearing Keychain. If cleanup was interrupted after the freeze (first key
deletion failed, or the process died), the persisted `frozen:` fence survived.
On the next launch `restoreSession` restored the stored account but never
reopened the sidecars. The app looked signed in while every checkpoint,
completion claim, and presence write threw `DataError.lifecycleFrozen` until the
user signed out and back in.

`AuthViewModel` now has an injectable `localReopen` seam mirroring
`localFreeze`. The production convenience initializer supplies
`defaultLocalReopen`, which calls the production `WorkoutSessionStore` /
`PresenceLocalStore` reopen APIs (with an optional isolated `storageRoot` for
tests). Reopen is performed before activation in:

- `restoreSession` for a stored guest session.
- `restoreSession` for a cached signed-in session whose credential state is
  authorized or whose lookup failed (a lookup failure is not revocation
  evidence).
- `signInWithApple` for a non-guest sign-in, now also before the user ID is
  persisted.
- Guest conversion and its relaunch resume, before the destination migrator
  writes presence/journal data.

A reopen failure fails closed: the namespace stays frozen, the session is not
activated, and the user sees an actionable error.

### 2. Converting a guest into a previously signed-out account failed at the destination

If the destination Apple account had signed out on this device, its destination
presence/journal fences were still frozen. `GuestDataMigrator` then failed on
the first destination write, kept the guest session, and left the `.migrating`
marker. Retrying could never succeed without first signing in normally.

The conversion and resume paths now reopen the destination owner's sidecars
before migration. The source guest namespace stays frozen after migration, as
before.

### 3. A forced sign-out did not freeze retained local writers

When restore finds `.revoked`, `.notFound`, or `.transferred`,
`clearSignedInSession` cleared Keychain and snapshots but left the account's
journal and presence cache writable by retained writers. It now freezes the
owner's sidecars first. The next verified sign-in reopens them.

### 4. Tests executed the production default reopen against the real home directory

`signInWithApple` previously called the static production reopen directly. The
test suite therefore created fence files under the workstation's real
`~/Library/Application Support/SundeeFundee/` for owners such as `account-a`
and `account-b`. Reopen is now routed through `localReopen`; the internal test
initializer defaults it to a no-op, and the production convenience initializer
supplies the real assembly. A before/after mtime check confirmed no new writes.

## Failure-first evidence

- `sf-reactivate-red.log`: the restore test failed with
  `DataError.lifecycleFrozen` when the restore reopen was disabled.
- `sf-conversion-red.log`: the guest-conversion test failed with four
  `lifecycleFrozen` issues when the destination reopen was disabled.

Both were enabled regressions after the repair. They are in-process simulations
of relaunch with reconstructed `DataClientFactory`/`AuthViewModel` instances,
not real process termination or device interruption.

## New coverage

`AuthViewModelTests` additionally covers:

- An interrupted sign-out (first Keychain deletion fails, freeze persists, the
  session stays authenticated) followed by a reconstructed relaunch whose
  restore reopens production-assembly sidecars; a pre-relaunch handle stays
  fenced by the new generation.
- Guest conversion into a destination frozen by an earlier sign-out, using the
  production `defaultGuestMigration`/`defaultLocalFreeze`/`defaultLocalReopen`
  assemblies under an isolated storage root; the source guest sidecar remains
  frozen.

`LifecycleSafetyTests` additionally covers the intent-style direct
`writeActiveWorkoutState` producer (the Watch/App Intent path) being blocked by
the persisted freeze and allowed again after an explicit account session.

## Verification

Tested source candidate: `198c019a` plus the five source/test changes in this
slice. Temporary logs use prefix `sf-reactivate-` under
`/private/var/folders/cl/4_skkqc94qscf3259qh4bpfc0000gn/T/opencode/`.

- Package suite: **1,144 XCTest reported, 1 skipped, 0 failures**; **294 Swift
  Testing reported**, passed. Count/floor gates passed.
- All **12 CI gate regressions** and local lifecycle/schema parity passed.
- SwiftLint: **539 violations, 0 serious** (the pre-existing count, not a
  warning-free claim).
- Simulator build succeeded with isolated simulator
  `EA3CAB79-BCA1-4D45-89EF-3893AF71E1DA` and a separate derived-data path.
  Two inherited test invocations still target
  `9F5BAB4C-482C-41BA-811B-9D14B3185822`; neither was terminated.
- Working-tree project/scheme parity reports only the unrelated modified
  `SundeeFundeeWatch.xcscheme`, which is preserved. No source change touches
  `project.yml` or the project file.

## Still unverified / open

- No real process kill, device interruption, or cross-device acceptance was
  performed; in-process reconstruction is not the same.
- App Group `UserDefaults` is shared with the Watch and widgets, but
  `LocalFileOperationLocks`/`FileLifecycleFence` only serialize within one
  process. `writeActiveWorkoutState` from the Watch/App Intent process checks
  only the in-process cached freeze key; cross-process visibility timing is not
  proven by an in-process test.
- The workout journal and presence cache live in the main app container, not an
  App Group; the Watch does not open them, so no cross-process SQLite race is
  claimed either way.
- Guest restore after an interrupted sign-out uses the same `localReopen` seam.
  Its isolated-root test was added in the follow-up below, including the legacy
  presence migration path.
- Cross-device resurrection without tombstones, automatic Apple revocation, and
  the separate real-account acceptance procedure remain open.
- **SF-004 remains incomplete and the app is not release-approved.**

## Follow-up: guest restore, partial Keychain cleanup, and process boundary

The guest restore branch previously called legacy presence migration with its
implicit production path. `AuthViewModel` now injects that migration operation:
the public production assembly still selects the normal cache path (or its
configured migration root), while the test supplies a temporary root. The new
test freezes the guest sidecars, restores the retained guest session, migrates a
legacy presence record, and verifies a subsequent local write. This closes the
specific isolated-root coverage gap; it does not simulate process termination.

Keychain cleanup removes `userID` before email/name/profile-owner fields. An
interruption at that boundary can leave the latter values without a stored
subject. The profile-owner binding already prevents those fields from being
restored or inherited by another Apple subject. Restore now also best-effort
deletes orphaned cached profile values when there is no stored user ID, reducing
stale PII retention. If a Keychain delete itself continues to fail, the values
may remain, but have no active subject binding and are not exposed as the
restored profile. A regression seeds this residue, restores, and signs in as a
different subject.

The app/extension/Watch file-operation review remains a boundary finding, not a
cross-process repair. Workout journal and presence sidecars are in the app
container; `LocalFileOperationLocks` and `FileLifecycleFence` coordinate only
inside one process. Shared snapshot values use the App Group suite, and the
Watch `CompleteSetAppIntent` / `AddRestAppIntent` read-modify-write
`activeWorkoutState` without a session token. `SharedSnapshotStore.sessionLock`
and its cached freeze state are process-local, so an intent in another process
may race freeze/clear or act on stale snapshot state. No cross-process atomicity,
Watch acceptance, or device acceptance is established here. Stale account-a /
account-b `.lifecycle` files under the developer home were not removed; they are
outside the repository and require explicit user approval before deletion.

Follow-up verification: `swift test --filter AuthViewModelTests` passed all 34
tests in the package target. `swiftlint --config .swiftlint.yml` passed with 539
existing violations and 0 serious issues. No simulator or hosted tests were run.
These local tests do not close SF-004 or release approval.

The no-receipt `defaultGuestMigration` regression now starts with both production
sidecar fences durably frozen under its isolated storage root, as after
interrupted migration preparation. Successful migration and legacy-presence
transfer demonstrate that this assembly recovered those fences before use. Its
filtered package test passed after the change. This remains an in-process
assembly test; it does not establish process-termination or cross-process
recovery behavior.

The receipt-present production migration regression now also freezes both source
sidecars after receipt persistence, then retries migration. Retained and newly
constructed journal/presence writers remain fenced afterward, while the late
legacy-presence file is still skipped. This covers the in-process
receipt-before-cleanup recovery boundary; it does not prove process-kill,
cross-process, or device behavior.
