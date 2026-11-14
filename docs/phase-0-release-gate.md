# Phase 0 — Reproducible build and test gate

## Status and authorization

Phase 0 provides CI/project-parity infrastructure and a review of the inherited feature commits. It is **not release approval**. An iOS compile success is not proof that simulator tests executed. No upload, archive-for-distribution, production schema deployment, or App Store submission is part of this gate.

## Pinned tools

- CI runner: `macos-15`.
- Xcode: **26.3, build 17C529**, selected per process using `DEVELOPER_DIR`, not a global `xcode-select` change.
- iOS test destination: **iOS 26.2, iPhone 17 Pro**.
- XcodeGen: **2.46.0**, exact release download and SHA-256 recorded in `.ci-toolchain.json`.
- Swift version: the compiler bundled with pinned Xcode, compiling in Swift 6 language mode.

The runner/Xcode combination was checked against the [macOS 15 runner inventory](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-arm64-Readme.md) on 2026-11-13. Tool pins are intentional; do not replace them with `latest` or an unversioned Homebrew install. The download digest was checked against the [XcodeGen 2.46.0 release](https://github.com/yonaskolb/XcodeGen/releases/tag/2.46.0) and the pinned installer was exercised locally.

`project.yml`'s `options.xcodeVersion: "16.0"` describes generated project compatibility metadata, not which Xcode runs CI.

## Gate behavior

`.github/workflows/tests.yml` runs on pull requests and pushes to `main`:

1. Verify the exact Xcode version/build and install checksum-pinned XcodeGen.
2. Run the gate's own Python regression tests and the existing local-only CloudKit schema check.
3. Generate a project in an isolated source mirror and compare `project.pbxproj` and all shared schemes byte-for-byte.
4. Run package tests with coverage and require aggregate execution floors: **1,000 XCTest + 240 Swift Testing**.
5. Build the Release configuration for the pinned simulator, then run hosted iOS unit tests with coverage and require **1,000 XCTest** tests.
6. Upload package logs/coverage, iOS build/test logs/xcresult and simulator inventory, and the parity diff on both success and failure.
7. Fail the aggregate **Phase 0 release gate** check if any prerequisite failed, was skipped, or was cancelled.

Repository administrators should require `Phase 0 release gate` in branch protection/rulesets. This work does not change remote repository settings or prove they are already required.

The known hanging `StoreKitSupportTipStoreIntegrationTests` remains explicitly excluded, as in the previous workflow. Removing that exclusion requires a separate diagnosis. Screenshot UI tests and real CloudKit/HealthKit device acceptance are not covered by this baseline unit-test job.

## Local commands

```bash
# Requires XcodeGen 2.46.0 on PATH; no repository writes.
PYTHONDONTWRITEBYTECODE=1 python3 scripts/ci/test_gates.py -v
python3 scripts/ci/project_parity.py

# Safe repair: update only project.pbxproj, never shared schemes.
python3 scripts/ci/project_parity.py --write-project

# Full package suite and coverage, from SundeeFundee/.
swift test --enable-code-coverage
swift test --show-codecov-path

# Log validation; test-process exit status must ALSO pass.
python3 scripts/ci/verify_test_counts.py /path/to/package-tests.log \
  --min-xctest 1000 --min-swift-testing 240
```

The drift checker copies source layout before generating, so it does not produce workstation-specific absolute paths or rewrite the original project/schemes. A moved or added test changes the generated project and causes an actionable failure. A missing/truncated log, a zero-test success, or a large individual-suite count without an aggregate footer cannot satisfy the count gate.

For a full manual regeneration, run XcodeGen 2.46.0 inside `SundeeFundeeApp`. First review uncommitted scheme changes; full regeneration can overwrite them. Never discard those changes automatically.

## Findings and repair

The old project still referenced `ReminderServiceTests.swift` under `DomainTests`, although it had moved to `DataLayerTests`. It also omitted:

- `TestSupport/DateFixtures.swift`
- `DomainTests/AutoregulationServiceTests.swift`
- `DomainTests/ProgressiveOverloadEngineTests.swift`
- `UI/WorkoutPreviewSheetTests.swift`

Checking that a filename appears in `project.pbxproj` is insufficient: its containing group determines the resolved path. Regeneration repaired these references. The initial readiness pass had not verified the group path; this is a correction to that assessment.

A generic simulator build additionally reproduced a watchOS compile error in inherited commit `fb4bd3f8`: two `.pickerStyle(.segmented)` calls in `WorkoutSimulatorSheet.swift` are unavailable on watchOS. Those modifiers are now guarded off on watchOS; its default picker remains available. The fix is limited to platform compatibility.

## Inherited-commit review

These six commits remain inherited on `feature/prd-wave-0`; none were dropped, rebased, or rewritten. Source review does not constitute release acceptance.

| Commit | Review result | Recommended release disposition |
|---|---|---|
| `e0aadc77` — celebration overlay / Coach banner | New overlay uses a hardcoded black dimmer and has no Reduce Motion handling. Needs accessibility and semantic-token review; ensure Coach copy matches the authoritative recommendation. | Hold release acceptance pending SF-018 and SF-011 review. |
| `1d4da619` — rest timer / breathing / recap | Timer view introduces fixed-size number fonts; recap always says “Momentum preserved across 4 weeks.” Breathing guidance and haptic/timer behavior need device and claims review. | Hold pending Dynamic Type/VoiceOver, background/foreground timer checks, and copy review. |
| `fb4bd3f8` — technique / simulator / program sharing | Confirmed watchOS compile error repaired in Phase 0. Simulator has independent load multipliers and PR-attempt guidance. Program ShareLink force-unwraps a web URL; app entitlements/router do not establish a program universal-link flow. External web destination is unverified. | Hold simulator/sharing acceptance pending SF-011/SF-021 and link validation. Technique UI needs device review. |
| `179087e7` — onboarding calibration | First weight-unit calibration fixes now have regressions. Existing onboarding test only checks exercise counts, not applied weights. “Calibrated” state is a Boolean; reachability, applied values, and interruption behavior need stronger evidence. | Hold pending SF-001/SF-019 end-to-end checks. |
| `b8cd0082` — analytics callouts | Replaces one hardcoded status color with a theme token; introduces additional presentation surfaces. No new causal training inference was demonstrated by this UI-only diff. Dark contrast and VoiceOver remain unverified. | Retain for integration; hold visual/accessibility acceptance pending SF-018/SF-020. |
| `cb83b08e` — HealthKit metadata | Adds metadata to the builder and a duration field. This does not establish accurate ring credit, duplicate prevention, or successful writes on a real device. | Retain for integration; hold HealthKit acceptance pending device checks and SF-002 idempotency. |

Recommendation: preserve the existing branch as the engineering integration baseline and review release scope separately. Do not promote the six commits as approved features merely because they are inherited. No branch surgery or release exclusion has been performed.

## Remaining owner/environment actions

### Local verification so far (2026-11-13)

- Nine Python gate regressions passed.
- Coverage-enabled package suite passed: **1,093 XCTest + 255 Swift Testing**; the aggregate-count gate accepted its log. Local coverage JSON parsed successfully (42.72% reported line coverage; this macOS-only baseline is not an iOS coverage target).
- Checked-in CloudKit schema validation passed without remote access.
- Release app build and Debug test-bundle build passed for generic iOS Simulator on local Xcode 27.2, including embedded Watch/widgets.
- Release `build-for-testing` was also attempted and failed because `@testable` imports cannot load Release modules built without `-enable-testing`. No production setting was weakened to work around it; Release app build and Debug test build are separate checks.
- Isolated source generation matches the repaired project and committed schemes. The strict working-tree check continues to reject the pre-existing Watch scheme edit, as intended.
- The user authorized Xcode's local iOS simulator runtime download; executed simulator tests remain pending installation.

### Actions still needed

- Run the pinned workflow on the eventual published candidate commit. Local Xcode 27.2 is not the CI pin; passing local package tests cannot substitute for that result.
- Supply a compatible simulator runtime locally or use pinned CI for executed iOS evidence. The local query refreshed the stale CoreSimulator service, but runtime/device inventory remained empty.
- Resolve the pre-existing uncommitted Watch scheme edit before using the working tree as a release candidate. The strict local drift check correctly flags it; the committed scheme matches generated output. It was not overwritten or staged.
- Leave the pre-existing `.zcode/` audit plan untracked unless the owner explicitly chooses otherwise.
- Approve the inherited-feature release scope and configure the required check in repository rulesets.

Until the iOS build/test gates and candidate-level CI evidence pass, **SF-005 and Phase 0 release readiness remain open**.
