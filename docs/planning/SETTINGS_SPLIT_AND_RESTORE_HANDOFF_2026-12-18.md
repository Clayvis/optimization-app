# Settings split and restore screen handoff (2026-12-18)

Branch `claude/settings-restore`, base commit 2c3fa09 (main). Draft PR "Split Settings and add Restore from export".

## Scope

1. Split `PersonalOptimization/Views/SettingsView.swift` (806 lines) into files under `PersonalOptimization/Views/Settings/`. Pure move: labels, accessibility identifiers and logic unchanged.
2. Give `JSONImportService.restore` a caller: a restore sheet reachable from Settings > Data.

Not touched: TodayView, CoachService, HealthKitObserverService, RootView, any @Model.

## Commits

1. `318c9d8` Split SettingsView into section files under Views/Settings.
2. `56358b1` Add Restore from export to Settings > Data.
3. This handoff.

## Files

| File | Lines | What |
|------|-------|------|
| `Views/SettingsView.swift` | 108 | Stored state, body, screen chrome and sheets, section order in the form, preview |
| `Views/Settings/SettingsDataSection.swift` | 189 | Data section, iCloud status, HealthKit refresh, export, `ExportFile`, new restore row |
| `Views/Settings/SettingsProfileSections.swift` | 166 | Profile, Body, Time zone, Quiet hours, Fasting, Hydration, Goals & equipment |
| `Views/Settings/SettingsRemindersSection.swift` | 58 | Reminders section and `remindersChanged` |
| `Views/Settings/SettingsScheduleSection.swift` | 66 | Schedule section and `lastGeneratedText` |
| `Views/Settings/SettingsAISection.swift` | 81 | AI section, `apiKeyStatusText`, `refreshAPIKeyStatus` |
| `Views/Settings/SettingsCoachingSections.swift` | 182 | Links (Achievements, About, feedback mail), Mascot, Coaching, Training, Streak grace, `feedbackMailtoURL` |
| `Views/Settings/ResetAppSheet.swift` | 64 | `ResetAppSheet`, moved unchanged |
| `Views/Settings/RestoreDataView.swift` | 225 | New restore sheet |
| `Views/Settings/RestoreFileSummary.swift` | 127 | New pure summary of an export file |
| `PersonalOptimizationTests/Services/RestoreFileSummaryTests.swift` | 105 | New unit tests |
| `Services/JSONImportService.swift` | +5/-1 | `nonisolated static let supportedVersions = 1...2`, used by the existing version guard |
| `PersonalOptimization.xcodeproj/project.pbxproj` | | New `Settings` PBXGroup under Views (path `Settings`); the nine app files in the iOS app Sources phase; the test file in the PersonalOptimizationTests Sources phase |

`project.yml` globs `PersonalOptimization/` and the test folder, so it needed no change.

## Split details

The inline sections in the old `profileForm` became `func <name>Section(profile:) -> some View` builders in extensions, each declaring its own `@Bindable var profile = profile` where it uses `$profile`, the same pattern `graceModeSection` already used. `profileForm` now lists the same 16 sections in the same order.

Access widened from `private` to internal (needed because extensions in other files cannot see `private`):

- Stored: `modelContext` (@Environment), `travelDays`, `graceFeedback`, `showingKeyEntry`, `apiKeyStatus`, `lastSyncDate`, `hkSyncBusy`, `hkSyncFeedback`, `iCloudAccountStatus`, `exportData`, `exportFeedback`, `showingResetSheet`, `showingFastingPlan`, `bodySyncFeedback`, `notificationFeedback`, `requestingNotifications`, `reminderFeedback` (@State); `fastStartReminder`, `fastEndReminder`, `workoutReviewReminder`, `workoutDetection`, `workoutReviewMinutes` (@AppStorage).
- Members the main file calls: `dataSection`, `remindersSection`, `graceModeSection(profile:)`, `refreshAPIKeyStatus()`.
- New internal builders (were inline code): `profileSection`, `bodySection`, `timeZoneSection`, `quietHoursSection`, `fastingSection`, `hydrationSection`, `scheduleSection`, `goalsSection`, `aiSection`, `linksSection`, `mascotSection`, `coachingSection`, `trainingSection`.
- New in commit 2: `@State var showingRestoreSheet`.
- Still private: `profiles` (@Query), `screen`, `profileForm`, and every helper used only inside its own file.

Comment-only edits while moving: three em dashes in comments became a colon or comma, a misindented doc comment line was fixed, and the orphaned "Pre-populated mailto" doc comment now sits on `feedbackMailtoURL`. The user-facing export feedback string ("Ready to share", then "tap above") keeps its original punctuation, since it is UI text.

## What restore does to existing data

`JSONImportService.restore` REPLACES, it does not merge:

