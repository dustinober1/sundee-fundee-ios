# User-data lifecycle registry v1

`RecordLifecycleRegistry` is the shared inventory for user-record migration,
export, account deletion, and coverage checks. Version 1 assigns each canonical
record type a stable registry ID, CloudKit storage name, model decoder, essential
fields, owner scope, and explicit migration/export/deletion policies. Storage
aliases remain explicit; `EnrolledProgram` is a guest-local compatibility alias for
`EnrolledProgramRecord`, while `Celebration` is a legacy CloudKit alias for
`CelebrationEventRecord`.

Guest promotion enumerates the guest store before copying. An unregistered local
record type stops the operation without clearing guest data. Registered records
are validated against their model, copied with their stable storage IDs, and
verified against the destination before guest cleanup. Presence and the optional
workout-session journal have their own merge/copy verification. A pre-cleanup
failure leaves the guest source intact and writable for retry; once cleanup
begins, the durable write freeze remains until lifecycle recovery finishes.

Public challenge invitations, participants, reactions, and progress are shared
records, not private user records. They are excluded from guest migration and
portable export. Account deletion removes only public records whose owner field
matches the deleted account.

## Schema and verification boundary

The checked-in `SundeeFundeeApp/cloudkit-schema.json` now contains entries for
every canonical lifecycle record type, including the private service record
types that were previously missing. The local parity gate checks registry/schema
name coverage, queryable CloudKit record IDs, exact application fields for the
newly documented record types, and explicit classification of non-user schema
types:

```sh
python3 scripts/ci/lifecycle_schema_parity.py
bash scripts/next-release-gate.sh --schema-only
```

These are static repository checks. They do not validate against the live
CloudKit Development environment and do not deploy schema changes to Development
or Production. Production schema deployment remains unauthorized.

One pre-existing field-level discrepancy is outside the registry parity check:
`CoachProfile.avgWorkoutsPerWeek` is `Double` in the Swift model but `INT64` in
the checked-in CloudKit schema. It has not been changed or validated against
CloudKit Development; compatibility and any required migration must be resolved
before release. Registry/schema name parity is not evidence that this field is
compatible.

The migration tests create and migrate one valid fixture for every private
registry model, assert its essential fields are present, and inject failures at
source reads, destination reads/writes, destination verification, workout-journal
transfer, source cleanup, and cleanup verification. They verify source retention,
retry/write-freeze behavior, and shared-record exclusions.

## Storage evidence and surfaces

The naming decision is based on repository evidence, not a production lookup:
the checked-in schema declares `EnrolledProgramRecord`, ordinary program UI paths
read/write that name, and the previous guest migrator used `EnrolledProgram`.
Fixtures exercise both local keys, duplicate IDs, content conflicts, and stable
IDs. Neither a live `EnrolledProgram` CloudKit type nor its absence has been
verified. No CloudKit type is renamed or deployed by this change.

`RecordLifecycleRegistry.localSurfaces` additionally inventories SQLite sessions
and dispatch claims, owner-scoped presence JSON, pending/stuck queue defaults,
Keychain auth/intent, the guest cleanup receipt, App Group snapshots, device
presentation preferences, and temporary export artifacts. This is in addition
to the private/shared DataClient record descriptors, not a claim that all storage
uses CloudKit.

### Recovery boundaries

- Strict lifecycle reads throw on malformed categories, records, and failed
  CloudKit pages; ordinary UI decode-resilience is not used to authorize cleanup.
- Guest cleanup stores a destination-bound verified snapshot before removing
  sources. Retry can reconstruct verification even after the source SQLite file
  was removed. A receipt cannot be reused for another destination.
- The receipt is removed after authentication/marker commit. Account deletion
  also removes a matching leftover receipt after a crash in that final window.
- Queue generations prevent reopening an old store when a new authenticated
  lifecycle removes the durable freeze. Factory session leases reject retained
  clients after switching accounts.
- SQLite and presence file fences prevent stale connections/actors from
  recreating purged files; corrupt journals can be deleted without decoding.
  Journal operation locks also serialize in-process file opens/transactions
  against purge; a generation check alone is not atomic with a delayed open.
  Completion claims still mean **at-most-once dispatch**, not exactly-once delivery.
