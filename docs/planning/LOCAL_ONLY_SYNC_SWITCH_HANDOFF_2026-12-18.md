# Local-only sync, step 3 of 4: the switch (handoff, 2026-12-18)

Branch: `claude/local-only-sync-switch`, based on `claude/local-only-sync-transport` at `00196d7`.
Steps 1 and 2 are described in `LOCAL_ONLY_SYNC_CORE_HANDOFF_2026-12-18.md` and
`LOCAL_ONLY_SYNC_TRANSPORT_HANDOFF_2026-12-18.md`.

This step turns CloudKit off and the direct iPhone and Watch sync on. Health data now stays
on each device; the iPhone and the Watch exchange it over WatchConnectivity only.

Not verified on a device or in Xcode. This machine has no Swift compiler, so every change was
checked by reading only. Nothing here is pushed.

## What changed

### Storage

- `PersistenceBootstrap`: the ladder is now two rungs. The App Group store opens with
  `cloudKitDatabase: .none` and returns `.full`; if that throws, the in-memory recovery store
  (`.recovery`). The on-disk store is never deleted. The `cloudKitContainerID` parameter is gone.
- `PersistenceMode.localOnly` is removed (it could no longer happen), with the iPhone's
  "iCloud sync is paused" banner in `RootView` and the Watch's "iCloud sync paused" label
  (`IdleHomeWatchView.syncPaused`, `ContentView.isLocalOnly`).
- `BuildConfig.cloudKitContainer` is removed (nothing used it any more).

### Entitlements and capabilities

- Removed `com.apple.developer.icloud-container-identifiers`, `com.apple.developer.icloud-services`
  and `com.apple.developer.ubiquity-container-identifiers` from the iPhone, Watch and Watch
  complications `.entitlements` files and from the matching `project.yml` blocks.
- Removed `remote-notification` from `UIBackgroundModes` (`project.yml` and
  `PersonalOptimization/Info.plist`). It was only for CloudKit's silent pushes: the app's own
  notifications are local (`UNUserNotificationCenter`), Live Activities are updated locally (no
  `pushType`), and nothing registers for remote notifications. No target had `aps-environment`,
  so there was nothing to remove there.
- In the developer portal the iCloud capability can now be turned off for the App IDs (Xcode
  automatic signing should follow the entitlements). Not done here.

### CloudKit runtime code removed

- Settings > Data: the iCloud account row, its `CKContainer` status call and the
  `iCloudAccountStatus` state. The footer now says the data stays on the iPhone and Watch and
  that deleting the app deletes it, so keep an export.
- `HydrationSyncRepair.observeImports` (it only listened to CloudKit imports). `run` stays;
  `PhoneSyncCoordinator` calls it after applying Watch changes.
- `WatchScheduleSeeder` is deleted (file, `project.pbxproj` entries). The Watch never seeds the
  bundled schedule: the phone's snapshot replaces the Watch's schedule. `ScheduleSeedGate`
  drops `requiresCloudImport` and `cloudImportCompleted`; the phone's rule is unchanged
  (durable store, onboarding finished, not the quick profile).
- No `import CloudKit` or `import CoreData` remains in app code.

### Direct sync switched on

- iPhone: `PersonalOptimizationApp.runLaunchSequence` (durable store only; never under unit or
  UI tests) calls `PhoneSyncCoordinator.startShared(container:)` right after
  `WatchConnectivityService.shared.activateIfPossible()`. The coordinator lives in
  `PhoneSyncCoordinator.shared`.
- Watch: `PersonalOptimizationWatchApp.init` calls
  `WatchSyncCoordinator.startShared(container:onSnapshotApplied:)` after activation is requested,
  durable store only (recovery mode logs and skips). `onSnapshotApplied` reloads the
  complications (`WatchComplications.reloadAfterSync()`); the closure keeps the Watch-only type
  out of the shared coordinator file.
- After a snapshot the Watch does not run `HydrationSyncRepair`. The snapshot is the phone's
  already repaired copy, the Watch's unconfirmed changes are laid back on top with the same
  counter moves `HydrationService` makes, and a repair on the Watch could only write totals the
  phone does not have until the next snapshot overwrites them.
- WatchConnectivity activation is asynchronous, so the first sends at launch were dropped.
  New `SyncDelivery.sessionActivated`, yielded when the session reports `.activated` (and on the
  iPhone when a paired Watch gets the app, `sessionWatchStateDidChange`): the iPhone sends a
  snapshot and the history again, the Watch resends unconfirmed changes and asks for a snapshot.
- `WCSessionTransport.hasCounterpart`: on the iPhone, a paired Watch with the app installed.
  Without one, snapshots and history are not sent (no temporary files for every save on an
  iPhone without a Watch). Fakes default to true.

### Reset and restore

- `DataResetService.resetEverything` and `JSONImportService.restore` call
  `PhoneSyncCoordinator.shared?.dataWasReplaced()` once they succeed, so the Watch drops its
  copy and any change made against the old data. Both callers (the reset sheet and the restore
  screen) go through these functions. `shared` is nil in tests and on the Watch, where the call
  does nothing.

