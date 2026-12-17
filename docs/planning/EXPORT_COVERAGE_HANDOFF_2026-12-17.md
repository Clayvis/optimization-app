# Export coverage handoff (2026-12-17)

Branch `claude/export-coverage`, base commit `d52f722` (main).

## Scope
The JSON export (Settings > Data > Export, and the pre-reset backup in DataResetService) covered 24 of the 46 SwiftData models in `AppSchema.current` (SchemaV14). This pass exports and restores every remaining user-data model, fills the stored fields missing from existing DTOs, and keeps every older backup importable.

## Gap found (before this change)
Models with no DTO (22): StreakCounter, WorkoutEvent, CompletionHistory, FreezeApplication, HealthKitWriteFailure, HydrationEntry, CoachInsight, CustomActivityTemplate, CustomActivitySession, ImplementationIntention, WeeklyReflection, CoachMemory, LapseEvent, MilestoneUnlock, Achievement, UserPersona, ScheduleGenerationRun, TokenUsageEntry, BackgroundTaskLog, FoodItem, FoodEntry, NutritionTargets.

Stored fields missing from existing DTOs:
- UserProfileDTO: 34 fields (sick day and travel windows, motivation style, onboardingCompleted, hydration quick picks, partner fields, recovery override, anchor events, last intake JSON, optimization focuses, travel follows device, sleep window, daily token budget, iCloud key sync, all time anchors, preferred training time, learning window).
- DailyLogDTO: musicMinutes, the 20 HealthKit fields, healthKitSyncedAt, metadataBlob (holds the dedupe row ID), supersededAt.
- ScheduleBlockDTO: isCustom, anchorEvent, anchorOffsetMinutes.
- LiftExerciseDTO: isCustom. SwimSessionDTO: waterTypeRaw. PrescribedWorkoutDTO: creativeTitle.

## Decisions
- Exported now (20): every model above except the two below. Fields mirror the model; enum-backed fields travel as raw strings and are written back raw, so a value from a newer build survives. Soft links (FoodItem.id, FoodEntry.foodID, CustomActivitySession.templateID, WorkoutEvent.sourceID, ImplementationIntention.scheduleBlockUUIDString) travel as stored. None of these models has a SwiftData relationship.
- Not exported (2), listed with the reason in the coverage test:
  - HealthKitWriteFailure: per-device sync diagnostic. An unresolved row drives the TodayView warning banner; restored onto another device it would show a stale warning that device cannot clear by retrying.
  - BackgroundTaskLog: per-device BGTaskScheduler run log; rows (including "running") describe another device.
- No model is a pure cache that is recomputed and safe to drop: StreakCounter is recomputed from history, but its freeze inventory is state; WeeklyReflection carries userNote; CoachInsight carries the user's feedback signal. All three are exported.
- Version stays 2. New keys are optional additions, so an older app build still reads a newer file (unknown keys are ignored).
- Restore rule for new keys: a type is wiped and replaced only when the backup carries its key (same rule as InBody scans, saved meals and effort records). A backup from before this change leaves those rows untouched.
- New fields on existing DTOs are `var x: T? = nil` (synthesized Decodable uses decodeIfPresent). Import keeps the model default when a non-optional field is absent; optional model fields take the backup value (absent is nil, the fresh row's value anyway).
- `ExportPayload.userPersonas` is an array so "key absent" stays distinct from "no persona".

## Files changed
- `PersonalOptimization/Services/JSONExportService.swift`: payload keys, 20 DTOs (Codable, Equatable), mappers, missing fields on 6 existing DTOs.
- `PersonalOptimization/Services/JSONImportService.swift`: conditional wipe for the new types, inserts, 20 factories, restore of the new fields on existing DTOs.
- `PersonalOptimizationTests/Services/JSONExportImportTests.swift`: coverage test now requires every schema model to be exported or deliberately skipped (lists must equal the schema), a test that one seeded row of every exported model appears in the payload, a lossless round trip for all 20 new DTOs (export, restore, export, compare), focused round trips (food id links and snapshot, streak freeze inventory, persona and intention, profile fields, DailyLog HealthKit fields and tombstone), and older-backup tests (no coverage keys; profile without the new keys).
- `PersonalOptimizationTests/Modules/ProgressionEngineTests.swift`: `test_restoredRowsDoNotChooseTheDefault` pinned "the export does not carry isCustom". It now strips `isCustom` from the export to model an older backup (same assertions); new `test_currentExportKeepsIsCustom`.
- Comment-only: `ProgressionEngine.swift`, `LiftService.swift`, `DailyLogStore.swift` (restore dropping isCustom or the DailyLog row ID now applies to older backups only).
- No new files, so no project.yml or project.pbxproj edits. No @Model changed.

## Verified
Local guards only: `scripts/check_schema_parity.sh` PASSED, `scripts/check_assets.sh` OK, `git diff --check origin/main` clean, brace balance clean, no em dashes added. No Swift toolchain here, so nothing was compiled or run; CI is the first build.

## Known risks
- Compile: one large `ExportPayload(...)` memberwise call (43 arguments). Each argument is independently typed; if the type checker is slow, hoist the fetches into locals.
- Compile: `XCTAssertEqual(payload.foodEntries, [])` relies on the literal promoting to an optional array.
- Behavior: restoring a current backup now restores LiftExercise.isCustom, DailyLog.metadataBlob (row IDs) and supersededAt. Rows that used to come back as live, unflagged duplicates now come back as the tombstones and row IDs they were.
- `JSONImportService.restore` has no UI caller in the app (only tests); a restore flow is still to be built.

## Next steps
1. Wait for CI; fix any compile error in the three Swift files above.
2. Run `JSONExportImportTests`, `DataExportImportTests`, `ProgressionEngineTests`, `NutritionPhase2Tests`, `InBodyCoachTests`, `LiftServiceTests` on a simulator.
3. Device check: Settings > Data > Export, open the JSON, confirm the new keys (`foodEntries`, `userPersonas`, `streakCounters` and the rest) are present.
