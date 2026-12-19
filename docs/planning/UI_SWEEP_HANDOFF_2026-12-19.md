# UI sweep handoff (2026-12-19)

The owner asked for a UI sweep to make sure nothing is broken. Five read-only reviews (Watch and widgets, training and schedule, logging modules, setup and Settings, Today and coaching cards) found about 70 issues. Each was confirmed on the code, then fixed in one PR per area. A new UI test walks every screen.

## Merged
- PR 47 Watch, complications, Live Activities, sync appliers. Highlights: unfinished Watch sessions are never deleted by sync; phone snapshots and history wait while a Watch workout is open; no countdown or time for suggested workouts on the Watch; the phone ends the fasting Live Activity when the Watch ends a fast; a new Watch asks to finish setup on the iPhone.
- PR 48 Training and schedule. End guarded against double saves; sessions from an earlier day save at most 240 minutes; typed numbers read on tap (TypedNumber); Time anchors re-applies the last chosen template (profile metadata `schedule.lastAppliedTemplate`).
- PR 49 Logging. One fast per day is kept and never overwritten; open fasts found up to 7 days back; Water and Nutrition follow the current day; locale-aware decimals (LocaleDecimal, DecimalField); one file importer for labs.
- PR 50 Setup and Settings. One weekly goal helper (WeeklyWorkoutGoal); reminders follow the Time anchors wake time; birth date can be added or cleared; restore clears old reminders and Live Activities. See also the logging and Today handoffs in this folder.
- PR 51 Today and coaching cards. Regenerate keeps the reflection note; weekly question decided once per day; workout blocks shown as Suggested with no time; achievements de-duplicated.
- PR 52 `ScreenWalkTests`: two UI tests open every tab, Train screen, Dojo tile and Settings screen on both CI phones and fail on any alert or error text. Nothing destructive, outgoing or paid is tapped.
- `scripts/check_warnings.sh`: XCTest's "Invalid frame dimension" notice, which the iOS 27.2 simulator logs when a keyboard with a Done toolbar opens, is skipped for any UI test. Compiler warnings still fail the gate.

## Follow-ups (this PR)
- RootView's Dojo "earned" chip counts distinct known achievements.
- Time anchors shows why Save is off (`ScheduleAnchorDraft.validationMessage`).
- CLAUDE.md sync exception notes that sync leaves workouts in progress alone.

## Owner decisions still open
- The privacy policy still has a `[support email]` placeholder.
- 240-minute cap for sessions from an earlier day; one fast per day (two would need a schema change).
- Whether to show the AI consent sheet again now that daylight minutes are listed.
- A bedtime after midnight is refused with a clear message; supporting it needs planner and validator work.
