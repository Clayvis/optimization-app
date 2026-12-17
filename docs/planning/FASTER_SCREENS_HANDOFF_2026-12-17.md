# Faster screens handoff (2026-12-17)

Branch `claude/faster-screens`, base commit `62ced5d`. Draft PR "Faster screens: bounded queries and no fetches per redraw".

## Scope

SwiftData history is kept forever, so unbounded `@Query`s and fetches in view bodies get slower every month. This branch bounds them or moves them out of `body`, with no intended behavior change (one deliberate fix: Hydration delete).

## Files changed

- `Views/TodayView.swift`: latest Health sync and newest unresolved write failure are single-row queries (predicate, sort descending, `fetchLimit = 1`, built in `init`). Plan section fetches today's blocks once and picks current/next with the new pure `ScheduleService.currentBlock(in:at:)` / `nextBlock(in:after:)`. StreakCounter rows come from a `@Query` (was a fetch in body). Removed unused `bootstrapServices(reset:)` parameter and the `"day streak" : "day streak"` ternary.
- `Modules/Schedule/ScheduleService.swift`: `currentBlock(in:at:)`, `nextBlock(in:after:)`; the fetching forms delegate to them.
- `Modules/Schedule/Views/NextBlockCard.swift`: takes `current`, `next`, `nowMinutes` from Today; no TimelineView, no fetch; doc comment fixed (it listed Start/Snooze buttons that never existed).
- `Modules/Training/Views/TrainingHubView.swift`: InProgressBanner queries only unfinished sessions; WeekAtAGlanceCard and TodaysSessionsCard bound sessions/effort records by a lower date in `init` (with calendar slack) and keep their exact in-body filters; tracking start via `WorkoutEffortService.historyStart()` (three one-row fetches); StartSessionGrid fetches the 60 newest finished lifts (it only read `prefix(60)`); TodaysSessionsCard builds `rows` once per render.
- `Modules/Engagement/Views/PrescribedWorkoutCard.swift`: prescriptions from two days back only.
- `Modules/Learning/Views/LearningHubView.swift`, `LearningTimerView.swift`: DailyLog queries bounded to yesterday onward (live rows); the running timer no longer scans logs every second.
- `Modules/Fasting/Views/FastingView.swift`: `FastingSnapshot` holds state, window, remaining end, plan, next window, manual flag and history. A task rereads it after start/end, on `.userStateChanged`, just past the next scheduled start/end, and at least once a minute. Only the ring is in the 1 s TimelineView.
- `Modules/Hydration/Views/HydrationView.swift`: `HydrationSnapshot` keyed by refresh trigger plus sync signature (no more `.id` subtree rebuild, no fetches per keystroke); effort-record query bounded to 9 days; service from `HydrationService.forUser`; today's log rows use a touch-and-hold Delete (`.contextMenu`, same `deleteEntry` call) because `.swipeActions` does nothing outside a List; hint text updated.
- `Modules/Hydration/HydrationService.swift`: `recentDays` uses one DailyLog fetch plus `HydrationTrainingAdjustment.dailyAdjustments` (one fetch) instead of three fetches per day.
- `Modules/BodyComposition/InBodyProgressView.swift`: training guidance computed on appear and after a focus save, not per keystroke.
- `Modules/Nutrition/Views/AddFoodSheet.swift`, `NutritionService.swift`: typing refilters foods only; meals reload on appear and mode change. `foods(matching:limit:)` narrows in the store (two bounded fetches with no query; `localizedStandardContains` prefilter then the original lowercase-contains test with one). New `hasFoods()` one-row check.
- Tests: `ScheduleServiceTests` (pure overloads match the fetching forms), `HydrationTotalsTests.test_recentDays_matchesPerDayTargetsAndTraining`, `NutritionServiceTests.test_foodsLimit_mixesUsedAndNeverUsedByTheSameOrder`.

## Verified

Only the local guards: `check_schema_parity.sh`, `check_assets.sh`, `git diff --check`, brace balance. No Swift toolchain here; CI is the first build and test run. Every accessibility identifier and label the UI smoke tests use is unchanged.

## Known risks (for CI or device)

- `#Predicate<BasketballSession> { $0.startTime == $0.endTime }` (column to column) in InProgressBanner: compiles, but SwiftData must translate it at run time.
- Fixed after CI: `($0.brand ?? noBrand).localizedStandardContains(needle)` threw "unimplemented SQL generation" (an Objective-C exception) in `NutritionService.foods(matching:)`. The brand match now reads only foods with a brand (`brand != nil`) and filters in memory; the name match stays in the store.
- Fasting: values other than the ring refresh at the snapshot cadence; a fast started or ended on the watch shows within a minute (was within a second).
- Hydration: `forUser` uses the user calendar time zone and placeholder targets on a config error (the old view showed an error screen instead).
- `recentDays` collapses duplicate effort records across the whole window before splitting by day (StreakService already does this); differs from the per-day path only for a duplicate pair straddling midnight.
- Today's streak chips now follow the StreakCounter `@Query` (and Observation on the rows) instead of the log-feedback token.

## Not done

- DailyWorkoutCard `events` (every completed WorkoutEvent): feeds lifetime XP and level (`DailyWorkoutProgress.totalXP` counts all distinct workout days), so a date bound would change the numbers. Needs a stored rollup first.
- Keying DailyWorkoutCard's seven queries by start of day: its predicates already depend only on the day; whether SwiftUI refetches when the parent's minute tick rebuilds the struct can only be measured on device (Instruments, SwiftData template). Left as is.

## Next steps

1. Watch CI (`build-and-test`, UI smoke). Fix compile errors first in TodayView `init`, TrainingHubView inits and FastingView.
2. On device: Fasting tab across a scheduled start/end; Hydration touch-and-hold Delete; Train with a long history.
