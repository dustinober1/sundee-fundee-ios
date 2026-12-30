# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- Added review prompt moments for active-recovery sessions and Return to
  Training sessions, so finishing a deload or a comeback week can ask for an
  App Store rating at a natural high point.
- Added a satisfaction check before every App Store review prompt: ratings are
  asked only after a positive answer, and other feedback is routed to support.
- Challenge invites are now redeemable end to end: shared invites include a
  tap-to-join link, and opening it in the app lands on the join flow with the
  code already filled in.
- Added a shareable Coach Report: a plain-language PDF summary of sessions,
  training patterns, and pain and injury history to hand to a coach, trainer,
  or clinician. Generated on device from Export My Data and shared through the
  system share sheet.
- Added a Coach Report window covering the last 30 days, 90 days, or year.
- Added a Return to Training program for coming back after a break —
  postpartum, illness, extended time away, or another reason — that starts
  light and builds back week by week.
- Added a week-by-week preview of the Return to Training plan before starting
  it, so the whole load progression is visible up front.
- Added an Experience Level setting (Beginner, Intermediate, Advanced) in
  onboarding and Settings, used to calibrate starting-weight guidance.
- Added a Bar Weight setting and a per-side plate breakdown shown during
  barbell sets in an active workout.
- Added a Readiness Trend chart to Analytics, and a Home Screen / Lock Screen
  readiness widget.

### Changed

- Internal quality pass across the codebase: the domain layer is now
  Foundation-only (CloudKit, OSLog, and UserNotifications moved out to the
  data layer), force unwraps were eliminated outside screenshot seeding, the
  three snapshot widgets share one timeline provider, and SwiftLint runs
  clean of mechanical warnings. No user-facing behavior change.
- App Store screenshots now lead with benefit headlines (cycle-aware lifting,
  adaptive Coach Plans, progress) instead of raw screens, and the first three
  slots now show Today, Coach Plan, and Progress. Headlines appear only in
  screenshot captures, never in the shipping app.
- Tightened App Store keywords and added promotional text to lead search and
  the description fold with who the app is for.
- Return-to-lifting load guidance now recognizes non-injury returns alongside
  pain and injury. Where both apply the more cautious limit is used, and a
  ramp already in progress is never reset by starting a return.
- Today now opens with the day's primary action right under the greeting. The
  Shortcuts card moved into More Today (as an Explore section with Log a Max,
  Pain Log, Benchmarks, and Challenges).
- Accountability pods and the Apple Watch app are held back from this release
  until they work across accounts and devices.
- Actions chosen in More Today (start a workout, quick check-in, coach plan)
  now open reliably after the sheet closes.
- Error alerts now say what went wrong (for example "Insights unavailable")
  instead of a generic "Error", and Insights offers Try Again.
- Deleting a workout from history or a one-rep max now asks for confirmation.
- Number-pad fields (weight, reps, maxes, challenge targets) now have a Done
  button, and the active workout adds next/previous buttons between reps and
  weight and lets you drag the keyboard away.

- The skeleton loading shimmer and the Shark Week banner pulse now stop when
  Reduce Motion is on.
- VoiceOver no longer reads decorative icons in the active workout and cycle
  settings, and cycle-phase cards announce expanded or collapsed.
- The rest timer text now scales with Dynamic Type.

### Fixed

- Account deletion now removes your iCloud records type by type and checks that
  none are left, instead of relying on deleting the whole default zone.
- Deleting your account now finishes right away and returns you to the welcome
  screen. If Apple still lists the app under Sign in with Apple, you're shown how
  to remove it.
- Readiness can now suggest Recover when there isn't much data yet. Before, days
  with low scores were shown as Maintain.
- "This Week" on Today now counts only workouts you finish in the app, so it
  matches your weekly plan and updates after each workout. Before, it could also
  count walks, runs and other apps' workouts from Apple Health.
- Today no longer shows the same "Continue" suggestion twice.
- Missed-workout suggestions now check the days you actually planned. Before,
  they looked one day late, could flag a whole new week as missed on Sundays,
  and could count days from before you started using the app.
- Removed the "Recover this week" button, which never changed your schedule. A
  short note now says how many planned workouts you missed.
- Rising training volume no longer triggers a false plateau warning around New
  Year.
- Benchmark results can now be deleted. Each result in a benchmark's history
  has a menu with Delete Result (with confirmation), so a mistyped score no
  longer sticks. Benchmark save and load problems now show an alert instead of
  failing silently.
- The Today screen's "Start This Workout" button now opens the actual next
  session in your active program instead of a placeholder screen, and shows
  the real next incomplete session instead of a static day count.

### Notes

- Cycle phase patterns and symptom notes are left out of the Coach Report
  unless turned on for that specific report, and the report states on the page
  when they have been omitted.
- Coach Reports are built fresh from current data each time and are never
  generated in the background; nothing leaves the device until you tap share.
- Every Coach Report states that it describes self-logged training and is not
  a medical record.

## [1.6.5] - 2026-05-17

### Added

