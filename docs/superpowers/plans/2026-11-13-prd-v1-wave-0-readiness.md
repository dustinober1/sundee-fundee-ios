# Sundee Fundee PRD v1.0 — Wave 0 Readiness Plan

**Date:** 2026-11-13  
**Status:** Incremental implementation authorized; release authorization remains separate
**Source:** `Sundee_Fundee_iOS_PRD_v1.0.md` (prepared 2026-11-11)  
**PRD audit baseline:** `5263a6a`  
**Current code baseline reviewed:** `cb83b08e` on `feature/prd-wave-0`

## Goal

Refresh the PRD's commit-pinned findings against the current repository, establish the release/test gate, and make the architecture decisions needed to begin the P0 trust work safely. Wave 0 is complete when the evidence and decisions below are reviewed, the relevant tests pass, and the first P0 implementation slices have regression tests ready.

This plan does not authorize App Store upload, submission, production CloudKit schema changes, or a broad rewrite.

## Git and scope guardrails

- Work is on `feature/prd-wave-0`, created at `cb83b08e`. The branch includes six local commits currently absent from `origin/main`.
- Do not push or open a PR until the owner decides whether those six existing commits belong in the same delivery or should be separated. Do not rewrite local `main` history as part of this plan.
- The Watch scheme modification and untracked `.zcode/` plan were present before this plan was created. They are not part of this plan and must not be staged or committed without explicit review.
- Keep the existing platform constraints: iOS 18+, Swift 6 strict concurrency, CloudKit as the only sync backend, local guest mode, no external packages, semantic `AppTheme.*` tokens, optional HealthKit, and no paywalls.
- No App Store submission or upload.

## Current-checkout evidence refresh

| PRD item | Finding at `cb83b08e` | Wave 0 action |
|---|---|---|
| SF-005 — iOS CI | Initial filename-only inspection was insufficient: isolated regeneration confirmed that the project still resolved `ReminderServiceTests.swift` under the old `DomainTests` group and omitted four test/support files. | Repaired the generated project, added strict isolated parity checks and regression fixtures, and pinned Xcode/XcodeGen. Candidate-level CI and executed iOS evidence remain required. |
| SF-001 — unit-safe weights | Starting-weight calibration is present, but this alone does not demonstrate unit safety end to end. Active-workout starter logic still contains a hard-coded pounds-to-kilograms conversion, and starter rounding is fixed at five units. | Trace stored and computed quantities from max records through calibration, workout sets, Coach/Today, widgets, Watch and export. Add characterization fixtures before designing the canonical type. |
| SF-002 — durable completion | `finishWorkout` catches the primary workout-save error but continues into downstream effects and eventually sets `isComplete = true`. | Add failure-injection tests proving the session remains recoverable and no success effects fire before durable save. |
| SF-003 — guest migration | Migration still uses a manual list. Its enrolled-program fetch/save key is `"EnrolledProgram"` while app paths also use `"EnrolledProgramRecord"`. This requires confirming actual persisted legacy names before changing behavior. | Inventory record types and legacy names. Add all-record fixtures and source/destination parity tests before replacing the list. |
| SF-013 — readiness confidence | Low confidence still maps the calculated state to `.maintain` before the pain cap is applied; this can soften other cautionary states. | Add missing-data/metamorphic tests and agree on conservative low-confidence behavior before changing the policy. |
| SF-007 — social sharing | The PRD's cross-account CloudKit evidence was not validated in this pass. | Establish whether invitations are exposed as working. If so, gate them until a two-account test succeeds; do not claim sharing is verified without device/account evidence. |

These findings are source review, not proof of production impact. Recheck line references and record-type behavior against current code and test fixtures before implementation.

## Wave 0 work sequence

### 0.1 Establish a trustworthy baseline

1. Record branch, commit, toolchain, and test counts in the implementation PR.
2. Run `cd SundeeFundee && swift test`.
3. Run the iOS simulator test job from `.github/workflows/tests.yml` using the checked-in project.
4. Confirm the iOS suite executes a nonzero, expected number of tests; do not treat build success alone as test success.
5. Investigate any failure rather than rerunning until green. Keep unrelated pre-existing working-tree files out of test fixes.

