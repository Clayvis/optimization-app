# Data integrity handoff (2026-12-17)

Branch `claude/data-integrity`, base commit 62ced5d. One commit per item.

## Scope and changes

1. Watch fast countdown complication no longer inserts a UserProfile.
   `FastCountdownTimelineProvider.makeEntry` fetches the profile read-only and falls back to a never-inserted `UserProfile()`. `ProfileService.swift` removed from the complications target (project.yml line under PersonalOptimizationWatchComplications, and its PBXBuildFile plus Sources entry in project.pbxproj).
2. App Intents share the app's store. New `PersistenceBootstrap.shared()` (opened once per process, `@MainActor`). The iOS app, the Watch app and `ModelContainerWrapper` use it. The wrapper is nil (logged) in recovery mode.
3. `LogLearningIntent` goes through `LearningService.logMinutes` (Japanese, guitar, music) on the user's time zone; coursework (no `LearningModule`) saves with `try` and records CompletionHistory. Both report errors in the dialog and post `userStateChanged`. `LogWorkoutIntent` saves with `try` and reports failures.
4. `LabDrawStore.dayKey(_:in:)` builds UTC midnight from local year/month/day (Gregorian). Reference JSON import passes UTC. Editor prefill uses `localDate(forDayKey:)`. Lists format with `LabDrawStore.dayFormat` (UTC).
5. `UserProfileDTO.metadataBlob` (optional) exported and imported. Coverage test lists every schema model as exported or `notYetExported`.
6. Manual fast window end = start + plan length (`FastingPlan.read`), not now + 1 h.
7. `CharacterStateService` paces hydration with `HydrationService.targetRange(for:).lowerBound` and `HydrationRules.paceFraction`; rest day via `DailyLogStore.dayChoice`; `lastTransitionAt` removed. `HydrationService.forUser` gained an optional `timezone`.

## Files changed

- PersonalOptimizationWatchComplications/FastCountdownTimelineProvider.swift
- project.yml, PersonalOptimization.xcodeproj/project.pbxproj
- PersonalOptimization/Services/PersistenceBootstrap.swift
- PersonalOptimization/PersonalOptimizationApp.swift, PersonalOptimizationWatch/PersonalOptimizationWatchApp.swift
- PersonalOptimization/AppIntents/StartCurrentBlockWorkoutIntent.swift, QuickLogIntents.swift
- PersonalOptimization/Modules/Biomarkers/LabDrawStore.swift, Views/BiomarkersView.swift, Views/MarkerDetailView.swift, Views/LabDrawEditorView.swift
- PersonalOptimization/Services/JSONExportService.swift, JSONImportService.swift
- PersonalOptimization/Modules/Fasting/FastingService.swift
- PersonalOptimization/Modules/Character/CharacterStateService.swift, PersonalOptimization/Modules/Hydration/HydrationService.swift
- Tests: BiomarkerParserTests.swift, Services/JSONExportImportTests.swift, Modules/FastingServiceTests.swift

## Verified

Only the local guards: `check_schema_parity.sh`, `check_assets.sh`, `git diff --check`, brace balance. No Swift toolchain here; CI is pending and is the only build and test run.

## Known risks

- `PersistenceBootstrap.shared()` uses a `@MainActor private static var`; App init and the intent wrapper both call it on the main actor.
- Existing lab rows keep their old keys. A draw entered 00:00 to 08:59 JST before this change is stored one day early and keeps showing that day; entering the same draw again now creates a second row on the correct day instead of merging.
- A manual fast that runs past the plan length now has a window end in the past; a Lock Screen pin started then is stale at once (before, it showed a moving one-hour countdown).
- Companion thirsty cues now use 110 to 190 oz targets instead of 64 oz, so they fire earlier in the day.

## Not exported yet (DataResetService's pre-reset backup loses these rows)

StreakCounter, WorkoutEvent, CompletionHistory, FreezeApplication, HealthKitWriteFailure, HydrationEntry, CoachInsight, CustomActivityTemplate, CustomActivitySession, ImplementationIntention, WeeklyReflection, CoachMemory, LapseEvent, MilestoneUnlock, Achievement, UserPersona, ScheduleGenerationRun, TokenUsageEntry, BackgroundTaskLog, FoodItem, FoodEntry, NutritionTargets. UserProfileDTO also still omits many profile fields (for example onboardingCompleted and the time anchors).

## Next steps

1. Watch CI on the draft PR; fix compile errors there.
2. Device check: run "Log learning minutes" and "Log water" from Shortcuts with the app killed, then confirm one DailyLog row for today and no `default.store` in the app sandbox.
3. Plan DTOs for the not-exported models before relying on DataResetService's backup.
