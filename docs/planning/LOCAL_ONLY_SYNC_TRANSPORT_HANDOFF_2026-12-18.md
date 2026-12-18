# Local-only sync, step 2: Watch save reporting and the phone/Watch link (handoff, 2026-12-18)

Step 2 of 4 in moving health data off iCloud (see `LOCAL_ONLY_SYNC_CORE_HANDOFF_2026-12-18.md`
for the why and the plan). Nothing here is switched on: no app entry point starts a
coordinator, and `SyncHooks.listener` stays nil, so every hook is a no-op and the app still
syncs through iCloud. Step 3 starts the coordinators and turns CloudKit off.

## What was added

- `Services/SyncHooks.swift`: hook points that use model types only (`SyncDrink`,
  `SyncHookEvent`), so the Watch complications target, which builds the hydration and fasting
  services, builds it too. `listener` is set only by `WatchSyncCoordinator`; `WatchChange(_:)`
  in `SyncSaveObserver.swift` turns an event into a change. `isApplyingRemote` is true while
  the Watch applies iPhone data, so those rows are never sent back.
- `Services/SyncSaveObserver.swift`: listens to `ModelContext.didSave` on the Watch's main
  context and reports rows that can go over as they are: new drinks, completions, workout
  events and effort records (new or changed), sessions once finished (lift and swim with a
  duration, basketball with an end after its start, custom with a duration), and prescription
  status changes. The phone adds each of these once, so a repeat is harmless.
- Explicit hooks where the value before the save matters: a drink edited (sent as the old one
  removed and the new one added), a drink deleted, every fast write, minutes added
  (LearningService, the coursework intent, the Watch learning view).
- `WatchConnectivityService`: `sendSnapshot` (application context, or a file above the 48 KB
  budget), `sendHistory` (file), `sendEnvelope` (queued userInfo that replaces any older
  queued copy, plus a live message when reachable), `requestSnapshot`, and `syncStream`,
  fed by the new context, file, message and userInfo handlers. Existing events are unchanged.
- `Services/WatchSyncCoordinator.swift`: keeps each change in the outbox, sends them (one
  message per burst), applies snapshots and history, resends what a snapshot did not confirm.
- `Services/PhoneSyncCoordinator.swift`: applies Watch changes, runs the repairs (DailyLog
  dedupe and water reconcile, streak recompute for workout, fasting, hydration and learning,
  practice streaks), posts the refresh notifications, and pushes a snapshot after its own
  saves and recomputes and whenever the confirmed point moves. History goes with the first
  push and then at most every 6 hours. `dataWasReplaced()` starts a new epoch (call it after
  a reset or restore in step 3).

## Loop safety

- `ModelContext.didSave` arrives before `save()` returns (a test checks this), so the
  `isApplyingRemote` flag around a snapshot keeps the Watch from echoing it.
- The phone pushes after an envelope only when the ledger moved or the envelope was refused,
  so a resend of changes it already has never starts a ping-pong.

## Tests

`PersonalOptimizationTests/Services/SyncTransportTests.swift`: observer timing and filtering,
service hooks, both coordinators end to end over two in-memory stores (a drink applied once
and confirmed, a phone reset dropping older Watch changes, history timing), and the
WatchConnectivity routing with the fake transport.

## Known limits (for step 3 or later)

- A session edited after it was sent is not updated on the phone (the phone keeps the first
  copy). Heart rate filled in later reaches the phone through the effort record, not the
  session row.
- The Achilles score saved with a basketball game's DailyLog is not sent.
- Saves from contexts other than the Watch's main context are not observed.
- The phone ledger is saved after the SwiftData save (unchanged from step 1).

## Step 3

Start `PhoneSyncCoordinator` in `PersonalOptimizationApp` and `WatchSyncCoordinator` in
`PersonalOptimizationWatchApp`, call `dataWasReplaced()` from reset and restore, back-fill the
Watch on first run, drop the CloudKit container options and entitlements, and test on a
paired device (context size, background delivery, the store opening without CloudKit).