**Exit criteria:** package and iOS simulator jobs pass on this exact commit, or a specific blocker with logs and owner is recorded.

#### Baseline run — 2026-11-13

- **Package:** `cd SundeeFundee && swift test` passed. XCTest reported **1,086 tests, 0 failures**; Swift Testing reported **255 tests across 35 suites, passed**. Some UserDefaults/App Intents tests are intentionally skipped on the macOS SwiftPM host because it lacks the required bundle identity.
- **iOS simulator:** not executed. `xcodebuild test` exited 70 before test discovery because installed CoreSimulator **1174.9.2** is older than the version required by Xcode **27.2 / build 27B52** (**1174.21.0**). No matching simulator destination was available.
- **Status:** package baseline passes; SF-005 remains open pending a compatible Xcode/Simulator run (locally or in CI). This is an environment blocker, not an app-test failure.

#### Phase 0 execution — 2026-11-13

See [Phase 0 gate runbook and inherited-commit review](../../phase-0-release-gate.md).

- Added exact Xcode 26.3/build 17C529 and checksum-pinned XcodeGen 2.46.0 configuration; CI uses `macos-15` and iOS 26.2/iPhone 17 Pro.
- Repaired the stale reminder-test path and four omitted test/support source references. Isolated generation matches the repaired project and committed shared schemes. The strict working-tree check still correctly rejects the owner's pre-existing Watch scheme modification.
- Ten gate regression tests pass, covering added/moved sources, scheme drift, wrong generator, missing/zero/truncated/below-floor/all-skipped XCTest logs, and missing pinned Xcode.
- Package suite with coverage passed: **1,093 XCTest + 255 Swift Testing tests**. The aggregate-count gate accepted the real log; coverage JSON is valid.
- Local-only CloudKit schema check passed. Workflow YAML parsed successfully.
- Generic simulator Release app build and Debug test-bundle build passed on local Xcode 27.2 after a platform-only fix for two watchOS-unavailable segmented picker modifiers in inherited `fb4bd3f8`.
- An attempted Release `build-for-testing` correctly failed because Release package modules are not built with `-enable-testing`; verification now separates Release app build from Debug test-bundle build, matching the CI workflow.
- User-authorized simulator runtime installation completed. Against source candidate `9a1a0f77`, the local iPhone 17 Pro/iOS 27.2 run on Xcode 27.2 passed: **1,108 XCTest reported / 7 skipped / 0 failures (1,101 non-skipped)** and **256 reported Swift Testing tests**. Valid xcresult/coverage retained locally; app-target line coverage is 81.17%. Existing disabled intent/snapshot suites remain an SF-022 coverage gap.
- Clean committed build inputs from `9a1a0f77` passed gate regressions, schema checks, and project parity. Local build/test evidence is green; the distinct Xcode 26.3 pinned GitHub run and release-scope sign-off remain pending. No workflow was dispatched, no branch pushed, and no production service changed.
- Reviewed all six inherited commits and documented release-acceptance risks; no inherited history or unrelated working-tree changes were rewritten.

### 0.2 Draft and review architecture decisions

ADR-01/02 and ADR-03's durability contract were accepted by the product owner on 2026-11-13. See [architecture decisions](../specs/2026-11-13-prd-wave-0-adr-proposals.md). The local-store engine remains deferred to a focused prototype. The summaries below describe the accepted direction, not completed implementation.

#### ADR-01 — Weight representation

- Use one canonical physical quantity internally (proposed canonical unit: kilograms), with explicit input and display units at boundaries.
- Keep equipment increments separate from conversion; convert first, then round for the selected bar/implement and display unit.
- Preserve legacy record values and their recorded unit; use a deterministic compatibility adapter and never infer a unit from a bare number.
- Include bodyweight and unloaded exercises as explicit cases.

**Decision tests:** equivalent kg/lb inputs remain physically equivalent within the PRD's pre-rounding tolerance; changing display preference does not mutate physical history.

#### ADR-02 — Record lifecycle registry

