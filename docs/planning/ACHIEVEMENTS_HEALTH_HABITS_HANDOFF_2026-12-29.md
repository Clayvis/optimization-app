# Achievements: health and habit expansion handoff (2026-12-29)

## Scope

Clay asked (Dec 27) for many more achievements that encourage using the app and healthy habits, for example "Water Warrior" for reaching water 5 days in a row, with pirate wording when the Grand Line skin is on. PR 58 built that on the old system; the Dec 28 overhaul (PR 60) rebuilt achievements on `main`, so PR 58 conflicts. Clay chose (Dec 29) to rebuild on top of `main`, adding only what it lacks.

Base: `main` at `60b18c6`. Branch `claude/more-achievements-v2`. Supersedes PR 58.

## What changed

- 51 achievements on top of the 140 already on `main` (191 total). Each is an `AchievementDefinition` with a metric and target, so the existing board, progress counter, pin and unlock path handle them unchanged.
  - Days in a row: water goal (3, 5 "Water Warrior", 14, 30), learning goal (7, 30), food logged (7, 30), active days (14, 30, 100).
  - Streak engine bests: workout (3, 7, 30), fasting (7, 30). Combos on current streaks: all four at 7, water and workout at 30.
  - Morning drinks before 10 AM (7, 30 days), perfect days (1, 30), comebacks after 7+ days away (1, 3), weekend workouts (10).
  - Health signals already in `DailyLog`: sleep (first night, 7h runs of 3 and 7, 7h nights 30 and 100), mindful minutes, daylight, stand hours, steps, exercise minutes.
  - Body: fasts of 16h+ and 18h+, 100 fasts, weigh-ins, InBody scans, first lab results.
- New categories: Sleep and Movement (`recovery`), Fasting and Body (`body`).
- Pirate wording: `AchievementPirateCopy` covers the first 24 achievements and all 51 new ones. `AchievementDefinition.title` and new `detail` use it while the skin is on; the Voyage island names for active-day series still win. Category titles have pirate names; "Voyage" stays. With the skin off every name, description and category reads as before.

## Files

| File | Change |
|---|---|
| `Modules/Engagement/AchievementCatalog+Health.swift` | new: the 51 definitions |
| `Modules/Engagement/AchievementPirateCopy.swift` | new: pirate name and description by id |
| `Modules/Engagement/AchievementRegistry.swift` | new metrics and counter units, two categories, pirate category titles, `title`/`detail`, `allAchievements` includes the expansion |
| `Modules/Engagement/AchievementProgress.swift` | `addHealthAndHabits` in the same history scan; `longestRun` internal; `comebackCount` |
| `Modules/Engagement/Views/AchievementsView.swift` | shows and searches `detail` |
| `PersonalOptimizationTests/Modules/AchievementHealthHabitsTests.swift` | new: 17 tests |
| `PersonalOptimizationTests/Modules/AchievementServiceTests.swift` | catalog count 140 to 191 |
| `PersonalOptimization.xcodeproj/project.pbxproj` | 3 new files hand-added |

No schema change. Read only: the scan writes nothing but the existing unlock rows.

## Rules worth knowing

- Water days use the same personal targets and training adjustment as `waterDays`.
- Workout and fasting runs read the streak engine (it bridges scheduled rest days); water, learning, food, sleep, steps and active runs count raw days in a row.
- Active days match the Voyage: water or learning logged, a closed fast or a credited workout. Health syncs alone do not count.
- Superseded `DailyLog` rows are ignored (the scan's predicate already filters them).

## Verified

- `scripts/check_schema_parity.sh` passes. Names and ids unique across all 191 (script check). Not compiled outside CI.

## Next steps

1. CI on the draft PR. 2. Merge only on Clay's yes. 3. Close PR 58 once this merges.
