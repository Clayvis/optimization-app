# Achievements expansion handoff (2026-12-27)

## Scope

Clay asked (Dec 27) for many more achievements of all types that encourage using the app and healthy habits, for example a "Water Warrior" for hitting water 5 days in a row. Pirate wording when the Grand Line skin is on. The stuck-workout notification from the same message is a separate task and is not in this branch.

Base: `main` at `96cd146`. Branch `claude/more-achievements`.

## What changed

- 63 new achievements (87 total, the original 24 unchanged in id, wording and rule).
- New categories, shown after the original five: Hydration, Training, Sleep and Recovery, Nutrition and Body, Learning, Showing Up. Three new combos join the existing Combos section.
- Each new achievement carries an `AchievementGoal` (metric plus threshold). Evaluation and the progress line read the same goal, so a new achievement that fits an existing metric is one registry line.
- Locked goal-based achievements show a progress bar and "3 of 5 days" on the Achievements screen.
- Pirate wording for all 87 achievements and every category (`AchievementPirateCopy`), plus the header line. With the skin off the screen reads exactly as before plus the new rows.

## Files

| File | Change |
|---|---|
| `PersonalOptimization/Modules/Engagement/AchievementGoal.swift` | new: `AchievementMetric`, `AchievementMetricValues`, `AchievementGoal` |
| `PersonalOptimization/Modules/Engagement/AchievementMetricsBuilder.swift` | new: reads stored data once, measures every metric; pure run helpers |
| `PersonalOptimization/Modules/Engagement/AchievementRegistry+Expanded.swift` | new: the 63 definitions |
| `PersonalOptimization/Modules/Engagement/AchievementPirateCopy.swift` | new: pirate name and description per id |
| `PersonalOptimization/Modules/Engagement/AchievementRegistry.swift` | `goal` on definitions, new categories with pirate titles, `allAchievements = core + expanded`, evaluation uses the goal when present, `currentMetricValues()` |
| `PersonalOptimization/Modules/Engagement/Views/AchievementsView.swift` | skin-aware wording, progress line |
| `PersonalOptimizationTests/Modules/AchievementExpansionTests.swift` | new: 26 tests |
| `PersonalOptimization.xcodeproj/project.pbxproj` | hand-edited for the 5 new files (app target and unit tests) |

No schema change: unlocks still write `Achievement` rows. Nothing is deleted.

## Rules worth knowing

- Single-domain streak achievements use the streak engine's best run, `max(currentStreak, longestStreak)`, so past history counts. Water days follow the same target, freezes and travel or sick grace as the water streak.
- Combos that say "at once" (Full Stack, Fuel and Fire) use current streaks only.
- "Showing Up" counts days the user logged something in the app: a drink, food, a real workout (not a freeze, travel or sick day), a closed fast or learning minutes. Health syncs (sleep, steps) alone do not count.
- Comeback: a real workout after 7 or more days with none.
- Morning Tide: a drink logged before 10 AM local time.
- Superseded `DailyLog` duplicates are ignored.
- Sleep, steps, exercise minutes, mindful minutes, daylight and stand hours come from the Health values already synced into `DailyLog`.

## Verified

- `scripts/check_schema_parity.sh` passes.
- Catalog checked by script: 87 unique ids, unique standard and pirate names, every id has a pirate line, every metric is computed and has a unit.
- Swift has not been compiled outside CI. CI is the first build.

## Next steps

1. CI on the draft PR (Release build, iPhone 18 Pro unit and UI, iPhone Duo UI).
2. Merge only on Clay's yes.
3. Device check: open Dojo > Achievements with real data, confirm the progress lines and that the expected backlog of new achievements unlocked on first open.

## Not done (owner's call)

- No unlock toast or sheet for achievements (none existed before; milestones keep theirs).
- No achievement for streak freezes: the app spends freezes automatically, so it would not reflect a choice.
