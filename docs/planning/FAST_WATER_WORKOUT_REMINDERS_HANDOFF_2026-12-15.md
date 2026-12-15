# Fast, water and workout-of-the-day reminders

Branch `claude/fast-water-workout-reminders`, from `claude/duo-watch-effort-wod-r4` (PR 14). Cloud session, 2026-12-15.

## Ask
User: "have a notification that reminds the user to start the fast, and when it ends, reminder to drink water if you are behind / to log the water. And notifications to review the workout of the day". Picked "Build it": three alerts, each with its own switch in Settings, on a new branch with its own draft PR.

## What was there
- `NotificationService` already had fast start, fast end, hydration and learning reminders, but since d90e45a (Sep 26) the Lock Screen live status replaced them: `NotificationService.shared` is built with `usesLiveStatus: true`, so it never adds those requests, and `RootView` calls `cancelHabitReminders()` on every launch. No code scheduled fast reminders. No workout-of-the-day reminder existed.

## What changed
- `Services/HabitReminderPlan.swift` (pure): plans the next 7 days.
  - Fast start at each scheduled window start (from `FastingService`, the same windows the Fast tab and live status use). The next start is skipped while a fast started by hand is running.
  - Fast end at each window end, with the water buttons (8/16/24/32 oz, Skip). Body for an end later today: "about N oz behind on water" when the log trails pace by 8 oz or more, else "Log the water you've had so far". Ends on later days say the pace at that time. Pace is the day's target floor spread evenly from wake (sleep end) to the water cutoff in the schedule config. Today's end is skipped when the current fast was ended early.
  - Workout of the day: wake time plus N minutes (default 30, 0 to 240 in steps of 15). Today's is skipped once a workout is logged (CompletionHistory `.workout`).
  - Stable ids `reminder.<kind>.<yyyy-MM-dd>`.
- `Services/HabitReminderSettings.swift`: switches in UserDefaults (per device, no schema change). All off by default.
- `Services/HabitReminderInstaller.swift`: gathers inputs and replaces the pending `reminder.` requests. Runs on launch, foreground, `userStateChanged` (water log, fast change, workout) and `dailyLogsRecomputed`, and when a switch changes. Serialized. Does nothing in UI or unit test runs, or without notification permission. All switches off clears them.
- `NotificationService`: three new categories (`reminder.fast.start`, `reminder.fast.end` with the water buttons, `reminder.workout`), `replaceHabitReminders(_:timezone:)` (not gated by the live status), route in `userInfo`. `cancelHabitReminders()` is unchanged and leaves these alone.
- `NotificationActionHandler`: water buttons on the fast-end reminder log water like the hydration reminder; a tap posts `.openAppRoute` (fast, water, today) and keeps it for a cold launch.
- `RootView`: deep-link switch moved into `open(route:)`, used by URLs and reminder taps; refresh hooks above.
- `SettingsView`: "Reminders" section after Quiet hours. Turning a switch on asks for notification permission the first time.

## Tests
- `HabitReminderPlanTests` (new, 11 tests) and 4 new tests plus one renamed in `NotificationServiceTests`.
- Not compiled here (Linux, no Swift toolchain). CI on the draft PR is the first build.

## Open
- The Settings "Fasting window" hours (`fastWindowStartHour`/`EndHour`) are not what `FastingService` uses; it reads the bundled schedule config by rollout phase. The reminders follow `FastingService`, so they match the Fast tab, not those Settings hours. Pre-existing mismatch, not changed here.
- Device check: turn the switches on, confirm the permission prompt, a fast-end alert's water buttons, and that a tap opens the right tab.

## Workout detection (added Dec 15, branch claude/workout-nudge)

Clay asked for the app to prompt like Apple Watch does when he starts working out. Apps can't use Apple's own "It looks like you're working out" prompt, so this reads Health instead.

- Switch: Settings > Reminders > Workout detection (`reminders.workoutDetection.enabled`), off by default like the other reminders.
- "Working out?": `HealthKitObserverService.handleFastUpdate` calls `WorkoutNudgeService.checkInProgress()` on each exercise-minutes delivery. It alerts when Health shows at least 10 exercise minutes in the last 20 and at least 3 in the last 8, no workout is open in the app (`WorkoutPresenceService`), no Health workout ended in that window, and no alert went out in the last 3 hours. Tap opens Train.
- "Workout saved": after `importRecentWorkouts`, `WorkoutNudgeService.checkLanded` alerts once per Health workout that ended in the last 2 hours and wasn't recorded by this app (phone or its watch app), newest first, at most 3. Announced ids live in `nudges.workout.announcedWorkoutIDs`.
- Decisions are in the pure `WorkoutNudgePlan` (tests in `WorkoutNudgePlanTests`). Alerts post through `NotificationService.postNow`, with no trigger, not gated by the live status.
- Limits: depends on when the Watch syncs to the phone and when iOS lets Health wake the app, so it can be several minutes late. A workout in Apple's Workout app also counts as "under way" until it ends; the finished workout still imports on its own.
- To check on a device: turn the switch on, walk or train briskly for 15 minutes with the app closed, then finish an Apple Workout and wait for "Workout saved".
