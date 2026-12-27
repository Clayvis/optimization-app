# Water and practice reminders, and a setup step for the day (2026-12-27)

Branch `claude/reminders-and-setup`, cut from `claude/sounds-and-haptics`
(which is cut from `claude/settings-regroup`). Merge those first.

## Why

Owner's asks on 2026-12-27: add notification reminders, and let first-time
setup ask the questions Settings asks. The app had four opt-in reminders
(start of fast, end of fast with a water check, workout of the day, workout
detection), all reachable only from Settings. Someone who does not fast had
no water reminder, and practice had none.

## What changed

### Two more reminders, both off until turned on

- **Water check** (`reminders.waterCheck.enabled`). One a day, halfway
  between the wake time and the water cutoff (07:00 and 21:00 give 14:00).
  Today's is only scheduled when water is 8 oz or more behind the day's pace,
  and it says how far. Later days give the pace, since nothing is logged yet;
  each refresh (launch, foreground, a log) rebuilds them. It carries the same
  8, 16, 24 and 32 oz buttons as the end-of-fast reminder.
- **Practice** (`reminders.practice.enabled`). One a day, at the evening
  learning time from Time anchors (`profile.learningWindowStartHHMM`).
  Today's is skipped once practice is logged. A tap opens the Dojo tab.

Both go through `HabitReminderPlan` and `HabitReminderInstaller` like the
other three, with identifiers `reminder.water.<day>` and
`reminder.practice.<day>` and their own categories (`reminder.water`,
`reminder.practice`). The cleanup of the pre-status reminders
(`cancelHabitReminders`, categories `hydration` and `learning`) does not
touch them.

**One water nudge a day.** While End of fast is on for someone who fasts,
that reminder is the day's water check and the Water check switch schedules
nothing. Settings says so under the switch. This follows the engagement rule
in `CLAUDE.md` (one nudge per behavior per day). It is a call the owner can
reverse: the rule is one line in `HabitReminderPlan.make` (`fastEndCoversWater`).

### Settings > Reminders and Lock Screen

Two new switches, Water check and Practice. Practice shows the time it will
come. The footer says when each reminder comes. Saving a new bedtime or
learning time in Time anchors reschedules at once, as the wake time did.

### First-time setup: a fifth step, "Your day"

Between "Your daily plan" and "Apple Health":

- Wake time and bedtime. They are written to the profile when setup
  finishes. Continue is off while the bedtime is not after the wake time,
  with the reason under the pickers (same rule as Time anchors).
- The reminder switches: Start of fast and End of fast for someone who turned
  fasting on two steps earlier, Water check for someone who did not, then
  Workout of the day and Practice for everyone. All off. The first one turned
  on asks iOS for notification access. Finishing setup schedules them.

These are the same stored switches as in Settings, so nothing is asked twice.

## Tests

- `HabitReminderPlanTests`: nine new tests (water check timing, silence on
  pace, already passed, yielding to the end-of-fast reminder, missing target,
  practice timing and skip, identifiers, the stored switches).
- `NotificationServiceTests`: the two new categories are registered, the
  water check carries the water buttons, and both new reminders survive the
  old-reminder cleanup.
- `NotificationActionHandlerTests`: the 16 oz button on a water check logs
  water.
- UI tests: both first-launch tests walk the new step and check which
  switches it offers (fast reminders with fasting on, water check with it off).

## Verified, and not

- `HabitReminderPlan.swift`, `HabitReminderSettings.swift` and the whole of
  `HabitReminderPlanTests` were compiled with Swift 6 and warnings as errors
  against the macOS SDK and run with a small XCTest stand-in: 23 tests, 67
  checks, no failure.
- The new setup step type-checks with stand-ins for the app's own types.
- Nothing was built or run for iOS locally. No notification was delivered on
  a device: timing, wording and the water buttons on a real reminder are the
  owner's to check.

## Not in this change

- "Run setup again" from Settings. Setup's save refuses a finished profile,
  starts from blank fields and switches the water goal to body weight, so
  re-running it safely needs its own change. Every answer is editable in
  Settings.
- A coach or AI step in setup (it needs an API key).
- The owner's own install has finished setup, so it never shows the new
  step. The same switches are in Settings > Reminders and Lock Screen.
- Reminders arriving while the app is open still show a banner without
  sound (an earlier decision noted in `NotificationActionHandler`).