### User-facing text that claimed iCloud

Settings > Data footer, About footer, the reset sheet, the restore warning, the InBody empty
state, the "linked session not available" lift error, and the recovery screen icon
(`exclamationmark.icloud` to `exclamationmark.triangle`). The iCloud Keychain text for the API
key is unchanged (that still syncs through iCloud Keychain when the user chooses it).

### Comments

Comments that said rows travel by CloudKit were updated where they became false
(WatchConnectivityService, DailyLogStore, AppGroupContainer, ComplicationStore,
HydrationWatchView, FastCountdownTimelineProvider, HydrationComplication, ProfileService,
HydrationService, HydrationRules, WorkoutSyncPayload, WorkoutImportService, WorkoutEffortKinds,
AppSchema, a few others). Schema notes about CloudKit-compatible models were left as they are.

## What a user's existing data does on update

- iPhone: the same App Group store opens, now without CloudKit. Every row stays.
- Watch: its store also stays. The first snapshot replaces the Watch's profile, schedule,
  templates and streaks, and the snapshot window (8 days of logs, workout events, effort
  records, completions and prescriptions; 2 days of drinks). Older rows on the Watch stay as
  they were. Changes the Watch makes after the update go to the phone through the outbox.
- The copy already in iCloud is not touched by the app. The user can delete it in iOS
  Settings > Apple ID > iCloud > Manage Storage (the app's entry).

## Tests added or changed

- `PersonalOptimizationTests/Services/SyncSwitchTests.swift` (new): restore and reset start a
  new epoch and send the Watch the new data; a failed restore keeps the epoch; reset and
  restore with no shared coordinator; a Watch that would have passed the old seed gate starts
  with no schedule and then takes exactly the phone's, with one complication reload and none
  for a repeated snapshot; both sides send again on `sessionActivated`; no snapshot or history
  goes out without a Watch app to receive it.
- `PersistenceBootstrapTests`: new `testDiskStoreOpensWithoutCloudKitAndKeepsItsRows`
  (no CloudKit container identifier, not in memory, a saved row is there after reopening);
  `testDurabilityMapping` no longer checks the removed case.
- `WatchTrainMenuTests`: the seed gate test now covers the three remaining parameters
  (renamed `test_seedGate_phoneSeedsOnlyAfterFullOnboarding`).
- `FakeWCTransport` gained `hasCounterpart`.

Not run: there is no Xcode here. Run before merging:

```
xcodebuild -scheme PersonalOptimization -destination 'platform=iOS Simulator,name=iPhone 16 Pro' build test
xcodebuild -scheme PersonalOptimizationWatch -destination 'platform=watchOS Simulator,name=Apple Watch Ultra 2 (49mm)' build
bash scripts/check_schema_parity.sh
bash scripts/check_assets.sh
```

## Unsure until compiled

- `ModelConfiguration.cloudKitContainerIdentifier` in the new bootstrap test (read only, public
  in SwiftData as far as known).
- `#if os(watchOS)` inside `LiveWCSessionTransport.hasCounterpart` (explicit returns used).

## Known limits

- Cutover catch-up (`WatchSyncCatchUp`): the first time the Watch's direct sync starts, it
  queues its last 3 days of drinks, completions, finished workout events, effort records and
  finished sessions, so nothing CloudKit had not yet carried to the phone is lost. The phone
  adds only rows it lacks, by key. Minutes and fasts are left out (minutes would add twice).
  A drink deleted on an already-updated phone and still on a not-yet-updated Watch can come
  back once; it can be deleted again.
- A second iPhone or an iPad with the same Apple ID no longer syncs with the first.
- Deleting the app deletes the data; the export in Settings > Data is the way to move it.
- The iPhone builds a snapshot after every save even with no Watch (cheap fetches; nothing is
  sent).
- Limits listed in steps 1 and 2 still apply (session edits after sending, Achilles score,
  saves from other contexts, ledger saved after the SwiftData save).
- `Logger.cloudkit` is still declared but unused.

## Device-only checks

- The store opened without CloudKit stays writable (Core Data forces a store read-only if it
  was opened with persistent history tracking and is later opened without it; SwiftData is
  expected to keep history tracking on, but confirm a save works after updating from a
  CloudKit build, on both devices).
- First launch after update: the Watch gets a snapshot without any user action (activation
  then `sessionActivated`), and complications refresh.
- A drink, a fast and a workout on the Watch reach the phone with the phone app closed and
  then opened; the phone's change reaches the Watch with the Watch app in the background.
- Reset and restore on the phone clear the Watch's copy.
- An iPhone without a paired Watch: no errors logged on each save.
- Application context size in practice for a busy week.

## Step 4 (still to do)

Docs and privacy policy: CLAUDE.md tech stack and retention text (still says iCloud),
ARCHITECTURE, SECURITY, DATA_MODELS, TESTING, README, `docs/planning/APP_STORE_SUBMISSION_CHECKLIST.md`
(its push capability item is now obsolete), `docs/PRIVACY_POLICY.md` (shown in the app),
decision record 012 (recovery ladder) and a new decision record for local-only sync.
