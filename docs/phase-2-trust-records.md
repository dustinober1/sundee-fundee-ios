# Phase 2 — Trust and records lifecycle

Scope: ADR-02, SF-003/SF-004, and their queue/export safety integration.
Branch: `feature/prd-wave-0`; starting HEAD `fd6db5de`.
No push, production schema deployment, upload, submission or release.

**Follow-up:** [Trust-and-records acceptance audit](phase-2-followup-audit.md)
records the subsequent auth-overlap, migration recovery, journal file-lifetime,
profile-idempotency and snapshot-write-fencing fixes. The original verification
snapshot below remains historical; use the follow-up's candidate/evidence for
the current implementation. Apple revocation, live schema and device acceptance
remain open.

## Checkout and implementation

The session began with an existing uncommitted lifecycle implementation and
tests, beyond the two unrelated items identified in the handoff. That work was
reviewed and continued rather than discarded. The unrelated Watch scheme and
`.zcode/` were preserved.

The shared registry covers current private/shared DataClient record names,
compatibility aliases and local storage surfaces. Guest promotion validates
stable IDs and content, detects conflicts with non-empty destinations, retains
sources on transfer failure, and persists recovery evidence before cleanup.
The account-deletion coordinator freezes the live queue, clears pending/stuck
work, coordinates local sidecars, deletes remote data, invalidates shared
snapshots and only then permits credential removal. Export consumes the same
inventory and reports partial reads rather than converting failures to emptiness.
The inventory contains **41 canonical record descriptors** (37 private, 4 public)
and **9 local storage surfaces**. A source scan reconciled all observed literal
`recordType:` arguments and static `recordType` constants with the registry or
explicit non-user classification; none were unclassified. Guest-only deletion
does not query the public database and is tested with public reads forced to fail.

See `data-lifecycle-v1.md` and `data-export-v1.md` for policies and compatibility
boundaries. Existing deployed CloudKit type names are not renamed.

## Failure-first evidence

`sf-phase2-red.log` records the new safety regressions failing before fixes:
corrupt guest JSON was cleared as an empty category; an existing LocalDataClient
could save after a different instance froze/deleted the store; and an existing
queue store could repersist mutations after purge. The fixes add strict reads,
persisted freeze checks and generation fencing.

The lifecycle integration suite additionally covers reopened SQLite handles,
purging corrupt journals, migration retries after source-journal removal,
destination-bound cleanup receipts, stale account clients, presence-cache write
fencing, local completion-claim export and explicit corrupt-export status.
The inherited all-model fixtures and migration/auth/export fault-injection
tests remain in the suite.

## Verification

Final source candidate: `a7ff4f22e78a77c0899bf3bf741aab66a9a3512a`.
The final documentation commit does not change build inputs.

- Coverage-enabled package suite passed: **1,132 XCTest reported, 1 skipped,
  0 failures (1,131 non-skipped)**, plus **271 Swift Testing reported**, passed.
  The nonzero-count/floor gate passed.
- All **12 CI gate regressions** and local-only lifecycle/schema checks passed.
- Committed-source project/scheme parity passed with pinned XcodeGen. The
  extracted checkout must retain basename `sundee-fundee-ios` because generated
  external-source group IDs depend on it. The working-tree Watch scheme remains
  deliberately modified and is not the committed-source parity input.
- Final-candidate hosted tests passed: **1,147 unit XCTest reported, 7 skipped,
  0 failures (1,140 non-skipped)**, **272 Swift Testing reported**, and **3 UI
  XCTest passed**. The aggregate-count/floor gate passed.
- Final-candidate **Release simulator build passed**. Hosted tests and Release
  build used the immutable committed-source archive, not the shared working tree.
- SwiftLint exited successfully with **536 warnings, 0 errors**; this is not a
  claim of a warning-free repository.
- The first hosted build hit the invocation's two-minute timeout. Its retry was
  cancelled after discovering other independent test processes sharing simulator
  `9F5BAB4C-482C-41BA-811B-9D14B3185822`. Neither incomplete run counts as a pass.
  Other processes were left untouched. Final verification uses freshly created
  simulator `EA3CAB79-BCA1-4D45-89EF-3893AF71E1DA`.

Local toolchain: **Xcode 27.2 / build 27B52**, not the Xcode 26.3 CI pin.
Artifacts use the prefix `sf-phase2-` under
`/private/var/folders/cl/4_skkqc94qscf3259qh4bpfc0000gn/T/opencode/`.
These temporary workstation artifacts are not durable CI release evidence.

Final artifacts:

