# Phase 2 follow-up — trust-and-records acceptance audit

2026-11-14; branch `feature/prd-wave-0`; initial HEAD `75a790ed`.
Scope is SF-003/SF-004 and lifecycle export/queue/projection integration, **not
training intelligence or release approval**.

Subsequent bounded review: [Profile isolation and activation recovery](phase-2-profile-isolation-audit.md)
records a cross-subject cached-profile defect, its failure-first repair, and
additional real-local-store/auth composition coverage. It also lists remaining
independently executable audit work; this report is not exhaustive clearance.

## Acceptance traced to implementation

| PRD criterion | Actual implementation/evidence | Disposition |
| --- | --- | --- |
| SF-003: every seeded category, stable IDs and essential fields | Registry-driven migrator, all-private-model fixtures, strict raw reads, destination content/ID comparison, journal/claim import and presence merge | Locally covered; real Apple/iCloud promotion remains unperformed |
| SF-003: any category failure preserves recoverable source; retry has no duplicates | Existing source/destination read/write/verify/cleanup fault injection; destination-bound cleanup receipt; new failed-migration existing-sidecar-writer and later-deletion-fence regressions | Recovery usability repaired; device interruption acceptance remains open |
| SF-003: actual counts, verification and explicit failure summary | Verified registry/journal/claim counts in Settings, observable stages, failed stage/category and bound retry; failures logged to migration/auth diagnostics | Implemented locally; UI/device comprehension not claimed |
| SF-003: reconcile enrolled-program names | Canonical `EnrolledProgramRecord`, guest-local `EnrolledProgram` alias, repository-history investigation | Live name/index evidence blocked by missing management token; no rename |
| SF-004: freeze replay/writes, delete private/owned public data, purge queues/sidecars/caches | Owner-wide operation barrier, durable queue generations, local freezes before reauthorization, deletion coordinator and interrupted-deletion marker | Local coordinator tests, not live-service proof |
| SF-004: no recreation after deletion/relogin | Existing stale-client/journal/queue fencing; new persistent snapshot write freeze blocks old **and newly created** producers; auth transitions serialized | In-process coverage improved; cross-device resurrection remains open without tombstones |
| SF-004: no queued replay or sensitive widget values after deletion | Queue purge/drain, snapshot clearing/write freeze, Live Activity termination request | Physical Watch/widget/notification and cross-process acceptance unperformed |
| SF-004: interrupted deletion detectable/resumable | Keychain intent wins over restored credentials; restored deletion is frozen; intent retained after revocation failure | Locally covered; automatic Apple revocation remains architecture-blocked |

The automatic Apple revocation gap is real, not a test-environment inconvenience.
Current production fails closed after data cleanup and requests manual
authorization removal/retry. `.transferred` alone no longer qualifies as revoked.
See [decision proposal](apple-revocation-decision.md). No new backend is approved.

## Failure-first findings and fixes

`sf-phase2-followup-red.log` reproduced:

- Restore did not own `isLoading`; sign-out/deletion/sign-in could overlap its
  delayed credential check.
- Corrupt migration intent was accepted by guest entry.
- Failed migration resumed LocalDataClient but stranded already-open guest
  SQLite/presence writers behind sidecar fences.

`sf-phase2-followup-snapshot-red.log` separately reproduced a **newly created**
snapshot producer publishing sensitive cycle state after deletion. Token
invalidation alone only blocked older producers.

`sf-phase2-followup-journal-red.log` reproduced deletion completing while a
SQLite open was suspended **after** its fence check, followed by that open
recreating the purged file. Per-path recursive operation locks now serialize
in-process journal reads/opens/writes/transactions with purge/freeze/recovery.
Locks are not held across an `await`. SQLite's per-connection mutex alone did
not cover this file-lifetime race. The regression uses a no-op-in-production
file-open suspension seam and verifies purge drains before removing files.

`sf-phase2-followup-profile-red.log` reproduced a migration retry creating
**two** destination `UserData` profiles: the account profile had no encoded
stable record ID. Strict profile reads now reuse an existing legacy record name
or use the Apple subject as the new profile's stable record name. Missing Apple
name/email on later authorizations does not erase existing fields, and creation
date remains stable. Old payloads lacking an ID still decode. Pre-existing
duplicates are not destructively merged or removed.

Repairs include:

- Mutual exclusion for auth lifecycle entry points, with sign-out taking the
  lock synchronously. Guest presence initialization cannot asynchronously reopen
  files during a concurrent deletion.
- Migration-owned freeze rollback only before verified cleanup, conditional on
  no later fence. Prepared-but-interrupted migration recovers only through the
  authorized pending-marker/no-receipt path. Cleanup-receipt retry skips legacy
  presence migration and does not reopen cleared sources.
