# Lifecycle schema compatibility investigation

2026-11-14. **No schema writes, deployment or live record tests performed.**

## Evidence ladder

1. Repository code/history establishes intent and compatibility risk.
2. Checked-in schema text establishes only what was committed.
3. Authorized read-only exports establish field/type/index declarations in the
   named environment at a particular time.
4. Approved disposable-account round trips establish runtime behavior.

Do not substitute levels 1/2 or synthetic fixtures for levels 3/4.

## Enrolled program storage names

- Current UI/service paths and checked-in schema use `EnrolledProgramRecord`.
- Historical `GuestDataMigrator` used the bare `EnrolledProgram` literal
  (including the PRD baseline); the registry now preserves that as a **local**
  compatibility alias. It does not rename a remote record type or prove that
  the bare name was never deployed.
- Relevant history: `acb9f747` (2026-04-19, guest migrator), `af2d721c`
  (2026-11-14, lifecycle registry), `5e22d237` (2026-11-14, local-only schema
  inventory). Validate exact commit contents, not a `git log -S` hit alone:
  that search can match fixtures and unrelated mapping changes.
- Keep canonical `EnrolledProgramRecord` and the current guest alias unchanged
  until authoritative environment evidence is available. If a remote bare-name
  type exists, plan a separately reviewed dual-read/migration/deletion policy;
  do not silently rename, ignore or delete it.

Read-only attempt in this session:

```sh
xcrun cktool export-schema \
  --team-id 87VVCMCW3F \
  --container-id iCloud.com.sundeefundee.app \
  --environment development \
  --output-file /path/to/private-evidence/development.ckdb
```

Result: exit 64, **No management token found**. No live schema was obtained.
Production was not queried after this authentication prerequisite failed. Do not
print or commit management tokens; an authorized operator can export Development
and Production separately. Do not run the deployment helper's import action.

For each export capture environment, timestamp, container, both candidate type
names, fields, `recordName` queryability, owner fields and indexes. Schema type
presence alone says nothing about actual record population.

## CoachProfile.avgWorkoutsPerWeek

- `CoachMemoryModels.swift`: `Double`, introduced in `77026ad0` (2026-04-03).
- `PreferenceLearner` calculates a rolling fractional average; rounding/truncating
  to fit a schema would lose legitimate values (for example 2.75/week).
- `cloudkit-schema.json`: `INT64 QUERYABLE SORTABLE`, introduced in `7f829b5d`
  (2026-04-12). History does not show this field being reconciled.
- `CloudKitClient` passes JSON numeric values through its general Int/Double
  conversion; it does not negotiate a Double-versus-INT64 schema mismatch.
  A local CKRecord/JSON encode is not a CloudKit server validation.
- Regression verifies local Codable accepts integer history as Double and
  preserves fractional averages. **It does not establish remote write success.**

No model, production schema or numeric rounding behavior was changed for this
discrepancy. Obtain the live field type in both environments first. With separate
authorization, use disposable Development records to write/read 0, 2, 2.75 and
large/edge values via the real client; capture server errors and exact returned
values, and inspect existing integer rows read-only.

If live type is DOUBLE, reconcile local documentation through review. If live
type is INT64, choose a reviewed additive versioned-field/read-adapter migration
or explicit product semantics; never silently truncate averages or attempt an
in-place production type mutation. Keep the compatibility item release-blocking
until there is a documented decision and actual runtime evidence.
