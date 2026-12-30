# Data export JSON schema v1

The JSON file created by **Export My Data** is a `DataExportDocument`, not a
serialized `ExportedData` report cache. The document has these top-level fields:

| Field | Meaning |
| --- | --- |
| `schemaVersion` | Version of the portable export envelope (`1`). |
| `registryVersion` | Version of the lifecycle inventory used to decide coverage. |
| `exportDate` | Time the snapshot was assembled, encoded as an ISO 8601 instant. |
| `appVersion` | App version string recorded by the export producer. |
| `completeness` | `complete` unless at least one registered section could not be read; otherwise `partial`. |
| `sections` | One entry for every record descriptor, followed by the registered local storage surfaces. |

Each section has a stable registry `id`, a display name, canonical
`recordType`, `schemaVersion`, `recordCount`, and one of these statuses:

- `complete`: at least one record was read from all registered sources.
- `empty`: every registered source was read and contained no records.
- `failed`: one or more sources could not be read or validated. Successfully read source
  records remain in the document; the failed source is not misreported as empty.
- `notApplicable`: the registry intentionally excludes the category from this
  export, such as public shared challenge data that may contain other people’s
  information. `reason` explains the exclusion.

`sources` identifies each canonical or explicitly exportable legacy storage
name. A source includes its own status, record count, optional retry guidance,
and `records`. Records retain their source model field names and values and
include a stable `id`; no export-time unit conversion or field renaming occurs.
The registry explicitly omits private pod `inviteCode` access secrets; section
field semantics disclose this redaction. Public invitation tokens and auth
credentials are not exported.
The source name is the storage provenance. Legacy aliases are not silently
merged, so identical IDs from two storage names remain attributable.

Dates are ISO 8601 instants. Day-key fields remain local-calendar labels.
Existing time-zone identifiers are preserved when a model stores them; no
time zone is inferred when it does not. Numeric quantities are preserved as
stored, and unit-bearing records retain their recorded unit. The export does
not claim that every model has a unit or time-zone field; the section-level
semantics describe these boundaries.

Public challenge invites, participants, reactions, and progress are marked
`notApplicable` and their payloads are not fetched into the export. In
particular, invitation tokens are not included. A failed private section makes
the overall document partial and is surfaced in the export screen with a retry
action.

The production export also reads account-scoped workout checkpoints, completion
dispatch claims and the local presence cache. These retain separate provenance
from CloudKit history: checkpoints are not a complete SF-009 history repository.
Unreadable local stores mark their sections failed. Injected service callers
without local-store providers see those sources as not applicable, not empty.
Operational queue payloads, lifecycle recovery copies, credentials, and snapshot
projections are not portable training records and are explicitly excluded.

This schema note documents the engineering format; it is not release approval.
See [User-data lifecycle registry v1](data-lifecycle-v1.md) for migration,
deletion, schema-parity, and verification boundaries. Hosted simulator
verification, the pinned CI candidate gate, and owner release sign-off remain
separate.