- Observable stages/failures and explicit destination-bound Settings retry.
  Activation cannot fall back to guest if optional receipt disposal fails after
  the auth/marker commit.
- Persisted snapshot write freeze on deletion/sign-out, explicit reopen only
  for a non-deleting activated session, and sidecar freezing before fresh
  deletion authorization or during interrupted-deletion restore.
- In-process per-path journal operation draining, including delayed database
  opens, before unlinking files. This is not an OS-wide cross-process file lock.
- Idempotent account-profile persistence on sign-in and migration retry, without
  renaming CloudKit types, adding schema fields or deleting legacy profiles.

Existing handles resume only when a pre-cleanup failure restores the exact prior
generation. Reopening after an interruption creates a new generation and leaves
old handles stale. Neither path authorizes reopening a deletion lifecycle.

## Schema investigation and human acceptance

[Schema investigation](lifecycle-schema-investigation.md) records the historical
enrolled-program literals and the pre-existing CoachProfile Double/INT64 mismatch.
Local Codable tests preserve 2.75 and accept integer history; they say nothing
about server write compatibility. No field/type change was made. Read-only
Development `cktool export-schema` failed for lack of a management token; no
Production lookup or live record mutation followed.

[Human acceptance procedure](trust-records-device-acceptance.md) covers two
accounts/devices, interrupted migration/deletion, delayed producers, offline
queues, unchanged B sentinels and shared surfaces. All live destructive cases
require separate authorization; none were run here.

## Boundaries still open

- Secure automatic Apple revocation architecture approval and implementation.
- Deployed schema evidence and fractional CoachProfile real-client round trip.
- Real-account/device interruptions, account switching, Watch/widgets and
  cross-process App Group races; no cross-device tombstones.
- Full SF-008 ordering/coalescing and SF-009 local-first history/conflicts.
  WorkoutSessionStore remains checkpoint storage, effect claims remain
  at-most-once dispatch, and legacy loads without unit metadata remain unknown.
- Pinned Xcode 26.3 CI and release-owner approval; the known StoreKit test hang
  remains excluded rather than repaired.

No unrelated Watch scheme, `.zcode/`, or `scripts/ci/__pycache__/` changes are
included. No push, production schema deployment, upload, submission or real
account deletion was performed.

## Verification

Final source candidate: `0ad287da894408e7c99675c899da7ac8bf5671de`.
Subsequent report/link commits change documentation only.

- Coverage-enabled package suite: **1,138 XCTest reported, 1 skipped, 0 failures
  (1,137 non-skipped)**; **276 Swift Testing reported**, passed. Count/floor gate
  passed. The existing disabled App Intents/SharedSnapshotStore Swift Testing
  suites remain disabled; the new snapshot deletion regression is an enabled
  XCTest, not a claim of re-enabling those suites.
- All **12 CI gate regressions**, local-only schema/lifecycle parity and
  committed-source Xcode project/shared-scheme parity passed.
- SwiftLint succeeded: **539 warnings/violations, 0 serious**. This is not a
  warning-free claim.
- Final-candidate Release simulator build passed.
- Final-candidate hosted simulator tests passed: **1,153 unit XCTest reported,
  7 skipped, 0 failures (1,146 non-skipped)**; **277 Swift Testing reported**,
  passed; **3 UI XCTest passed**. The aggregate-count/floor gate passed. The
  three UI tests remain screenshot/navigation/standard-session checks, not
  real-account migration/deletion acceptance.

Hosted/build/parity inputs are an immutable archive with basename
`sundee-fundee-ios`, excluding only absolute developer-metadata symlinks, not the
shared working tree. The unrelated modified Watch scheme is preserved. Local
toolchain is **Xcode 27.2 / 27B52**, not the pinned Xcode 26.3 CI environment.

Two inherited test processes still use the original simulator
`9F5BAB4C-482C-41BA-811B-9D14B3185822`; neither was terminated. Follow-up hosted
tests use isolated `EA3CAB79-BCA1-4D45-89EF-3893AF71E1DA`, checked for competing
test invocations before use. `StoreKitSupportTipStoreIntegrationTests` remains
explicitly excluded. Release means simulator `build`, not distribution archive.

Temporary workstation artifacts are under
`/private/var/folders/cl/4_skkqc94qscf3259qh4bpfc0000gn/T/opencode/`:

- `sf-phase2-followup-{red,snapshot-red,journal-red,profile-red}.log`
- `sf-phase2-followup-verified-package.log`
- `sf-phase2-followup-verified-hosted.log` / `.xcresult`
- `sf-phase2-followup-verified-release.log`
- `sf-phase2-followup-verified-{schema,parity,gates,lint}.log`

Earlier `sf-phase2-followup-*` candidate logs are not final-source evidence.
These temporary local files are not durable pinned-CI or release records.
