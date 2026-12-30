# PRD v1.0 Wave 0 — Architecture Decisions

**Date:** 2026-11-13  
**Status:** Accepted contracts; ADR-03 checkpoint engine selected after Phase 1 prototype
**Scope:** SF-001/002/003/004/008/009/010 and the shared contracts they depend on  
**Constraints:** Swift 6, CloudKit-only sync backend, no external packages, backwards-compatible production data, no unapproved production schema changes.

These decisions establish boundaries and acceptance tests, not final source signatures. The product owner approved the recommendations in conversation on 2026-11-13. Acceptance authorizes incremental implementation, not production schema changes, release, or App Store submission.

## ADR-01 — Canonical weight representation

**Status:** Accepted — 2026-11-13, product-owner approval in conversation
**Decision owner:** Product owner + engineering  
**Related requirements:** SF-001, SF-020, SF-025

### Context

Weights currently travel through records and workout flows as numeric values paired with `WeightUnit` in some places, and as bare values in others. Conversion and rounding are not consistently owned by a single boundary. A display-unit change must not change the physical load represented by a saved record.

### Decision

1. Add a typed `WeightQuantity` for strength loads using a `Double` canonical kilogram magnitude; input and display units are explicit metadata or boundary parameters, never inferred from a number or field name.
2. Keep historical values readable with their existing `WeightUnit`. Introduce a deterministic legacy adapter; do not rewrite existing CloudKit records as part of ordinary reads.
3. Convert to the requested display/equipment unit at presentation or prescription boundaries. Apply the selected equipment increment only after conversion.
4. Model bodyweight and unloaded movements explicitly rather than encoding them as arbitrary zero or bodyweight-derived external load.
5. Preserve source unit where it is useful for audit and export, while ensuring all derived comparisons use equivalent physical quantities.

### Consequences

- Domain logic can compare kg/lb records consistently and can be tested without SwiftUI or HealthKit.
- Call sites that currently exchange bare `Double` values will need explicit conversion at their boundaries.
- Equipment increments and available plates become configuration, not hidden constants in conversion code.
- Existing persistence remains backwards-compatible; any future schema migration requires a separate review.

### Alternatives considered

- **Keep unit-tagged values everywhere:** rejected as the long-term contract because it leaves every consumer responsible for conversions and comparisons.
- **Store only the user’s current display unit:** rejected because a preference change could reinterpret historical numeric values.
- **Immediately rewrite all CloudKit records:** rejected because it creates unnecessary production migration risk and is not needed for a compatible read adapter.

### Acceptance evidence before implementation is considered complete

- Equivalent 100 kg and 220.462 lb inputs differ by no more than 0.1 kg before equipment rounding.
- Unit preference changes preserve physical loads and historical meaning.
- Starter loads, maxes, generated sets, Coach/Today, active sessions, widgets, Watch, analytics and exports agree on the underlying quantity and label.
- Legacy fixtures prove the adapter does not double-convert.
- Increment rounding, bodyweight, unloaded and no-equipment cases are covered.

## ADR-02 — Canonical record lifecycle registry

**Status:** Accepted — 2026-11-13, product-owner approval in conversation
**Decision owner:** Engineering + data/privacy owner  
**Related requirements:** SF-003, SF-004, SF-010, SF-022

### Context

Migration, export, deletion, privacy inventory and tests each need to know which user records exist. Their inventories can diverge. Record type strings are part of CloudKit compatibility and cannot be casually renamed.

### Decision

1. Define a static, compile-time, versioned typed registry as the canonical inventory of persistable user data.
2. Each descriptor records a stable internal type ID, canonical CloudKit storage name, supported legacy aliases, schema version, owner scope, and explicit migration/export/deletion policy.
3. Migration, export, account deletion, test fixture generation and completeness checks consume this registry rather than maintaining independent record lists.
4. Preserve deployed CloudKit storage names. Aliases are read/migration compatibility metadata; they do not trigger a CloudKit record-type rename.
5. Treat fetch failure as failure, distinct from an empty category. Migration is resumable and idempotent; the source is retained until destination IDs and essential fields are verified.
6. Begin implementation with a repository inventory of every `recordType` read/write, every Codable persisted model, and the existing privacy/export lists. Confirm deployed names and indexes separately before changing behavior.

### Consequences

- New user record types must register lifecycle behavior before they are considered complete.
- Registry completeness tests become a guard against future migration/export/deletion omissions.
- Legacy aliases need explicit tests and owner-approved semantics; unknown record types must not be silently discarded.
- CloudKit schema/index deployment remains a separate controlled operation.