- Added Bands Only as a saved equipment default in onboarding and Settings.
- Added a broader band exercise catalog for Coach Plans, manual workout search,
  substitutions, and bundled content.
- Added the 8-week 100 Push-Ups bodyweight program with progressive volume,
  shoulder balance, and a final max-rep test.
- Added Today guidance with resume prompts, first-week checklist items, and
  recovery input reminders.
- Added a Program "Help Me Choose" quiz, progress snapshot cards, cycle
  confidence guidance, and deterministic workout-change explanations.

### Changed

- Benchmark results now appear in workout history immediately after logging,
  with score context and navigation back to the benchmark detail screen.
- Coach Plans and program sessions now support pre-start quick edits for
  shorter sessions, lower volume, swaps, removals, and restoring the original.
- Bands-only workout pools and substitutions now exclude barbell, dumbbell,
  kettlebell, cable, machine, and pull-up-bar requirements.
- Band exercises remain available for training but are excluded from one-rep
  max tracking and plateau detection.
- `MARKETING_VERSION` bumped to 1.6.5, build 12.

## [1.6.3] - 2026-05-15

### Added

- Added resistance-band Coach Plans for travel-friendly workouts.
- Added happy-path App Store review prompts after meaningful training wins.
- Added a discovery runbook for App Store search checks.

### Changed

- Updated Vanessa with a new barbell, burpee, and BikeERG ladder.
- Tightened cycle-aware coach copy and App Store discovery metadata.
- Refreshed App Store screenshots around Coach Plan, recovery context,
  and lifting progress benefits.
- `MARKETING_VERSION` bumped to 1.6.3, build 10.

## [1.6.2] - 2026-05-09

### Changed

- Refreshed the main navigation around Today, Workouts, Programs,
  Cycle, and Progress.
- Renamed product-facing generated workout copy to Coach Plan.
- Updated App Store metadata and screenshots for clearer cycle-aware
  strength training positioning.
- `MARKETING_VERSION` bumped to 1.6.2, build 9.

## [1.6.1] - 2026-05-03

### Fixed

- Ending a manually logged period now uses the user's actual end date
  when calculating cycle phase and calendar overlays. Short or irregular
  periods move out of Shark Week immediately after the logged end date,
  and longer periods stay in Shark Week through the date the user records.

### Changed

- `MARKETING_VERSION` bumped to 1.6.1, build 8.

## [1.5.1] - 2026-04-19

### Fixed

- Guest data now migrates to CloudKit on Apple sign-in — guest
  workouts, challenges, injuries, 1RMs, benchmark results, enrolled
  programs, settings, and celebration events are copied across
  atomically (source only cleared on full success). Previously this
  data was orphaned on-device after sign-in.
- Friendlier error copy across Settings load/save, Insights,
  Substitution picker, and Challenges (replaces raw
  `localizedDescription`).
- Labeled loading spinners in Challenges, Insights, Analytics, and
  Pain Tracking (no more context-free spinners).
- Variable shadowing in `ProgramsListView.startSession` renamed.

### Improved

- Parallelized fetches in `BenchmarkDetailViewModel.loadBenchmark`,
  `BenchmarksListViewModel.loadData`, and
  `ProgramDetailViewModel.startSession` — ~700ms total latency
  removed across those screens.
- `MaxesListViewModel` caches `UserSettings` at VM lifetime scope
  instead of refetching on every `.refreshable`.
- `DashboardView.loadActiveChallenge` accepts optional cached
  workouts to avoid a second `fetchAll("Workout")` when the stats
  tier already fetched.
- `ShareCardRenderer.render(_:aspect:)` is now async; the 3×
  `ImageRenderer` work is dispatched via `Task.detached` to remove
  the save-time main-thread stall.
- Empty state for Benchmarks when a category filter has no matches.
- Haptics on set complete, PR detection, challenge tier and
  completion, and share save/copy (via new centralized
  `HapticFeedback` helper).
- Dynamic Type support for icon sizes across Dashboard, Insights,
  Settings, Workouts, Benchmarks, Maxes, Challenges, Pain Tracking,
  Analytics, Cycle, and onboarding views.
- Combined accessibility elements on Settings link rows with explicit
  "opens in browser" labels for VoiceOver.
- Art Deco theme consistency: `Color.red/.orange/.green` replaced
  with `AppTheme.Accent.orange` / `AppTheme.Recovery.green` tokens in
  `SharkWeekBanner`, `CycleCalendarView`, and `PainTrackingView`.

### Internal

- New `DiagnosticsService` tracks record decode failures across
  `CloudKitClient` and `LocalDataClient`. Surfaced via a new
  Diagnostics section in Settings (only visible when there's
  something to show).
- `SyncQueue` now moves mutations to `stuckMutations` after
  `maxRetryAttempts` is exceeded instead of silently dropping them.
  Persisted across app launches under a new UserDefaults key.
  (Currently dormant — will light up once SyncQueue is wired into
  `DataClientFactory` in production.)
- `GuestDataMigrator` + unit tests for atomic guest→CloudKit data
  migration (failure-atomic: source is only cleared on full success).