- Always deleted, then refilled from the file: UserProfile, ScheduleBlock, DailyLog, LiftSession/Exercise/Set, BasketballSession, SwimSession, LabDraw, WearableEntry, ProtocolEntry, PomodoroSession, AdminTask, LearningStreak, CharacterStateLog, ActivityArchive, DetectedPattern, PrescribedWorkout, ScheduleSuggestion, WeeklyProgram. A type with zero rows in the file ends up empty.
- Deleted and refilled only when the file carries the key: InBody scans, saved meals, workout effort records and the 2026-12-17 coverage pass types (streak counters, workout events, completion history, freezes, hydration entries, coach insights, custom activities and sessions, implementation intentions, weekly reflections, coach memories, lapse events, milestones, achievements, persona, schedule generation runs, token usage, foods, food entries, nutrition targets). Current exports carry every key, so a current file replaces all of them.
- Not touched: Keychain (API key), Apple Health, UserDefaults, HealthKitWriteFailure, BackgroundTaskLog.
- After the transaction it runs the non-destructive DailyLog dedupe.

The sheet saves `Documents/Backups/Before restore yyyy-MM-dd-HHmm.json` (a full `JSONExportService.export`) before calling restore, and does not call restore if that backup fails. This is the same folder Reset uses, visible in Files > On My iPhone > PersonalOptimization > Backups (Info.plist has UIFileSharingEnabled and LSSupportsOpeningDocumentsInPlace).

## Restore sheet flow

1. Settings > Data > "Restore from export" (`settings.restoreData`) opens `RestoreDataView` as a sheet attached to the Settings screen, outside the profile form, so it stays up while the profile is replaced.
2. "Choose export file" (`restore.chooseFile`) opens `.fileImporter` with `[.json]`, the type `ExportFile` writes. The file is read once with `startAccessingSecurityScopedResource` and `stop...` in `defer`.
3. "In this file": export date, profile included or not, count per non-empty type, file name and format version.
4. "What restoring does" (only for supported versions 1...2):
   - "Restoring replaces what is on this iPhone. Your profile, schedule, daily logs, workouts, labs and other history are erased, then the file's copy is loaded. Anything you logged after <export date> is lost. With iCloud on, the change syncs to your other devices."
   - Older file only: "This file comes from an older version of the app, so these stay as they are now: <types>."
   - When the file's profile is missing or lacks `onboardingCompleted == true`: "The file does not mark setup as done, so setup shows after the restore."
   - "A backup of your current data is saved first in Files > On My iPhone > PersonalOptimization > Backups. Your API key and your Apple Health data are not touched."
5. Destructive button "Replace my data with this file" (`restore.confirm`).
6. Result: "Restored N records from the export made <date>." (`restore.result`) and a Done button, or a red footer under the button: "Nothing was restored. A backup of your current data could not be saved first: ..." / "Restore failed: <plain message>". Unreadable files: "This file is not an export from this app, or it is damaged." Unsupported version: "This export uses format version N, which this version of the app can't restore." (no confirm button shown).

All logging goes through `Logger.persistence`.

## Verified here (no Swift compiler on this machine)

- `bash scripts/check_schema_parity.sh`, `bash scripts/check_assets.sh`, `git diff --check origin/main`: pass.
- `balance.py` on every changed or new Swift file: balanced.
- Every new file path appears in project.pbxproj (file ref, build file, group child, Sources phase); no duplicate object IDs.
- Line-multiset comparison of the old SettingsView against the split files: every old line is present except the `private` declarations listed above as widened.
- UI tests: `PersonalOptimizationSmokeTests` uses `settings.reset`, `reset.confirm`, `reset.confirmation`, `dojo.tile.settings` and the Schedule row labels; all unchanged. The reset test swipes until `settings.reset` is hittable, so the extra Data row above it does not matter.

Not verified: build, unit tests, UI tests. CI pending.

## Unverified compile points

- Internal `@State` / `@AppStorage` / `@Environment` properties add defaulted parameters to SettingsView's memberwise init; `RootView`'s `SettingsView(embedded: true)` should still resolve.
- `nonisolated static let supportedVersions` in the @MainActor `JSONImportService`, read from the nonisolated `RestoreFileSummary.isSupportedVersion` (same pattern as `NutritionService.maxHealthKitAttempts`).
- `LabeledContent(line.label, value: line.count.formatted())` uses the StringProtocol title overload.
- `RestoreFileSummary.read` decodes `ExportPayload` from a nonisolated context; no DTO is actor-isolated.

## Device checks

1. Settings > Data > Prepare export > Share export > Save to Files. Then Restore from export, pick that file from Files (On My iPhone and iCloud Drive). Summary counts should match the store.
2. Confirm, then check Today, Train and Settings show the restored data with no crash (views holding the deleted profile or logs are the risk), and that Files > On My iPhone > PersonalOptimization > Backups has the "Before restore" file.
3. Restore an export whose profile has setup done: the app should stay out of setup. Restore one without a profile: setup shows (the sheet goes away with Settings).
4. Pick a non-export JSON and a random file: plain error, nothing changed.
5. Watch and second device: data follows via iCloud after a restore.
6. Widgets, Live Activities and scheduled reminders are not refreshed by restore; check whether they show stale values until the next app refresh.

## Next steps

- Wait for CI on the draft PR; fix any compile error in the points above.
- Optional: refresh widgets and reminders after a restore (`HabitReminderInstaller.refresh`, `WidgetCenter.reloadAllTimelines`).
- Optional: confirm SwiftData's `transaction` rolls back on a throw inside restore, then say "nothing changed" in the failure message.
