# Trust and records — human-run acceptance

Status: **Not run**. This is a procedure, not passing evidence.
No real account deletion, authorization revocation or live destructive tests
were authorized or performed in this implementation session.

## Authorization and setup

- [ ] Obtain separate written authorization for each destructive scenario below,
      naming disposable Apple/iCloud accounts A/B, devices D1/D2 and environment.
      Never run deletion against a personal/production account by implication.
- [ ] Use a Development-entitled build and dedicated test accounts. Confirm the
      container/environment in build entitlements and CloudKit Dashboard before
      touching data. Do not deploy schema as part of this checklist.
- [ ] Record exact commit, app build, Xcode, OS, time zone, device/Watch model,
      network setup, tester and date. Keep account identifiers out of public logs.
- [ ] Capture **read-only** Development and Production schema exports through an
      authorized operator. Check `EnrolledProgram`/`EnrolledProgramRecord` and
      indexes separately in each environment; do not infer from fixtures.
- [ ] Export/backup disposable source data and record stable IDs/counts/essential
      fields privately. Establish expected account B sentinels before testing A.
- [ ] Use the registry (41 descriptors, 9 local surfaces) as the coverage sheet.
      Guest fixtures cover every migration descriptor; public shared records are
      exclusions, not missing private migrations. Do not seed live schemas/types
      without separate approval.
- [ ] Add cycle-sensitive widgets in all supported families and a paired Watch;
      create a Live Activity and notification where supported. Record safe and
      sensitive display expectations without publishing health screenshots.

## SF-003 — guest promotion, conflicts and recovery

For each case log expected/observed category counts, stable IDs, essential field
comparison, stage/failure UI, recovery action and artifact references.

1. **Happy path, empty destination:** D1 guest, log sets and manual period,
   symptoms/energy/pain, settings, program and other applicable registry records.
   Leave an unfinished journal checkpoint and completion claim. Sign in as A.
   Expect matching IDs/content, verified actual counts in Settings, no guest
   cleanup before verification and all workout entries recoverable.
2. **Non-empty A:** preseed distinct A records. Promote guest data with distinct
   IDs; existing records remain. For a deliberately conflicting stable ID with
   different content, expect explicit failure, no silent overwrite and preserved
   guest source. Remove the test conflict only with authorization; retry.
3. **Network loss:** interrupt during category read/write/verification. Confirm
   stage/category and actionable error; retry Guest Data Recovery without
   switching accounts. Existing guest workout/presence writers remain usable
   before cleanup; repeated retry yields one destination record per stable ID.
4. **Process interruption:** force quit at preparation, transfer, after receipt
   creation, during source cleanup, and before activation commit. Relaunch.
   Pre-receipt recovery must preserve complete sources; post-receipt recovery
   must use the destination-bound receipt and keep guest writes frozen until
   verification/cleanup finishes. Check entered sets, cursor, claims and counts.
5. **Identity failure:** revoke/deny credential lookup or attempt B while A's
   migration is pending. No copy to B and no new guest lifecycle may bypass the
   marker. Refresh sign-in with the original A, then retry. Corrupt recovery
   markers require support, never an empty fresh namespace.
6. **Overlap:** while restoring/promoting, tap sign-out, delete and sign-in
   repeatedly or foreground the app. Only one lifecycle operation proceeds; no
   late callback activates the wrong account. During sign-out, restore cannot
   reauthenticate the previous account.
7. **Profile isolation:** prime A's cached name/email, then sign in to B whose
   Apple authorization omits those fields. B must show B's existing profile or
   neutral fallback, never A's details, immediately and after relaunch. In an
   instrumented disposable build, fail profile-field removal and the final
   subject write separately: no new account activation on failure; relaunch
   must not attribute a partial/new profile to the old session. Keychain fault
   injection is automated evidence, not reproducible by toggling connectivity.

Stage-specific storage failures/corruption require an instrumented disposable
debug build; the normal UI cannot deterministically inject disk-full or
per-category failures. Attach automated fault-injection logs separately rather
than claiming manual coverage from a network toggle.

## SF-004 — destructive cases (separate authorization required)

1. **Queued/offline writes:** A/D1 edits offline; confirm pending/stuck entries
   and local checkpoints. Request deletion; expect durable intent, frozen queues
   and local writers before fresh-Apple-auth UI completes. Cancel reauth and
   verify writes cannot silently continue. Reconnect and retry deletion.
2. **Interrupted cleanup:** force quit during private deletion, public-owner
   cleanup, local purge and after `dataDeleted` persistence. Relaunch shows
   resumable deletion, no replay. Retry is idempotent. Check every registered
   private category and only A-owned public rows; B's sentinels must survive.
3. **Manual Apple access removal:** after data cleanup the app must sign out and
   show the steps for removing Sundee Fundee under Sign in with Apple. It must
   not claim that Apple access was removed. Follow the steps on the device and
   confirm they match the current Settings screens. Separately, force quit right
   after data deletion and relaunch: deletion finishes without another Apple
   sign-in. Sign in again without removing access: the account starts empty.
   See the [revocation decision](apple-revocation-decision.md).
4. **Delayed producers:** keep A's workout/readiness/cycle requests in flight
   while starting deletion. Let them return after cleanup. No snapshot or queued
   record may reappear. Check temporary exports/reports and local sidecar files;
   external copies already shared cannot be recalled.
5. **Same-device account switch:** sign out A, sign in B, foreground/relaunch,
   restore connectivity, open Train/Settings/export/widgets. B must not display
   A's snapshots/checkpoints or replay A's queue. Test with an active workout.
6. **Two devices:** D2/A offline with old queued writes; delete A on D1, reconnect
   D2 and reauthenticate. Check for resurrection in CloudKit and on both devices.
   **Open architectural limit:** no cross-device tombstones/full SF-008 ordering
   yet; any resurrection blocks acceptance, not a test to waive.
7. **Shared surfaces:** after sign-out/deletion/account switch inspect Lock Screen,
   all widget families, Watch, Live Activity and notifications immediately and
   after reboot/timeline refresh. No sensitive A values remain, including after
   a delayed producer from another process. A reload request is not visual proof.

## Export integration

- [ ] Export all populated categories and local journal/claims. Reconcile
      manifest counts/IDs with source, recorded units/time provenance and explicit
      exclusions; no invitation secrets or auth credentials.
- [ ] Inject one private and one local read failure in a disposable test build:
      conspicuous partial manifest/UI and retry, never apparently empty success.
- [ ] Begin export, switch account/delete before it returns: no stale export
      publication. Existing external shared files remain outside app control.

## Evidence and disposition template

| Case | Commit/device/environment | Expected | Observed | Artifact | Pass/fail/blocked | Owner |
| --- | --- | --- | --- | --- | --- | --- |
| Not run | — | — | — | — | Blocked/unperformed | Release owner |

SF-003 needs every seeded guest category and failure recovery verified. SF-004
needs interruption, no resurrection, auth removal and shared-surface proof.
Mocks and local simulator tests are supplemental, not real-account acceptance.
Pinned Xcode 26.3 CI, StoreKit hang exclusion, SF-008/SF-009 limits, qualified
privacy review and release-owner sign-off remain separately open.