- Removed dead `MaxRow` struct in `MaxesListView`.
- `CelebrationEvent.challengeCompleted(challengeTitle:)` case added
  so completion haptics can distinguish full completion from tier
  milestones.

## [1.5] - 2026-04-19

### Added

- Share Card Library (`UI/Share/`): unified `ShareCardRenderer` with four variants
  — Completed Workout, New PR, Cycle Insight, and Selfie Overlay (PhotosPicker) —
  rendered at 9:16 (Story) and 1:1 (Square) aspects with branded footer.
- `ShareCardSheet`: live preview, segmented aspect picker, native `ShareLink`
  export. Used from `WorkoutDetailView`, the active workout PR flow, and the
  dashboard cycle phase banner.
- Post-PR share prompt: `ActiveWorkoutSessionViewModel.pendingPRShare` surfaces
  a share sheet immediately when a new 1RM is detected.
- Dashboard cycle phase banner now has a "Share insight" context-menu action.
- In-flow swap on active workouts: "Swap exercise" menu on the current exercise
  card opens `SubstitutionPickerSheet` (backed by `DeterministicCoachService`);
  mid-exercise swaps confirm before clearing logged sets.
- Plateau badge on `MaxesListView` rows with popover showing the recommendation.
- Session load heat bar on program session cards (Light / Moderate / Heavy by
  total set count).

### Changed

- Legacy `WorkoutShareCardView` removed; its layout was ported into
  `CompletedWorkoutShareView` with two aspect ratios.
- `WorkoutDetailView` share pipeline now routes through `ShareCardSheet`.
- `MARKETING_VERSION` bumped to 1.5, build 4.

### Notes

- Dashboard insight cards (surfacing CoachInsightsResponse plateaus/trends in
  place of the summary snippet) and the Reschedule Week flow are planned for a
  follow-up release; underlying `DeterministicCoachService` wiring is unchanged.

## [1.4] - 2026-04-19

### Added

- Home Screen and Lock Screen widgets for Cycle Phase and Recovery Score
- Siri / App Intents: `StartWorkoutIntent`, `LogWorkoutSetIntent`, `GetRecoveryScoreIntent`, `ExerciseCatalogEntity`
- Pain and Cycle promoted to top-level tabs (new `CycleTrackingView`)
- Exercise catalog dropdown (`ExerciseCatalogMenu`) wired into 1RM entry
- Recovery Score infrastructure (calculator, CloudKit `RecoveryScoreRecord`, dashboard card, trend chart) — card hidden on dashboard pending algorithm rework
- App Group (`group.com.sundeefundee.shared`) + `SharedSnapshotStore` for widget data sharing

### Fixed

- Sign in with Apple: proper token revocation in `deleteAccount` with re-authentication
- CloudKit `serverRecordChanged` now merges server state and retries
- Decode legacy `Workout` records as `CompletedWorkoutRecord`
- `EnrolledProgramRecord` and `UserSettings` handle Bool-as-Int64 from CloudKit
- Workout exercises default to empty array for old CloudKit records; challenge tiers default when missing
- Deduplicate lifetime challenges on load
- Swift 6 concurrency fixes: static `AppIntent` properties, `SharedSnapshotStore.defaults`
- Settings save race serialized with cancellable task
- Force-unwrap cleanup in `SettingsView` and `ActiveWorkoutSessionViewModel`
- Settings now shows dynamic version from bundle (was hardcoded)

### Changed

- `MARKETING_VERSION` bumped to 1.4, build 3
- Removed unused iCloud Key-Value Store entitlement

## [1.0.0] - 2026-04-08

### Changed

- **Major: Repository consolidated to iOS-only.** The web application (Next.js PWA), Cloud Functions (Firebase), and all supporting infrastructure have been retired and archived. The repository now contains only the native iOS app (SundeeFundeeKit + SundeeFundeeApp).

### Removed

- `web-app/` — Next.js 16 PWA (211 files)
- `firebase/` — Cloud Functions for AI workout generation (14 files)
- `backend/` — Cloudflare Workers + teenybase wrappers (3 files)
- `scripts/` — Python marketing screenshot generators (2 files)
- `docs/` — Screenshots, app store copy, documentation (51 files)
- `plans/` — Historical planning documents (28 files)
- `.agents/` — Agent skill configurations (29 files)
- 11 root-level config files (package.json, firebase.json, wrangler.toml, etc.)
- Web-specific .gitignore patterns (node_modules, .next, coverage, etc.)

### Added

- `MIGRATION.md` — Documents the platform transition with archive location
- `.gitignore` updated for iOS/Xcode patterns
- `CLAUDE.md` rewritten for iOS-only architecture
- `README.md` rewritten with iOS project overview and setup instructions
- `CHANGELOG.md` — This file

### Technical Details

- Archive of all removed code: `sundee-fundee-archive-2026-04-08.zip` (4.1 MB, 335 files)
- Zero iOS build dependencies were affected (confirmed via cross-reference scan)
- Xcode project builds successfully post-cleanup
- All 60 unit tests pass post-cleanup
