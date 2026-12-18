# Observer refresh handoff (2026-12-18)

Branch `claude/observer-refresh`, base commit 2c3fa09. Follows `REFRESH_COORDINATOR_HANDOFF_2026-12-17.md`, whose "Skipped" section left the HealthKit observer paths outside `StatusRefreshCoordinator`.

## Scope

`HealthKitObserverService.handleFastUpdate` and `handleUpdate` called `ActiveStatusService.refresh(startIfNeeded: false)` directly, so a Health delivery could overlap a RootView refresh (launch, foreground, log, recompute) or another delivery, and Live Activity updates could interleave. All Lock Screen status refreshes from those paths now go through `StatusRefreshCoordinator.shared`, the instance RootView uses.

## Changes

1. `StatusRefreshCoordinator` (`PersonalOptimization/Services/ActiveStatusService.swift`).
   - `Refresh` gains a third argument, `reminders: Bool`. The shared pass runs `HabitReminderInstaller.refresh` only when it is true. Like `startIfNeeded`, `reminders` of every folded request is OR-ed into the next pass and reset after it.
   - `request(context:startIfNeeded:)` is unchanged for RootView: reminders true, and a request folded into a running pass returns at once.
   - New `requestAfterHealthDelivery(context:)`: startIfNeeded false, reminders false (the observers never started the activity or rewrote reminders before, so neither changes). It is coalesced like any request, but it returns only after a pass that started after the call has finished: its own pass when idle, otherwise the pass it folded into. This keeps the HKObserverQuery contract (completion handler after the work). Mechanism: pass counters (`passesStarted`, `passesFinished`) and a list of waiting continuations, each resumed when its pass number finishes; the drain's `defer` releases any waiter left over so no delivery can hang. `waitingCount` is exposed for tests.
2. `HealthKitObserverService`.
   - New init parameter `statusRefresh: StatusRefreshCoordinator? = nil`. Nil resolves to `StatusRefreshCoordinator.shared` unless `skipsDataSync` is true (the existing observer-routing tests then refresh no status, as before). Production uses `HealthKitObserverService.shared`, so it gets the shared coordinator.
   - `handleFastUpdate`: activity sync, then `requestAfterHealthDelivery`, then the in-progress workout nudge, the same order as before.
   - `handleUpdate`: 7-day sync and workout import, then `requestAfterHealthDelivery`.
   - `LiveHKObserverBackend` is unchanged: it still calls HealthKit's `completionHandler` after `handler()` returns, and on the error path at once. Every path through both handlers returns (none throws), so the handler is called on all paths.
3. Tests.
   - `StatusRefreshCoordinatorTests` closure takes the new argument and records `reminders`. New: a delivery during a parked pass does not return until the folded pass finishes and that pass is status only; a delivery while idle runs a status-only pass and the flag does not carry into a later request; a log and a delivery folded together rewrite reminders.
   - `HealthKitObserverServiceTests.test_observerFires_refreshStatusThroughCoordinatorBeforeReturning`: with an injected coordinator (the `init(refresh:)` seam), both observer paths run one status-only pass each before the handler returns.

## Where behavior could differ

- A Health delivery that arrives while a RootView refresh runs no longer runs its own overlapping refresh; it waits for the next coalesced pass. Its completion handler is therefore called later than before in that case (after the running pass and one more). If the delivery is the caller that started the drain, it also drains any passes folded in behind it before returning, as the first RootView caller already did.
- A pass that folds a RootView request with a delivery rewrites reminders (OR). Before, the delivery's refresh never rewrote reminders and RootView's always did; the union is the same work, done once.
- A burst of deliveries now runs one refresh plus at most one more instead of one per delivery.

## Left alone

- `TodayView.swift` (pull to refresh, `ActiveStatusService.refresh` at line 775) and `SettingsView.swift` (line 413) still call `ActiveStatusService.refresh` directly. Both were off limits for this change (other agents are editing them). They are the only direct callers left; routing them is a one-line change each to `StatusRefreshCoordinator.shared.request(context:startIfNeeded:)`.
- No observer path triggers a widget reload; `DailyGoalLiveActivityController` is reached only through `ActiveStatusService.refresh`.

## Files changed

- PersonalOptimization/Services/ActiveStatusService.swift
- PersonalOptimization/Services/HealthKitObserverService.swift
- PersonalOptimizationTests/Services/ActiveStatusServiceTests.swift
- PersonalOptimizationTests/Services/HealthKitObserverServiceTests.swift
- docs/planning/OBSERVER_REFRESH_HANDOFF_2026-12-18.md

## Verified

Only the local guards: `scripts/check_schema_parity.sh`, `scripts/check_assets.sh`, `git diff --check origin/main`, brace balance on the changed Swift files. No Swift toolchain here; CI on the draft PR is the only build and test run. No new files, so project.pbxproj is untouched. `.work/state.json` is gitignored and was not updated from this worktree.

## Compile risks

- `await withCheckedContinuation { waiters.append(Waiter(pass: pass, continuation: $0)) }` mutates `@MainActor` state inside the body closure; same pattern as `RefreshProbe.hold()` in the existing tests (`gate = $0`).
- `defer` in the async `enqueue` calls only the synchronous `resumeWaiters`.
- `await statusRefresh?.requestAfterHealthDelivery(context:)`: optional chaining on an async call.
- `HealthKitObserverService.init` reads `StatusRefreshCoordinator.shared` (a `@MainActor static let`) inside the `@MainActor` init body, not as a default argument.
- Test closures capture `@MainActor` reference types (`RefreshProbe`, `StatusPassLog`), never a mutable local `var`.

## Next steps

1. Watch CI on the draft PR; fix compile errors there.
2. Device check: with the daily Live Activity showing, walk until the Move number changes; the island updates once per burst. Log water while a workout is syncing; the island and pending reminders stay correct. With the app in the background, a new Health sample still updates the island.
3. Once TodayView and SettingsView are free, route their two direct `ActiveStatusService.refresh` calls through `StatusRefreshCoordinator.shared.request`.
