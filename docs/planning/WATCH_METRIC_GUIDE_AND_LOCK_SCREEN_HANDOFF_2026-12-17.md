# Watch metric guide and Lock Screen timer handoff (2026-12-17)

Branch `claude/metric-explanations`, base commit `62ced5d` (main).

## Scope
1. Tap-to-explain for every tile on Today's "From your watch" card (HRV, resting heart rate, sleep, respiratory rate, blood oxygen, wrist temperature, steps, daylight).
2. Daily goal Live Activity: the timer names the block it counts, a tap opens Today, one clock read per timer range. Fasting and Workout Live Activities get explicit tap routes. Data reset ends the daily goal activity too.

## Files changed
- `PersonalOptimization/Modules/Engagement/Views/WatchMetricGuide.swift` (new, Foundation only): `WatchTrend`, `WatchMetricGuide` (one case per reading; title, meaning, whyItMatters, goodDirection, whatMovesIt, howToImprove, unitNote, trend noise bands, today-versus-usual sentence).
- `PersonalOptimization/Modules/Engagement/Views/RecoveryCard.swift`: `WatchReading` carries `metric` and `trend` (label now comes from the metric); tiles are buttons with hint "Explains this reading" and ids `today.watchReadings.<metric>`; new `WatchMetricSheet` opened with `.sheet(item:)`.
- `PersonalOptimizationTests/Modules/WatchMetricGuideTests.swift` (new).
- `PersonalOptimization/Modules/Engagement/LiveActivity/DailyGoalActivityAttributes.swift`: `State.countdownLabel(title:isNow:)`.
- `PersonalOptimizationLiveActivity/DailyGoalLiveActivity.swift`: Lock Screen countdown row "Deep work ends in 12:03" / "Lift starts in 1:20:00"; island uses the same words; `now` captured once; `.widgetURL(personaloptimization://today)` on the Lock Screen view and the DynamicIsland.
- `PersonalOptimizationLiveActivity/FastingLiveActivity.swift`, `WorkoutLiveActivity.swift`: `.widgetURL` to `fast` and `train` on Lock Screen and DynamicIsland.
- `PersonalOptimization/Views/RootView.swift`: explicit `"today"` route (it already fell through to Today by default).
- `PersonalOptimization/Services/DataResetService.swift`: `clearSystemState` also ends the daily goal activity.
- `PersonalOptimizationTests/Modules/DailyGoalLiveActivityControllerTests.swift`: countdown label test.
- `PersonalOptimization.xcodeproj/project.pbxproj`: the two new files (via pbx_add.py).

## Verified
Only the local guards: `check_schema_parity.sh`, `check_assets.sh`, `git diff --check`, brace balance, no em dashes. No Swift toolchain here; CI is pending and is the only build.

## Known risks
- Layout of the new Lock Screen row was not seen on a device. Text(timerInterval:) is width-greedy; it is capped at 76 pt.
- `ContentState` was not changed: `focusTitle` already existed and is filled by ActiveStatusService.
- Tapping a watch tile does not scroll anywhere; the sheet carries the numbers.

## Next steps
- Device check: tap each watch tile; read the Lock Screen and Dynamic Island with a block under way and one upcoming; tap each Live Activity and confirm the tab (Today, Fast, Train); run Settings > Data > Reset and confirm the daily goal card leaves the Lock Screen.
