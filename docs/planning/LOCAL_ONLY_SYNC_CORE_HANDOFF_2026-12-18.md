# Local-only sync, step 1 of 4: shared sync core

Date: 2026-12-18
Branch: `claude/local-only-sync-core`

## Why

Clay asked (Dec 18) for the app to meet App Store standard without submitting, and chose to keep health readings on each device. Today every SwiftData model mirrors to the user's private iCloud database, and the Watch gets all of its data that way. Nearly every model holds health data, so the plan is to turn CloudKit off and have the phone and the Watch talk directly over WatchConnectivity.

The work is four PRs so each can be reviewed and tested on its own:

1. **This PR.** Wire format, matching rules, change handling, replica updates, outbox and ledger, with tests. Nothing calls it at runtime.
2. Transport and hooks: WatchConnectivity send/receive, and the Watch's write paths (HydrationService, FastingService, learning, CompletionHistoryWriter, WatchWorkoutFlow, LogWorkoutIntent) enqueue changes. Dormant behind a sync-mode switch.
3. The flip: `cloudKitDatabase: .none`, remove the `.localOnly` rung and its banners, WatchScheduleSeeder, the HydrationSyncRepair import observer, the Settings iCloud row, CloudKit entitlements and `remote-notification`; cutover backfill from the Watch.
4. Docs: SECURITY, ARCHITECTURE, CLAUDE.md, DATA_MODELS, TESTING, README, the App Store checklist, the bundled privacy policy, and a decision record.

## What this PR adds

All new files sit in `PersonalOptimization/Services/` and compile into both the iPhone and the Watch app.

- `SyncPayloads.swift`: `PhoneSnapshot` (rolling 8-day window, hydration 2 days, whole-table profile, schedule, templates and streaks), `PhoneHistory` (120 days of sessions, older effort records), `WatchChange` (12 change kinds), `WatchOp`, `WatchEnvelope`, `SyncCodec` (JSON plus LZFSE). Rows use the backup DTOs.
- `SyncKeys.swift`: how a row is recognized across devices without an ID column. Dates match within 1 second. Workout events match by `sourceID`, then HealthKit UUID, then day and kind for legacy rows; lifts by `sessionID`; effort records by `id`.
- `WatchChangeApplier.swift`: applies one change, or a whole envelope on the phone with a per-install watermark. Every kind is idempotent by key except `minutesAdded`, which the watermark protects. Moves the same DailyLog counters HydrationService does. Rolls back on error and leaves the watermark alone.
- `SnapshotBuilder.swift`: builds the snapshot and history from the phone store.
- `WatchSnapshotApplier.swift`: replaces the Watch's copy inside each window, then lays the Watch's unconfirmed changes back on top. Ignores stale generations and newer protocols. A new phone epoch (reset or restore) wipes the replica and drops changes made before it; the first epoch a Watch sees keeps them.
- `SyncState.swift`: `SyncLedger`/`SyncLedgerStore` (phone) and `WatchOutbox` (Watch), small JSON files in Application Support/Sync, file protection until first unlock. Not in SwiftData, so sync bookkeeping never reaches iCloud or a backup.

Other changes:

- `JSONImportService`: the `make*` factories are internal (were private) so sync and restore map fields the same way.
- `JSONExportService.swift` and `JSONImportService.swift` now also compile into the Watch app (`project.yml` and `project.pbxproj`). Checked that every type they use is already in the Watch build.
- `LogWorkoutIntent` stamps `sourceID: UUID()` on the manual WorkoutEvent it inserts, so two manual logs of the same kind on the same day stay two events after sync.
- `Logger.sync` category.

## Tests

`PersonalOptimizationTests/Services/SyncCoreTests.swift`, 19 tests on two in-memory stores (phone and Watch): codec round trip of every change kind; key matching; resent envelopes and renumbered changes don't double-count; delete reverses a drink; minutes add once per change number; refused epoch and protocol; workout rows, planned-to-done events and effort ratings; snapshot windows and a busy week under the 48 KB budget; a Watch drink survives a snapshot built before the phone saw it and is never doubled; stale snapshot ignored; reset wipes the replica and the outbox; history keeps an unsent lift; outbox and ledger survive a relaunch.

## Open for later steps

- Phone ledger watermark is saved right after the SwiftData save. A crash between the two could re-apply `minutesAdded` once. Every other kind is idempotent by key.
- The Watch keeps rows older than the snapshot window that it already holds; only a reset clears them.
- Device checks for step 3: application context size in practice, background delivery, and whether the store opened without CloudKit stays writable.
