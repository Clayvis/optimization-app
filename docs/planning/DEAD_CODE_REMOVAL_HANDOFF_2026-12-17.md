# Dead code removal handoff (2026-12-17)

Branch `claude/dead-code`, base commit 62ced5d. Draft PR "Remove dead code left from earlier iterations".

## Scope

Remove code paths that a read-only review found dead, after a repo-wide grep over every target (app, Watch, Complications, Live Activity, unit tests, UI tests, project.yml). No @Model type or stored property removed. No WatchConnectivity message kind removed.

## Removed

1. Habit and learning reminder scheduling. `NotificationService.shared` was built with `usesLiveStatus: true`, so `scheduleFastStart`, `scheduleFastEnd`, `scheduleHydrationReminder` and `scheduleLearningReminder` never added a request, and the launch install fetched every CompletionHistory row for nothing. Removed: those four functions, the `usesLiveStatus` flag, `NotificationSuppressionRules`, `cancel(identifiers:)`, the private day/time key helpers, `LearningReminderInstaller.swift`, `LearningReminderScheduler.swift` (with `LearningReminderTime`), the launch call and `runLearningReminderInstall` in `PersonalOptimizationApp.swift`, and `IdentityCopy.Notification`. Kept: `cancelHabitReminders()` (RootView and SettingsView call it), the four legacy category ids and their registration (the cleanup filters on them; NotificationActionHandler routes them), `replaceHabitReminders`, `postNow`.
2. Partner-mode joint streak: `compute(partnerCurrentStreak:)`, `EngagementMetrics.partnerPaired/soloStreak/jointStreak`, the Diagnostics "Joint streak" row, two tests.
3. Rollout phase fasting defaults in `ScheduleConfig.swift` (`FastingWindowSpec`, `Phase1FastingDefaults`, `Phase2FastingDefaults`, `FastingDefaults`, `fastingDefaults`). The JSON key stays; `ScheduleConfigLoader` uses a plain `JSONDecoder()`, which ignores undeclared keys. `UserProfile.rolloutPhase` stays, commented as deprecated and kept for schema.
4. Unused `IdentityCopy` strings: `dayCompleteAll`, `dayPartial`, `mascotProudStreak`, `mascotAchievementPR`.
5. `NutritionService.startOfDay(_:)` (no caller), `LearningService.currentStreak(module:)` (test only, inserted a row on read) and its test.
6. `PersonalOptimizationTests/PlaceholderTests.swift`, `scripts/check_workout_progress.sh` (only an old audit doc mentions it).
7. `MascotIllustration.swift` comments corrected: the widget is MascotHomeWidget in the Live Activity extension; no complication target compiles the file.

Deleted Swift files were removed from the committed pbxproj with `pbx_remove.py`.

## Kept on purpose

- Persona decision-style inference from ScheduleSuggestion (item 5 of the brief): suggestion generation stopped on 2026-12-15 (fce2c06) and the inference looks back 60 days, so rows synced from earlier builds still feed it until about 2027-02-13. Remove after that.
- `CoachService.todaysPrescription` and `cachedInsight` (tests read state through them; `cachedInsight` backs the M3.6 perf budget test), `activeWeeklyProgram` (documented in DUO_WATCH_EFFORT_WOD_HANDOFF_2026-12-14), `AdaptiveNotificationTiming.estimatePreferredTime` (MILESTONES.md M3.5 plan), `BasketballService.shouldPromptHydration` and `logMinute` (MILESTONES.md M3 basketball plan; removing `logMinute` would also orphan `zone(for:)`), `SessionLifecycleService.recentFailures` and `StreakService.recordWorkoutLedger` (many regression tests observe or seed through them).
- `WorkoutEffortService.healthRead` is not dead: `WorkoutImportService` calls it.

## Verified here (guards only, no compiler)

`check_schema_parity.sh` passed, `check_assets.sh` passed, `git diff --check` clean, `balance.py` clean on every changed Swift file. CI pending.

## Known risks

- `NotificationServiceTests.pendingRequest` is a new `nonisolated static ... -> sending UNNotificationRequest` helper used to seed the fake center from a @MainActor test. It mirrors the service's own `makeRequest` pattern; CI confirms Swift 6 region isolation accepts it.
- `project.yml` still excludes `LearningReminderInstaller.swift` from the SharedLearning watch source. The file is gone, so the exclude is a no-op; project.yml was off limits for this change. Drop the line in a later project.yml edit.

## Next steps

Wait for CI on the draft PR. After 2027-02-13, remove the ScheduleSuggestion persona inference (`PersonaService.suggestionOutcomes`, `PersonaBehavioralInference.SuggestionOutcomes` and `inferDecisionStyle`, and their tests).
