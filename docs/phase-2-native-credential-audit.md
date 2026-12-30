# Phase 2 — native credential-state and deletion fencing

2026-11-14; branch `feature/prd-wave-0`; baseline `ec20faf3`.
Scope: SF-004 trust-and-records, not training intelligence or release approval.

Subsequent slice: [Reactivation and retained services](phase-2-reactivation-audit.md)
repairs restore-after-interrupted-sign-out, guest conversion into a frozen
destination, and forced-sign-out freeze, and removes a test path that wrote
production fences into the real home directory. This report's verification
snapshot remains historical.

## Failure-first repair

`AppleAuthClient.getCredentialState` treated an unsupported future native state
as `.notFound`. A restored `dataDeleted` deletion retry could consequently clear
its intent and local credentials without revocation evidence.

The native callback/mapping was first extracted without changing behavior.
Characterization tests cover all four known states and callback-error precedence.
An internal callback injection seam leaves the public initializer and real
`ASAuthorizationAppleIDProvider` lookup as the production default.

Before repair, `sf-native-state-red.log` reproduced native raw value `999`
returning `.notFound` rather than throwing. The auth composition additionally
reported five failed expectations: deletion intent and stored subject disappeared,
auth was reset, no failure was shown, and reauthorization was skipped.

Unsupported native states now throw `AuthError.credentialStateCheckFailed`.
The mapping does not invent revocation evidence. Native callback errors still
take precedence over even `.revoked`/`.notFound`; known states retain their
existing meaning, and `.transferred` is not revocation proof.

The enabled regressions execute the actual `AppleAuthClient.getCredentialState`
adapter with synthetic native callbacks, not just a protocol-level error.
The deletion composition mocks interactive authorization, cancels it, and verifies
that the restored intent/subject remain, with no revocation attempt.
No real Apple lookup or authorization removal is performed.

## Real-local reauthorization composition

A further four-case test composes restored `deletingData`/`dataDeleted` intent
with canceled/failed reauthorization and real file-backed SQLite/presence stores.
The `dataDeleted` cases also traverse the unsupported native adapter branch.
Each case reconstructs auth twice and retries, then verifies:

- The exact intent and stored subject remain, with an actionable error.
- Both retained and newly constructed journal/presence writers reject writes.
- Existing data files remain byte-for-byte unchanged; no cleanup runs and the
  mock remote workout sentinel survives.
- Reauthorization is attempted each time; revocation is not.

The test injects isolated file paths and freeze operations. It does not exercise
the production storage-path assembly, default guest migration, live factory queue
installation, cross-process file locking, or an actual process termination.
Synthetic callbacks and mocked authorization/remote data are not device acceptance.

## Verification

Tested-source candidate: `0ccabfdc94583b309fe47f27b8c5de3a11cb3822`.
Six single-file source/test commits follow the baseline; subsequent documentation
does not change build inputs. The immutable committed-source archive is
`sf-native-state-verified/sundee-fundee-ios`, excluding the tracked absolute
developer-metadata symlink, not modifying its working-tree target.

- Coverage-enabled package suite passed: **1,141 XCTest reported, 1 skipped,
  0 failures (1,140 non-skipped)**; **285 Swift Testing reported**, passed.
  Count-floor gate passed.
- All **12 CI gate regressions**, local-only lifecycle/schema checks and
  committed-source project/shared-scheme parity passed.
- SwiftLint passed: **539 violations, 0 serious**; not a warning-free claim.
- Release simulator build passed, including embedded Watch/widgets. This was
  simulator `build`, not a distribution archive or upload.
- Coverage-enabled hosted simulator tests passed: **1,156 unit XCTest reported,
  7 skipped, 0 failures (1,149 non-skipped)**; **286 Swift Testing reported**,
  passed; **3 UI XCTest passed**. Count-floor gate passed. The new adapter and
  real-local deletion-fencing tests run on both package and hosted targets.

Artifacts use `sf-native-state-` under
`/private/var/folders/cl/4_skkqc94qscf3259qh4bpfc0000gn/T/opencode/`.
Local toolchain: **Xcode 27.2 / 27B52**, not pinned Xcode 26.3 CI.
Temporary workstation logs are supplemental, not durable release evidence.

Artifacts:

- `sf-native-state-{characterization,red,auth,sidecars}.log`
- `sf-native-state-{package,hosted,release}.log`
- `sf-native-state-hosted.xcresult`
- `sf-native-state-{schema,parity,gates,lint}.log`

Hosted tests use isolated simulator `EA3CAB79-BCA1-4D45-89EF-3893AF71E1DA`,
checked for competing invocations before launch. Two inherited test invocations
still targeted the original simulator and were not terminated.
The known `StoreKitSupportTipStoreIntegrationTests` hang remains excluded, not
fixed. Previously disabled App Intents/SharedSnapshotStore suites remain disabled.
The existing UI tests are screenshot/navigation/standard-session checks, not
real-account lifecycle acceptance.

The unrelated Watch scheme, `.zcode/`, and `scripts/ci/__pycache__/` are preserved.
No push, schema deployment, live account deletion/revocation, distribution
build-for-upload, upload, submission or release was performed.

## Remaining runnable work and blockers

- Add isolated storage-root injection around the exact default auth migration
  assembly: interrupted preparation without receipt versus receipt cleanup,
  activation/Keychain/marker failures, legacy presence discovery, and proof that
  migration recovery cannot reopen deletion.
- Audit retained local services/delayed producers through sign-out, reactivation
  and interrupted Keychain cleanup. Factory leases are not file-service leases.
  Partially repaired in the [reactivation slice](phase-2-reactivation-audit.md);
  cross-process and device-interruption boundaries remain open.
- Continue app/extension/Watch concurrency review; in-process locks and markers
  do not prove atomic cross-process App Group behavior or cross-device tombstones.
- Run the separately authorized real-account/device acceptance procedure in
  `trust-records-device-acceptance.md`; no live destructive test is authorized here.
- Automatic Apple revocation still needs an approved secure architecture. The
  proposed trusted-service exception remains unapproved and unimplemented.
- Deployed schema access, enrolled-program name/index evidence and fractional
  CoachProfile server round-trip remain unverified. No schema access was retried.
- SF-008 ordering/coalescing, full SF-009 history/conflicts, physical Watch/widget
  acceptance and pinned Xcode 26.3 CI remain open.

Remaining work is not exclusively environment-blocked. The invalid code-only
`/auth/revoke` request stays removed; no secret or external backend was added.
**SF-004 remains incomplete and the app is not release-approved.**