### Alternatives considered

- **Keep per-service hard-coded lists:** rejected because the current divergence risk is exactly the failure this requirement is meant to prevent.
- **Infer all record types from runtime storage:** rejected because it cannot define typed decode, migration, export or deletion policy safely.
- **Rename deployed types to match Swift model names:** rejected because CloudKit compatibility and deployed data take precedence over naming consistency.

### Acceptance evidence before implementation is considered complete

- Registry coverage is reconciled against migration, export, privacy inventory, all persisted model types and all `DataClientProtocol` record-type call sites.
- A seeded fixture for every registered type migrates with stable IDs and essential-field parity.
- Legacy enrolled-program naming is verified against actual storage fixtures before any alias or canonical-name change.
- Injected fetch/save failures preserve the source and produce an explicit partial/failure result.
- Export manifests represent each category as complete, empty, failed or not applicable.

## ADR-03 — Durable local save and CloudKit synchronization contract

**Status:** Contract accepted — 2026-11-13, product-owner approval in conversation; system SQLite selected by engineering for workout checkpoints after Phase 1 prototype (see `docs/phase-1-integrity.md`). Full SF-009 repository scope remains deferred.
**Decision owner:** Engineering + product owner  
**Related requirements:** SF-002, SF-004, SF-008, SF-009, SF-024

### Context

An active workout must survive loss of connectivity and process termination. CloudKit synchronization and primary local durability are different outcomes. The existing per-owner sync queue supports pending remote mutations but does not, by itself, establish an offline-readable local source of truth for all signed-in workout and plan data.

### Decision

1. A primary user save succeeds only after a durable, account-scoped local write. CloudKit synchronization is a separate state.
2. Expose a persistence receipt or equivalent state that distinguishes `saving`, `savedLocally`, `syncPending`, `synced` and `saveFailed`, along with a stable record ID/revision and recoverable error context.
3. Persist local mutations with stable operation IDs and deterministic replay semantics. Deletes retain tombstones until acknowledged; retries and downstream completion events are idempotent.
4. Keep local records, snapshots, and outbox entries isolated by authenticated owner. Account deletion freezes replay, records resumable deletion intent, and prevents deleted mutations from being re-enqueued.
5. CloudKit remains the only remote synchronization backend; guest data remains fully local.
6. Defer the concrete local-store engine (for example, an atomic file-backed store versus a system database) to a small design/prototype. Evaluate atomicity, schema migration, corruption recovery, query needs, Swift 6 isolation, testability and disk-failure behavior before choosing. Do not bind SF-009’s XL scope to a schedule before that evaluation.
7. Compare the existing local-storage approach with system SQLite in the prototype. SQLite is the preferred candidate only if it meets the migration and recovery requirements; it is not yet selected. `UserDefaults` must not become the workout source of truth.

### Consequences

- UI completion and analytics must wait for local durability, not CloudKit availability.
- Existing APIs that return `Void` after remote persistence may need a typed receipt or an equivalent observable state.
- Sync status must not be confused with save status; offline completion can be successful locally while awaiting cloud sync.
- The storage engine remains an open implementation decision, but its safety and ownership contract is fixed by this ADR once accepted.

### Alternatives considered

- **Treat successful CloudKit save as the only success:** rejected because it makes offline completion impossible and conflates local durability with remote availability.
- **Treat enqueueing a sync mutation as a completed workout save:** rejected unless the workout payload itself is durably recoverable and available to resume after relaunch.
- **Choose a database before a persistence prototype:** deferred to avoid committing to a storage technology without measuring migration, corruption and query requirements.

### Acceptance evidence before implementation is considered complete

- Injected local-save failure leaves the workout open/recoverable and emits no successful completion, challenge award or completion analytics.
- Relaunch restores every entered set after a successful local write.
- Offline completion clearly reports local save plus pending sync; reconnect and repeated retry converge to one remote workout.
- Account switching and deletion tests prove pending mutations and caches cannot cross owners or replay after deletion.
- Corrupt or incompatible local data is quarantined/reported rather than read as empty and overwritten.

## Review checklist

- [x] Approve the canonical kg representation and legacy conversion rules in ADR-01.
- [x] Approve the static registry and explicit legacy-alias policy in ADR-02. Actual deployed names still require verification.
- [x] Approve ADR-03’s durability/sync contract.
- [x] Record product-owner approval and date for each accepted contract.
- [x] Choose system SQLite for workout checkpoints after a focused prototype; see `docs/phase-1-integrity.md` for alternatives, recovery behavior, evidence, and limits.
