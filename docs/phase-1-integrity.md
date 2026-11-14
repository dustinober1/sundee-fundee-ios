# Phase 1 — Weight and workout integrity

Scope: SF-001, SF-002, and the SF-009 persistence prototype/foundation.
No production schema deployment, push, upload, or release is authorized.

## Implemented boundaries

- `WeightQuantity` represents canonical kilograms; conversions use the exact
  0.45359237 kg/lb constant. Equipment rounding follows conversion.
- New workouts carry a unit. Legacy records without provenance remain unknown;
  they are not guessed from today's settings. Active sessions require explicit
  confirmation. Unknown loads are excluded from comparable physical totals.
- Prescription, calibration, Coach maxes, overload history, editor changes,
  PR comparisons, challenge totals, chart volume, reports, and shared workout
  labels use explicit units. Volume aggregates use lb × reps for compatibility
  with existing challenges. Stored historical values are not rewritten on read.
- External, bodyweight, and unloaded movement loads have distinct domain cases.
  Explicitly logged zero resistance does not fall back to the prescription.
- Active sessions checkpoint before completion effects. Local failure keeps
  entered values in memory, leaves the workout open, and provides retry/support.
  Finishing early never fabricates unperformed sets.
- Checkpoints retain stable workout IDs, cursor, elapsed time, revision, and
  pending-sync state. Train exposes local recovery, including completed records
  still awaiting synchronization. A stale acknowledgement cannot clear a newer
  revision.
- Guest conversion copies checkpoint and completion-claim data before clearing
  source data; account cleanup includes the new journal. Owner filenames are
  SHA-256 hashes, not raw Apple identifiers.

## Persistence prototype decision

**Engineering selection: system SQLite for workout checkpoints and dispatch
claims.** This is not an assertion that SF-009's full repository/cache/outbox
scope is complete.

| Criterion | Existing UserDefaults / atomic JSON | System SQLite prototype |
| --- | --- | --- |
| Durable save receipt | UserDefaults provides no transaction acknowledgement suitable for primary workout truth | SQL statement commits with `synchronous=FULL` |
| Multiple connections | Whole-file read/modify/write requires separate coordination | Transactions and unique keys coordinate connections |
| Revisions and claims | Custom multi-file transaction/journal needed | Revision checks in `BEGIN IMMEDIATE`; unique effect key |
| Migration | Codable shape compatibility; file versioning must be added | `user_version=1`, transactional schema creation; future versions rejected |
| Corruption | Existing defaults client can read failed decoding as empty | SQLite integrity check and throwing payload decode; no replacement of corrupt data |
| Recovery | Atomic JSON remains viable for small independent projections | Preserves original and diagnostic quarantine; explicit failure surfaced |
| Swift 6 / dependencies | Existing actors, Foundation | Actor-isolated connection; system SQLite3 only |
| Query needs | Whole collection decode | ID lookup, recovery query, claims; payload indexing can evolve |

The WAL experiment initially failed simultaneous connection initialization.
The selected prototype uses SQLite's default rollback journal, a 5-second busy
timeout, and full synchronous commits. It does not silently retry corruption as
an empty database. Busy, disk-full, unavailable, corrupt, and future-schema
conditions are distinct. Files use restricted permissions and iOS data
protection. Destructive automatic “repair” is intentionally absent.

## Delivery semantics and limits

Completion claims are durable **at-most-once dispatch**, keyed by workout ID.
A crash after a claim but before a downstream call can omit that optional
effect; an ambiguous interrupted HealthKit write is not blindly repeated.
Exactly-once delivery to a destination without an idempotency/reconciliation
API is not promised. Secondary failures do not change primary save success.

An actual disk-write failure cannot make the failed new bytes durable.
The app preserves those entries in memory and the last successful checkpoint
on disk; users must retry before leaving. Tests distinguish this from a remote
network failure, where all locally committed entries survive reopening.

The new journal is a foundation, not a completed signed-in history cache.
Full automatic outbox replay/tombstones and lifecycle freeze coordination remain
SF-008/SF-009 and SF-003/SF-004 work. Pending journals currently retry through the
recoverable-session UI. No unverified production CloudKit indexes are added.

## Verification

Automated coverage includes conversion loops across 2.5–300 kg, legacy decode
and JSON provenance round trips, mixed-unit overload/volume, equipment rounding,
explicit unloaded/bodyweight behavior, local-save failure, early-finish retry,
offline completion/reconnect, reopened session cursor/entries, concurrent
completion claims, stale acknowledgements, future schema, corruption,
unwritable storage, isolated owners, and repeated guest journal imports.

Local package tests passed: **1,114 XCTest reported, 1 hosted-identity-only
skip, 0 failures / 1,113 non-skipped**, plus **255 Swift Testing reported**.
The non-skipped count gate passed. Eleven CI-gate regressions and the local-only
CloudKit schema check passed.

The final-source Release simulator build passed. Hosted simulator tests passed:
**1,129 unit XCTest reported, 7 skipped, 0 failures / 1,122 non-skipped**,
**256 Swift Testing reported**, and **3 UI XCTest passed**. The count parser
now handles the later, smaller UI runner footer without hiding the unit-runner
aggregate; a regression covers this case.

Artifacts are under the session temporary directory:
`sf-phase1-package.log`, `sf-phase1-verified-ios-tests.log`,
`sf-phase1-verified-ios-tests.xcresult`, and `sf-phase1-final-release-build.log`.

The working-tree project-parity check correctly
rejects the pre-existing Watch scheme edit; generated `project.pbxproj` was
updated without replacing that scheme.

The local toolchain is Xcode 27.2/build 27B52; pinned Xcode 26.3 candidate CI is
still a separate release gate.

### Remaining acceptance evidence

- Physical Watch/widget golden screenshots for kg and lb.
- Device-level kill/relaunch, interrupted HealthKit and network-transition UI
  scenarios (actor/store reopen tests are not a substitute for these).
- Pinned-toolchain CI and release-owner approval.

These are open validation items, not passing checks. No release readiness is
claimed by this document.