- Deletion intent remains in Keychain until data cleanup, revocation and local
  credential removal succeed. Corrupt lifecycle markers block restoration
  rather than being interpreted as absent.
- Cached name/email are bound to the Apple subject with `auth_profile_owner`.
  Legacy caches without that key use the stored session subject. Profile writes
  invalidate the binding before changing fields and bind only after every field
  save/removal succeeds; a partial write is not attributed to any account.
  The new subject is committed afterward, and restore ignores another subject's
  cached fields. Sign-out/deletion credential cleanup includes the binding.
  This remains within the registered Keychain auth surface, not portable export
  data or a new CloudKit field.
- Delayed cycle/readiness/workout snapshot producers use session generations.
  Deletion/sign-out also persists a projection write freeze: even a new producer
  with the latest token cannot publish until explicit non-deleting activation.
  This is process-local coordination plus a persisted marker, not a proof of
  atomic App Group transactions across the app, Watch and extensions.
  Widget reload requests and Live Activity termination are not device screenshot
  evidence, nor can deleting the app's temporary export recall externally shared
  copies.

### Migration recovery usability follow-up

Settings now exposes migration stages, the failed stage/category when available,
and **Retry Guest Data Recovery** bound to the original destination. Verification
counts remain actual records/checkpoints/claims, not optimistic enqueue counts.
Auth restore, sign-in, deletion and sign-out are mutually exclusive on the app's
auth view model; sign-out acquires the lock before launching asynchronous work.
Corrupt/pending migration markers cannot be bypassed by starting a new guest.

Before cleanup, a failed migration can restore **its own** sidecar freeze's prior
generation so already-open guest workout/presence services remain writable. A
newer deletion fence prevents that rollback. After process interruption, the
authorized `.migrating`/no-cleanup-receipt path can recover preparation fences
before constructing fresh stores; stale handles remain invalid. A cleanup receipt
keeps the source fenced and retries verified recovery instead. It must not be
reopened as an empty guest or re-run legacy-cache migration during cleanup.
Do not generalize this migration-only recovery into a deletion-unfreeze action.

Read-only schema access remains blocked by missing management credentials; see
[schema investigation](lifecycle-schema-investigation.md). The automatic Apple
revocation decision and a separately authorized device procedure are in
[revocation decision](apple-revocation-decision.md) and
[device acceptance](trust-records-device-acceptance.md).

## Earlier local verification snapshot — 2026-11-14 (hosted follow-ups through 2026-11-15)

- `swift test --enable-code-coverage`: passed, 1,116 XCTest cases executed
  (1 skipped, 0 failures) and 271 Swift Testing tests.
- `python3 scripts/ci/lifecycle_schema_parity.py`,
  `bash scripts/next-release-gate.sh --schema-only`, and `git diff --check`:
  passed.
- `python3 scripts/ci/test_gates.py`: 12 tests passed. The full project-parity
  check remains non-green because the unrelated Watch scheme is modified; that
  file is preserved and excluded from this work.
- SwiftLint: 535 repository violations, 0 serious violations.
- Earlier hosted attempts were inconclusive: the unrestricted run was killed
  with exit 137 while blocked in the known StoreKit integration test; a skipped,
  CI-equivalent run was killed during package reload; and a lower-concurrency
  run against the stale simulator failed to boot after CoreSimulator lost its
  connection.
- The final CI-equivalent hosted run passed on a fresh iPhone 17 Pro simulator
  (iOS 27.2, local Xcode 27.2), with the documented StoreKit test skipped.
  `xcodebuild` reported `TEST SUCCEEDED`: 1,159 XCTest cases (7 skipped, 0
  failures) and 297 Swift Testing tests. `verify_test_counts.py` passed the CI
  floors with 1,152 non-skipped XCTest cases and 297 Swift Testing tests. The
  result bundle also reports `Passed` and zero failures.

## Release status

This is an implementation candidate, **not complete SF-003/SF-004 acceptance or
release approval**. See `docs/phase-2-trust-records.md` for the current run and
remaining acceptance evidence. Live CloudKit schema/name validation, two-account
interruption scenarios, physical Watch/widget checks, the pinned Xcode 26.3
candidate run, and owner sign-off remain separate. No push, production deployment,
upload, or App Store submission is authorized by this document.
