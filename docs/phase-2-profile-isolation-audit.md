# Phase 2 — account-profile isolation and activation recovery

2026-11-14; branch `feature/prd-wave-0`; baseline `d1f2beb4`.
Scope: SF-003/SF-004 account isolation and recovery, not training intelligence.

Subsequent slice: [Native credential-state and deletion fencing](phase-2-native-credential-audit.md)
repairs the unsupported native-state finding below and adds real-local sidecar
composition for canceled/failed deletion reauthorization. This report's
verification snapshot remains historical.

## Finding and repair

Independent review of `AuthViewModel` found that name/email fallback trusted
unscoped Keychain fields even when signing in with a different Apple subject.
A failed/partial sign-out or direct account switch could display A's fields
under B; guest promotion could also persist the fallback name to B's profile.
Existing tests only used one subject with populated Apple fields.

`sf-phase2-isolation-red.log` reproduces nine failed assertions in two tests:
B inherited A's name/email immediately and after relaunch, and failed profile
removal did not prevent committing B's subject/session.

The cache now has an explicit subject binding. Before updating fields the
binding becomes invalid; only a fully successful field write/removal binds it.
The subject write follows that profile commit. A crash or Keychain failure
cannot make a partial profile appear to belong to the stored session. Legacy
caches remain readable for their original stored subject. Restore filters cached
fields by subject; cleanup includes the binding. No CloudKit schema is changed.

## New automated coverage

`AuthViewModelTests` now additionally covers:

- Cross-subject name/email absence, cleanup failure, and relaunch isolation.
- Failed subject persistence after a profile write, without activating B or
  restoring B's profile into A.
- Migration activation failure at subject save and pending-marker removal;
  retained recovery markers and repeat stable destination records.
- Auth + real `LocalDataClient` + `GuestDataMigrator` + file-backed SQLite and
  presence stores: successful transfer/cleanup, failed activation, then a newly
  constructed auth/local-client composition resumes the receipt. Workout IDs,
  completion claims and presence survive; old guest journal writers stay fenced.
  Both activation-failure boundaries are exercised.
- Data-deleted intent with authorized/transferred/revoked/not-found states and
  unavailable credential lookup. Only revoked/not-found bypass reauthorization;
  mocked revocation failure retains intent in the other cases.

These tests use isolated defaults/files and mocked Apple/remote services.
The composition test uses the actual migrator, but explicitly supplies isolated
storage URLs; it does **not** execute `defaultGuestMigration`'s production-path
preparation recovery, legacy presence discovery, or the live factory's queue
installation. No real account deletion or revocation acceptance is implied.

## Remaining executable work and blockers

This is a bounded audit slice, **not an exhaustive lifecycle clearance**.
Further independently executable work remains; it is not all environment-blocked:

0. **Repaired in the subsequent [native-state slice](phase-2-native-credential-audit.md),
   not in this historical slice:** the native credential
   adapter in `AppleAuthClient.getCredentialState` maps `@unknown default` to
   `.notFound`. A future native state could therefore be mistaken for revocation
   proof by a data-deleted retry. Extract the native-state mapping into a
   testable boundary, reproduce with an unknown raw value, then make unsupported
   states throw a lookup failure. The new unavailable-state tests inject an
   error at the protocol boundary; they do not cover this adapter branch.
1. Add isolated storage-root injection around the default auth migration assembly,
   then exercise interrupted preparation/no-receipt versus receipt cleanup through
   that exact production assembly. Preserve the rule that deletion cannot be
   reopened by migration recovery.
2. The subsequent native-state slice exercises canceled/failed reauthorization
   with real local sidecar fencing and restored deletion intent. Exact production
   storage-path/factory assembly and device interruptions remain unverified.
3. Audit sign-out's retained local services and delayed file producers through
   account reactivation, including Keychain cleanup interruption. Factory leases
   and snapshot generations are not automatically file-service lifetime leases.
4. Continue app/extension/Watch cross-process file-operation review. Existing
   in-process operation locks do not establish atomic App Group transactions or
   prevent cross-device resurrection.

Genuine blockers remain unchanged: no approved secure automatic Apple revocation
service; read-only deployed schema evidence lacks management credentials;
fractional CoachProfile round-trip is unproven; real destructive/device tests
need separate authorization; pinned Xcode 26.3 CI is unverified.
No schema access was retried or inferred from local fixtures in this slice.

## Verification

Source candidate: `d6a96797143eaf208d3529567d0423e03a94e830`.
Documentation commits afterward do not change build inputs.

Verification artifacts use prefix `sf-phase2-isolation-` under
`/private/var/folders/cl/4_skkqc94qscf3259qh4bpfc0000gn/T/opencode/`.
Committed-source archive:
`sf-phase2-isolation-verified/sundee-fundee-ios`, excluding absolute
developer-metadata symlinks. The unrelated Watch scheme and untracked items
remain untouched.

- Coverage-enabled package suite passed: 1,138 XCTest reported, 1 skipped,
  0 failures; 283 Swift Testing reported, passed. Count/floor gate passed.
- Local schema/lifecycle parity, all 12 CI gate regressions, committed-source
  project/shared-scheme parity and SwiftLint passed. Lint reports 539 violations,
  0 serious; this is not a warning-free claim.
- Hosted simulator suite passed: 1,153 unit XCTest reported, 7 skipped,
  0 failures; 284 Swift Testing reported, passed; 3 UI XCTest passed.
  Aggregate-count/floor gate passed. Existing UI tests remain navigation/
  screenshot/standard-session checks, not real-account lifecycle acceptance.
- Release simulator build passed. No distribution archive or upload was built.
- Local toolchain: Xcode 27.2 / build 27B52, not pinned Xcode 26.3 CI.

Artifacts: `sf-phase2-isolation-{red,auth,package,hosted,release,schema,parity,gates,lint}.log`
and `sf-phase2-isolation-hosted.xcresult`. These are temporary workstation
artifacts, not durable pinned-CI release evidence.

Two inherited test invocations still target the original simulator; neither was
terminated. This run uses isolated `EA3CAB79-BCA1-4D45-89EF-3893AF71E1DA` after
checking for competing invocations. The known StoreKit integration hang remains
excluded; previously disabled suites remain disabled.

No push, distribution build/upload, production deployment, release, or live
destructive test occurred. **SF-004 remains blocked and this is not release
approval.**