- Create a versioned, typed record registry as the shared inventory for migration, export, deletion, fixtures and coverage checks.
- Give each canonical record type an explicit storage name and explicit legacy aliases. Do not silently rename CloudKit record types.
- Record per-type migration, export and deletion policy, including owner scope and schema version.
- Treat fetch failure as failure, not as an empty category; keep migration resumable and source-preserving until destination verification succeeds.

**Decision tests:** every registered type is covered by lifecycle fixtures; legacy aliases are tested; parity checks compare stable IDs and essential fields.

#### ADR-03 — Persistence and save contract

- A workout is complete only after a durable, account-scoped local write. Cloud synchronization is a separate state.
- Represent local durability and cloud state explicitly (`saving`, `savedLocally`, `syncPending`, `synced`, `saveFailed` or an approved equivalent).
- Give queued mutations stable IDs and idempotent replay semantics; account deletion must prevent old queued writes from replaying.
- Preserve the current CloudKit-only backend constraint. Decide the durable local storage implementation and migration strategy before the XL local-first scope is estimated.

**Decision tests:** injected local-save failure preserves the session; relaunch restores entered sets; retry creates one completed workout; offline success is distinguishable from cloud sync.

### 0.3 Prepare P0 regression slices

**SF-001 first slice (2026-11-13):** Two failing calibration regressions reproduced equivalent kg/lb maxes producing 75 kg versus 170 kg prescriptions, and the 45 lb starter being labeled 45 kg. A canonical `WeightQuantity` conversion boundary now fixes these paths without rewriting stored records. Five additional quantity tests cover equivalence, round trips, display stability, equipment rounding and scaling. The full package suite passed with 1,093 XCTest tests and 255 Swift Testing tests. Quantity tests share the already-listed calibration test source so they remain included in the checked-in Xcode test target without regenerating unrelated project/scheme files. SF-001 remains open for configurable calibration increments, explicit bodyweight/unloaded representation, legacy workout unit provenance, and the remaining end-to-end consumers.

| Slice | Requirements | First regression evidence |
|---|---|---|
| Weight quantity seam | SF-001 | Parameterized kg/lb equivalence, legacy max fixtures, starter rounding and unit-switch history tests |
| Completion save truth | SF-002 | Primary-save failure, relaunch/resume, retry idempotency, no success analytics/challenge/HealthKit effects on failed save |
| Lifecycle inventory | SF-003, SF-010; foundation for SF-004/SF-022 | Registry coverage assertion, enrolled-program alias fixture, all-category migration/export parity, partial-fetch failure |
| CI/project parity | SF-005, SF-022 | Clean-checkout project generation/drift check, nonzero iOS test assertion, package and simulator jobs |
| Privacy and deletion | SF-004, SF-006 | Account-switch cache isolation and queue-deletion tests; widget snapshot invalidation matrix |

Do not combine these into one large refactor. Each slice should have its own issue/PR, tests, acceptance evidence, and any required migration note.

## Suggested delivery order after Wave 0

1. **P0 trust fixes:** SF-001, SF-002, SF-003, SF-004, SF-006; gate SF-007 if the live invitation flow is unverified.
2. **Decision consistency:** SF-011 through SF-017 and SF-021 after ADR-06 and domain review.
3. **Offline and portability:** SF-008 through SF-010; design SF-009 separately because it is XL.
4. **Experience and optimization:** SF-018 through SF-025 after core save and recommendation contracts stabilize.

This is a dependency order, not a release-date commitment.

## Wave 0 definition of done

- [ ] PRD findings have current source references and a verified / partially verified / not verified status.
- [x] ADR-01, ADR-02 and ADR-03's contract reviewed and accepted; storage-engine choice remains open.
- [x] Local package and iOS simulator test results recorded with nonzero executed counts; pinned GitHub evidence remains pending.
- [x] XcodeGen pinned and project drift checked against clean committed build inputs.
- [ ] First regression tests exist for SF-001, SF-002 and SF-003 before their production fixes begin.
- [ ] The six pre-existing local commits and the two carried-over uncommitted entries have an explicit disposition before push/PR.
- [x] No production schema change, App Store upload or submission occurs without separate authorization.
