# One "today" handoff (2026-12-18)

Branch `claude/one-today`, base commit 2c3fa09.

## Scope

`UserCalendar` (`PersonalOptimization/Services/UserCalendar.swift`) is the documented single source of truth for day boundaries, but a set of files still computed "today" with `Calendar.current` or a hand-built `Calendar(identifier: .gregorian)` in `TimeZone.current`. This change routes those sites through `UserCalendar`. Today `UserCalendar.current(modelContext:)` returns a gregorian calendar in `TimeZone.current`, so for a gregorian device this is a consistency change with no behavior change. Out of scope (other agents edit them): TodayView.swift, CoachService.swift, SettingsView.swift, JSONImportService.swift.

## Changes

1. `UserCalendar` gains two `nonisolated` helpers.
   - `deviceCalendar()`: gregorian in `TimeZone.current`, exactly what `current(modelContext:)` returns today. For code that cannot reach a ModelContext: a SwiftUI view `init` that bounds a `@Query` window (the environment is not readable there), a `#Preview`, a default argument. `current(modelContext:)` now starts from it and sets the timezone from `timezone(modelContext:)`, so the two cannot drift apart silently.
   - `withLocaleWeekStart(_:)`: copies `Calendar.current.firstWeekday` and `minimumDaysInFirstWeek` onto a calendar. Used only by the Training week grid so its week keeps starting on the device week start (see "Where behavior could differ").