- `sf-phase2-acceptance-package.log`
- `sf-phase2-acceptance-tests.log`
- `sf-phase2-acceptance-tests.xcresult`
- `sf-phase2-acceptance-release-build.log`
- `sf-phase2-acceptance-parity.log`
- `sf-phase2-acceptance-schema.log`
- `sf-phase2-acceptance-gates.log`

The source implementation was recorded in **63 single-file commits** after the
starting HEAD; the phase report is a separate single-file documentation commit.
The pre-existing untracked `scripts/ci/__pycache__/` was also left unstaged.

## Remaining acceptance / genuine blockers

- **Blocking SF-004 architecture gap:** the inherited `AppleAuthClient` sent an
  authorization code to `/auth/revoke`, lacked `client_id`/`client_secret`, and
  ignored HTTP/network failure. Apple's documented API requires an access or
  refresh token and a signed client-secret JWT, following trusted token exchange.
  The invalid request is removed; production now fails closed, retains deletion
  intent, and explains how to remove authorization in Apple Account settings and
  retry. No private signing key or token service was added. A secure, approved
  revocation design is required for automatic end-to-end deletion under the
  current CloudKit-only backend constraint. Mock revocation success is not proof
  of real Apple revocation.
  Source: [Apple token revocation](https://developer.apple.com/documentation/signinwithapplerestapi/revoke-tokens),
  reviewed 2026-11-14 (required parameters and allowed token types).

- Actual CloudKit Development/Production type names and indexes have not been
  queried. `EnrolledProgramRecord` is supported by checked-in schema and current
  call sites; the local alias is fixture-tested. This is not production naming
  evidence. Newly documented schema entries are local inventory only.
- The pre-existing `CoachProfile.avgWorkoutsPerWeek` Double-versus-INT64 schema
  discrepancy needs live compatibility evidence before release.
- Real two-account CloudKit deletion/re-authentication, revocation interruption,
  iCloud identity changes, and offline relaunch must be exercised on devices.
  In-process fencing does not establish cross-device tombstones. A process-wide
  owner drain now covers independently retained private queues and public social
  writers; cleanup uses a deliberately unqueued public client only after draining.
  Its concurrency regression is separate from live CloudKit acceptance.
- Guest migration transfer failures preserve data; sidecar fences can require
  recreating the workout/presence service before new local writes. Full
  per-stage progress/failure-localization UX is not yet complete. Settings now
  shows verified per-category counts including journal entries and effect claims;
  failures remain explicit and retryable but use generic actionable copy.
- Physical Watch invalidation, stale widget/Lock Screen timelines, notifications,
  and cross-process App Group write races remain device acceptance work.
- SF-008 ordering/coalescing and full SF-009 history/cache/conflict handling are
  not completed by the lifecycle changes. Legacy workout units remain unknown
  until confirmed, and effect claims remain at-most-once dispatch.
- Pinned Xcode 26.3 CI and release-owner approval remain open. Phase 1 device
  interruptions and Watch/widget golden screenshots also remain open.

**This candidate is not release-approved and SF-003/SF-004 must not be closed
solely on local unit/build results.**

## Acceptance disposition

| Area | Local implementation/evidence | Still required |
| --- | --- | --- |
| Registry | 41 record descriptors, 9 local surfaces, schema/name/source reconciliation, all-private-model fixtures | Live deployed-name/index evidence |
| SF-003 | Verified stable IDs/content, conflict-safe merges, preserved sources, retryable cleanup receipt, journal/claim transfer, visible counts | Real Apple/iCloud promotion and interruption acceptance; richer per-stage failure UX |
| SF-004 | Persisted intent, shared owner write drain, pending/stuck purge, local-file fencing, snapshot/export cleanup, auth removal gated on success | Secure automatic Apple revocation design; two-account/device and cross-process acceptance |
| Export integration | Registry coverage, local journal/claims, partial status/retry, stable provenance, invitation-secret redaction, stale-session rejection | No claim of full SF-009 history storage or completed SF-010 product acceptance |

Final verification uses `xcodebuild test` with coverage and
`-skip-testing:SundeeFundeeTests/StoreKitSupportTipStoreIntegrationTests`;
the known StoreKit hang remains excluded, not fixed. Release verification is
`xcodebuild build -configuration Release` for iOS Simulator, never a distribution
archive or upload.

The three existing UI tests cover app screenshots, program/benchmark navigation
and the standard-session override. They are not automated real-account
migration/deletion journeys. Lifecycle fault injection is exercised by the
data/auth integration tests, not by pretending Apple or CloudKit mocks are
live-service acceptance.
