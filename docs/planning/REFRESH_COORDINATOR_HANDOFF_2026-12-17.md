# Refresh coordinator handoff (2026-12-17)

Branch `claude/refresh-coordinator`, base commit d52f722.

## Scope

A review found that RootView ran `ActiveStatusService.refresh` and `HabitReminderInstaller.refresh` from four places (launch `.task`, `.dailyLogsRecomputed`, `.userStateChanged`, scenePhase `.active`), each in its own unstructured Task. A burst of notifications (a water log posts several) ran overlapping refreshes, so Live Activity start/update and pending reminder rewrites could interleave. It also asked whether HealthKit reads were issued more than needed.

## Changes

1. `StatusRefreshCoordinator` (`@MainActor final class`, in `PersonalOptimization/Services/ActiveStatusService.swift`, so no project file edits).
   - `request(context:startIfNeeded:)` runs one refresh pass at a time. A request that arrives mid-run marks the coordinator dirty and returns at once; exactly one more pass runs after the current one, however many requests arrived. `startIfNeeded` of every folded request is OR-ed into that pass and reset after it.
   - The pass is injected (`init(refresh:)`, type `@MainActor (ModelContext, Bool) async -> Void`) as the test seam. `StatusRefreshCoordinator.shared` runs `ActiveStatusService.refresh` then `HabitReminderInstaller.refresh`, the same order as before.
2. `RootView` sends all four call sites through `refreshStatus(startIfNeeded:)`, which calls the shared coordinator. Launch still records a finished fast and cancels habit reminders before the first refresh; flags are unchanged (launch true, recompute false, user state `scenePhase == .active`, foreground true).
3. `HealthKitSyncService.syncToday()` shares one in-flight sync. Duplicate found: on cold launch `PersonalOptimizationApp.init` runs `syncToday()` and the first scenePhase `.active` runs `refreshToday()` at the same moment, each on a new service instance, so the full set of about 25 Health queries plus workout import ran twice concurrently and both wrote today's DailyLog. Watch workout start/end events and pull to refresh can overlap the same way. A file-private `@MainActor` registry keyed by `ObjectIdentifier(modelContext)` and the user-calendar day holds the running Task and its leader instance. A caller that arrives while one runs awaits it and copies `lastSyncedAt`, `lastSyncError` and `lastSyncDurationMs` from the leader, so Today's Health card and Diagnostics show the same outcome. A call after it finishes reads Health again (no freshness window). `sync(for:)`, `syncRange` and `refreshActivityToday` never join, so an observer delivery always reads the new sample.
4. Tests.
   - `StatusRefreshCoordinatorTests` (second class in `PersonalOptimizationTests/Services/ActiveStatusServiceTests.swift`): two requests during a parked run lead to exactly one more run; folded `startIfNeeded` is OR-ed; requests while idle each run with their own flag. The parked pass uses a continuation and `Task.yield()`, no sleeps.
   - `HealthKitSyncServiceTests.test_concurrentTodaySyncsShareOneHealthRead`: two instances on one context refreshing together fetch workouts once, the joiner adopts the leader's `lastSyncedAt`, and a later refresh fetches again.

## Skipped, and why

- `HealthKitObserverService.handleFastUpdate` and `handleUpdate` still call `ActiveStatusService.refresh(startIfNeeded: false)` directly, outside the coordinator. Routing them through it would add a reminder rewrite on every Health delivery, including background launches, which changes behavior. `DailyGoalLiveActivityController` already serializes its own `refreshInstance` calls, so Live Activity start/update ordering is protected there.
- Today screen: it issues no Health reads of its own beyond pull to refresh (now shared) and an authorization status check. No RecoveryCard or watch-readings query runs per redraw; Today reads DailyLog rows. TodayView.swift is untouched.
- `TrainingHubView.loadRecaps` (30 days of workouts) and `LastWorkoutRecapRow.latest` (60 days, Lift/Swim/Basketball/Custom session views) fetch once per appearance, never concurrently for the same data. A cache would hide a workout that just landed, so they are left as they are.

## Files changed

- PersonalOptimization/Services/ActiveStatusService.swift
- PersonalOptimization/Views/RootView.swift
- PersonalOptimization/Services/HealthKitSyncService.swift
- PersonalOptimizationTests/Services/ActiveStatusServiceTests.swift
- PersonalOptimizationTests/Services/HealthKitSyncServiceTests.swift
- docs/planning/REFRESH_COORDINATOR_HANDOFF_2026-12-17.md

## Verified

Only the local guards: `scripts/check_schema_parity.sh`, `scripts/check_assets.sh`, `git diff --check origin/main`, brace balance on the changed Swift files. No Swift toolchain here; CI on the draft PR is the only build and test run. `.work/state.json` is gitignored and was not updated from this worktree.

## Compile risks

- `StatusRefreshCoordinator.shared` is a `static let` initialised with a trailing closure whose type comes from `Refresh` (`@MainActor`). It passes the non-Sendable `ModelContext` to `@MainActor` calls in the same isolation.
- `syncToday()` captures `self`, the key and a `@MainActor` `LogBox` in `Task { @MainActor [self] in ... }`. The Task returns Void, so no `@Model` value is a Task result.
- `TodaySyncRegistry` is a file-scope `private` `@MainActor` enum with a `static var`, the same pattern as `HabitReminderInstaller` and `CoachService.planRequestWaiters`.
- Tests capture `self` (a `@MainActor` XCTestCase) in `Task { @MainActor in }`, as `CoachWorkoutPlanTests` does.

## Next steps

1. Watch CI on the draft PR; fix compile errors there.
2. Device check: log water from the Lock Screen action and in the app with the Live Activity showing; the island updates once and reminders stay correct. Cold launch with Health authorized: Diagnostics shows one sync time, and Console (category healthkit) shows "HealthKit sync joined the one already running for today" once.
3. Optional follow-up: decide whether observer-driven Lock Screen refreshes should also go through the coordinator.