2. Sites with a ModelContext now use `UserCalendar.current(modelContext:)`:
   - `PersonalOptimizationApp.swift`: UI-test fixtures (profile dob, NutritionService calendar, yesterday's meal, today's suggested lift) use one `fixtureCalendar`.
   - `AppIntents/QuickLogIntents.swift`: coursework minutes and LogWorkoutIntent day (were hand-built from `UserCalendar.timezone`).
   - `Learning/Views/LearningHubView.swift` (DailyPracticeHero, ModuleCard) and `LearningTimerView.swift`: today's log lookup. Each gained `@Environment(\.modelContext)`.
   - `Lift/Views/NewLiftWorkoutView.swift` (today's lift plan), `LiftSessionView.swift` (in-progress session for today).
   - `Training/Views/TrainingHubView.swift`: WeekAtAGlanceCard week (with `withLocaleWeekStart`); WeekDayDots now takes the card's calendar instead of reading `Calendar.current`.
   - `Engagement/Views/DailyProgressBars.swift` (today's log, session calorie estimate, hydration target), `JourneyView.swift` (heat map and comparison days; the `timezone` stored property is gone), `RecoveryCard.swift` (WatchReadingsCard gained `@Environment(\.modelContext)`; preview seed), `PrescribedWorkoutCard.swift` (`todays`), `WeeklyReflectionCard.swift` (current week's Monday).
   - `PersonalOptimizationWatch/Views/LearningWatchView.swift`: `addMinutes` and `todayLog`. `UserCalendar.swift` is a member of the iOS, Watch and WatchComplications targets (project.pbxproj Sources phases A86DBD89..., D2804951..., CD32E0E4...), so the watch file uses it directly. The existing `try?` there got its justification comment.
3. Sites with no ModelContext use `UserCalendar.deviceCalendar()`:
   - `@Query` window bounds in view inits: LearningHubView (2), LearningTimerView, TrainingHubView (WeekAtAGlanceCard with `withLocaleWeekStart`, TodaysSessionsCard), DailyWorkoutCard, WatchReadingsCard, PrescribedWorkoutCard.
   - `TrainingHubView.StartSessionGrid.loadRecaps` 30-day Health window, TrainingHubView and SurpriseInsightCard previews.
   - `TokenBudgetService.init` default `calendar:` (was `.current`). `forUser` already used `UserCalendar.current`; `LabInterpretationService` and the tests use the default.
4. Tests: `DSTBoundaryTests` gains `test_userCalendar_deviceCalendar_matchesContextCalendar` and `test_userCalendar_withLocaleWeekStart_keepsDeviceWeekRules`.

## Where behavior could differ

- Non-gregorian device calendar (Settings > Calendar set to Japanese, Buddhist, Hebrew, Islamic, ...): `Calendar.current` used that calendar. Day boundaries (`startOfDay`, `isDate(_:inSameDayAs:)`, `byAdding: .day`) are midnight-to-midnight in every Foundation calendar, so they are unchanged. Two places did read calendar units:
  - `TokenBudgetService.spentThisMonth()` via the default init (LabInterpretationService): `.year/.month` month start. With a lunar calendar this was the lunar month start; it is now the gregorian month start, matching `forUser`. Diagnostics only.
  - `PersonalOptimizationApp` UI-test fixture dob `DateComponents(year: 1995, month: 1, day: 1)`: now always gregorian 1995-01-01. Test-only.
- Week start: the Training week card used `Calendar.current.dateInterval(of: .weekOfYear)`, which follows the locale or the user's first-day-of-week setting. A bare `Calendar(identifier: .gregorian)` is not guaranteed to carry that, so the card applies `withLocaleWeekStart` and keeps its old week start. `WeeklyReflectionCard` computes an ISO Monday from `.weekday` (1 = Sunday in gregorian), which does not read `firstWeekday`; unchanged.
- Future pinned home timezone: if `timezone(modelContext:)` ever stops returning `.current`, the `deviceCalendar()` query bounds in view inits would be in the device zone while the body decides "today" in the pinned zone. Bounds with a day or more of slack (Learning, TodaysSessionsCard, PrescribedWorkoutCard, effort records) tolerate that; the exact `[day, tomorrow)` windows in DailyWorkoutCard and WatchReadingsCard and the week-start bound in WeekAtAGlanceCard would need slack added at that point. Documented on `deviceCalendar()`.
- `JourneyView` captured `TimeZone.current` when the view was created; it now reads it on each body pass. Only differs if the device zone changes while the screen stays up.

## Left alone

- `TrainingHubView.swift` time formatter `f.timeZone = TimeZone.current`: display formatting, which UserCalendar's doc says not to route through it.
- No other `Calendar.current` remains in the changed files except inside `UserCalendar.withLocaleWeekStart` (intentional) and comments.

## Files changed

- PersonalOptimization/Services/UserCalendar.swift
- PersonalOptimization/PersonalOptimizationApp.swift
- PersonalOptimization/AppIntents/QuickLogIntents.swift
- PersonalOptimization/Modules/Learning/Views/LearningHubView.swift
- PersonalOptimization/Modules/Learning/Views/LearningTimerView.swift
- PersonalOptimization/Modules/Training/Lift/Views/NewLiftWorkoutView.swift
- PersonalOptimization/Modules/Training/Lift/Views/LiftSessionView.swift
- PersonalOptimization/Modules/Training/Views/TrainingHubView.swift
- PersonalOptimization/Modules/Engagement/Views/DailyProgressBars.swift
- PersonalOptimization/Modules/Engagement/Views/SurpriseInsightCard.swift
- PersonalOptimization/Modules/Engagement/Views/DailyWorkoutCard.swift
- PersonalOptimization/Modules/Engagement/Views/JourneyView.swift
- PersonalOptimization/Modules/Engagement/Views/RecoveryCard.swift
- PersonalOptimization/Modules/Engagement/Views/PrescribedWorkoutCard.swift
- PersonalOptimization/Modules/Engagement/Views/WeeklyReflectionCard.swift
- PersonalOptimization/Services/TokenBudgetService.swift
- PersonalOptimizationWatch/Views/LearningWatchView.swift
- PersonalOptimizationTests/Modules/DSTBoundaryTests.swift
- docs/planning/ONE_TODAY_HANDOFF_2026-12-18.md

## Verified

Only the local guards: `scripts/check_schema_parity.sh`, `scripts/check_assets.sh`, `git diff --check origin/main`, brace balance on the changed Swift files. No Swift toolchain here; CI on the draft PR is the only build and test run. No new files in any target, so project.pbxproj is untouched. `.work/state.json` is gitignored and was not updated from this worktree.

## Compile risks

- `nonisolated static func` inside the `@MainActor enum UserCalendar`; they touch only `Calendar` and `TimeZone` (Sendable) and `Calendar.current`.
- `TokenBudgetService.init(... calendar: Calendar = UserCalendar.deviceCalendar())`: default argument calls a nonisolated function, so it is legal from any isolation.
- New `@Environment(\.modelContext)` on private view structs that already have an explicit `init` (DailyPracticeHero, ModuleCard, LearningTimerView, WatchReadingsCard): property wrappers with no init argument, so the inits are unchanged.
- `WeekDayDots` gained a stored `let calendar: Calendar`; its only caller passes it.

## Next steps

1. Watch CI on the draft PR; fix compile errors there.
2. Device checks: on a phone with Settings > General > Language & Region > Calendar set to Japanese, the Train tab week card still starts on the same weekday as before and the dots match; Learning ring, Today progress bars and the Lift "today's plan" row show today's values just after midnight.
3. Remaining `Calendar.current` day math outside this file list (grep `Calendar.current.startOfDay` across PersonalOptimization/) can follow the same pattern once TodayView/CoachService/SettingsView/JSONImportService edits land.
