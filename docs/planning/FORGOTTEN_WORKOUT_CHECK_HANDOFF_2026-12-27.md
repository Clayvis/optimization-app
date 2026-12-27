# Forgotten workout check handoff (2026-12-27)

Branch `claude/forgotten-workout-check`, cut from `main` at `96cd146`.

## Why

Owner's report on 2026-12-27: a HIIT workout ran for days. He never knew he
had started it and never ended it. Ask: find how a workout can start without
him noticing, then notify him and ask if he's done when something suggests
the workout is over (Watch data shows he stopped, two hours have passed).

## How a workout could start or run unseen (code reading, no device logs)

1. **Watch, one tap starts recording.** Every row on the Watch's Train page
   (Today's plan, New workout, Repeat, Basketball, Swim, each activity such as
   HIIT) opens the workout and starts the Health workout session at once. A
   tap while scrolling the list is enough. watchOS then keeps that session
   running until End, across relaunches (`recoverActiveWorkout`).
2. **iPhone, activities ran invisibly.** A custom activity (HIIT, Running,
   Yoga...) started on the iPhone never started a Live Activity, unlike Lift,
   Swim and Basketball. Once the screen was left, nothing outside the app
   showed it was running: only the Train tab's In progress banner. Today's
   "Start N-min hiit" button starts it in one tap (`startsImmediately`).
3. Nothing ever asked whether a running workout was over, on either device.

Which of these he hit isn't known: no Health or device data was read. The
fix covers all three.

## What changed

- **`PersonalOptimization/Modules/Training/ForgottenWorkoutCheck.swift`**
  (new, iOS and Watch): the pure rules.
  - Signals: no heart rate for 15 min after readings had come in (Watch off
    the wrist), paused 20 min, settled (every reading in the last 15 min at or
    under resting + 20% of heart-rate reserve, at least 12 min of readings,
    under 15 kcal in that window; skipped for calm activities such as yoga),
    and running long (120 min, or 1.5 times a planned length when longer).
  - Nothing before 20 min. Backoff after each prompt: 30, 60, 120, then 240
    minutes.
  - `Signals`: rolling heart-rate and energy buffer the Watch feeds.
  - Wording, plain and One Piece skin ("Still on deck?", "Drop anchor").
- **`PersonalOptimizationWatch/Services/ForgottenWorkoutMonitor.swift`**
  (new): fed by `LiveWorkoutSessionService` (start, recovery, heart rate,
  energy, pause, resume, teardown). Checks once a minute while a workout
  runs (an off-wrist Watch sends no readings that could trigger a check).
  On a signal: notification haptic, an alert on the workout screen, and a
  local notification with End workout (opens the app) and Keep going.
- **`WatchAppDelegate`**: notification delegate and category. End workout
  sets `endRequested`; `WorkoutControls` ends the workout through its normal
  End (saves the session, then the effort screen).
- **`WorkoutControls`**: the "Still working out?" alert and the end request.
- **Watch countdown**: `WatchWorkoutFlow.Stage.countdown`, 3, 2, 1 with a
  tap haptic each second, a start haptic and Cancel, before any fresh start
  (Lift, Basketball, Swim, activities). Reopened workouts attach without it.
- **`PersonalOptimization/Services/ForgottenWorkoutReminder.swift`** (new):
  for workouts started on the iPhone, schedules a chain of questions at
  start + 2 h, then +30, +60, +120 min (the app may be closed). Keep going
  moves the chain later; ending the workout cancels it; Finish it opens
  Train. Driven by `WorkoutPresenceService.start/end` (iPhone sessions only:
  a Watch workout carries a session id and is asked about on the Watch).
- **`NotificationService`**: `workout.forgotten` category (Finish it, Keep
  going), `replaceForgottenWorkoutQuestions`, `cancelForgottenWorkoutQuestions`.
  **`NotificationActionHandler`** routes the two actions.
- **iPhone custom activities now start the workout Live Activity** (and end
  it on save or discard), like the other session types.

## Tests

- `PersonalOptimizationTests/Modules/ForgottenWorkoutCheckTests.swift`:
  each signal, HIIT intervals not counted as settled, calm activities,
  backoff, the signal buffer, wording.
- `PersonalOptimizationTests/Services/ForgottenWorkoutReminderTests.swift`:
  question times, reopen does not stack, Keep going, end clears, service
  replace and cancel, category actions.
- `NotificationServiceTests.test_register_setsAllCategories` includes the new
  category.
- Watch code has no test target; it compiles in CI's Watch build.

## Known limits and next steps

- A Watch workout started without Health has no heart rate and no live
  session, so the Watch monitor does not run for it. The iPhone presence
  event for it carries a session id, so the iPhone chain doesn't either.
- Ending a forgotten Watch workout saves up to the moment of End (the Health
  workout includes the idle time since the signal). Trimming the end to the
  last active moment would need `endCollection(at:)` with an earlier date,
  which wants a device check first.
- The Watch asks for notification permission at the first workout start
  (watchOS may already mirror the iPhone's setting and show nothing).

## Device-only checks

1. Watch: tap HIIT on Train, see 3, 2, 1, tap Cancel: nothing records.
2. Watch: start HIIT, take the Watch off for 15 min: haptic and notification;
   End workout opens the app and saves the workout, then asks effort.
3. Watch: start, sit still 15 min with the Watch on: "back near resting".
4. Watch: Keep going: next question no sooner than 30 min later.
5. iPhone: start an activity, lock the phone: Live Activity shows. At 2 h:
   notification; Keep going reschedules; Finish it opens Train.

## Commands

```sh
bash scripts/check_schema_parity.sh
bash scripts/check_assets.sh
git diff --cached --check
```
