# Settings regroup handoff (2026-12-27)

Branch `claude/settings-regroup`, cut from `main` plus the one test-only commit
on `claude/grand-line-skin` (the Water tap retry).

## Why

Owner's report: the Settings screen is busy, and some rows are outdated.
Settings was one flat form of 17 sections. This change is part 1 of 3; parts 2
and 3 are listed under Next steps.

## What changed

Settings now opens on six rows. Each row opens a screen of its own.

| Group (row identifier) | Sections, in order |
|---|---|
| You (`settings.group.you`) | Profile, Body, Goals and equipment |
| Daily plan (`settings.group.plan`) | Fasting, Hydration, Training, Schedule, Streak grace |
| Reminders and Lock Screen (`settings.group.reminders`) | Lock Screen status, Reminders |
| Coach and AI (`settings.group.coach`) | Coaching, AI |
| Look (`settings.group.look`) | Mascot, One Piece skin (owner's install only) |
| Data and about (`settings.group.data`) | Data, the Achievements / About / Send feedback rows, Reset |

Rows removed:

- **Bottle size.** It was saved to `UserProfile.bottleSizeOz` and read nowhere
  (the Watch has its own fixed sizes). The stored field, the export and the
  restore are untouched; only the row is gone.
- **Time zone.** It showed the iPhone's time zone with no control.

Rows moved or added:

- **Weekly goal** moved from Goals and equipment to Training.
- **Time for a session** is new in Training. It was asked in setup and could
  only be changed on Today's workout card. It writes the same profile metadata
  key (`WorkoutPlanningContext.timeBudgetKey`) and the same local default.
- **Reset** is the last row of Data and about, in a section of its own.
- **Equipment** uses the names setup uses (Bodyweight, Full gym, Home
  equipment, A few basics, Outdoors). The stored values are the same.

Text that names a Settings path was updated to the new paths, including the
bundled privacy policy (`docs/PRIVACY_POLICY.md`). If a hosted copy of the
policy exists, it still shows the old paths.

## How it is built

- `SettingsView.swift` holds the state, the `SettingsGroup` enum and which
  sections each group shows. The section code stays in the extensions under
  `Views/Settings/`.
- The group rows do not depend on the profile, and each group screen is built
  whether or not a profile is loaded. A restore that replaces the profile
  therefore keeps the group screen and its Restore sheet up.
- Each sheet is attached to the group screen its button is on (API key on
  Coach and AI; Reset and Restore on Data and about), outside the profile form.
- The keyboard's Done button is attached to every group screen.
- No source file was added or removed, so `project.yml` and the checked-in
  project needed no change (one comment in `project.yml` names the new path).

## Tests

- `ScreenWalkTests.test_settingsScreensOpenWithoutErrors` walks every group
  and every row in it that opens a screen or a sheet.
- `PersonalOptimizationSmokeTests`: `openSettingsGroup` is new; the Time
  anchors and Reset tests go through Daily plan and Data and about.
- `GrandLineSkinUITests` opens Look before it uses the skin switch.

## Not verified locally

Xcode does not run on the Mac this was written on, so nothing was built or run
there. The changed files parse, and the new screen structure type-checks
against stand-in types with Swift 6 and warnings as errors. CI is the first
real build and the first run of the tests.

Worth checking by hand on a phone, because no test covers them:

1. In You, type a weight, then press Done on the number pad: the keyboard
   closes and the value stays.
2. In Daily plan, change the water goal and leave the field: the new goal
   is saved.
3. In Data and about, run a restore from an export: the sheet stays up until
   it reports the result.
4. In Daily plan, change Time for a session, then open Today: the workout
   card shows the same minutes.

## Next steps

1. Part 2: first-time setup asks for wake time, reminders and coach style, and
   Settings gets "Run setup again", which reopens the same steps with the
   current values and erases nothing.
2. Part 3: the AI model list (Sonnet 4.6, Opus 4.7, Haiku 4.5 are still
   served, but newer models exist) and the raw token budget stepper.
3. Owner's calls left alone here: the Achilles check-in row, "Sync API key
   across my Apple devices", Send feedback, and the comma-separated text
   fields for secondary goals, restrictions and quick-pick presets.
4. Asked for on 2026-12-27 and not started in this branch: the One Piece skin
   on the Home Screen widget and the Lock Screen status, sounds, a haptics
   switch, and more reminders.
