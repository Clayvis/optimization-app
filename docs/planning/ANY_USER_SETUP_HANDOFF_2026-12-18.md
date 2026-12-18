# Any-user setup handoff (2026-12-18)

Branch `claude/any-user-setup`, based on `origin/main` at 6c08420.

## Scope

A fresh install by someone other than the owner must finish setup on the
first try and then tailor itself to that person. The trigger was a report that
a second person hit an error on first use. Existing installs keep their data:
only defaults for new rows, onboarding, and display conversions changed. No
@Model stored property was added or removed, and the schema is unchanged.

Likely causes of the reported error, all fixed:

1. Onboarding height required whole feet and a typed inches value; empty
   inches, decimal feet and metres failed with a generic banner.
2. Before Apple Health was connected, every Health query failed with
   "authorization not determined" and Today showed it as a sync error.
3. Workout saves to Health before authorization failed, retried, and left
   write-failure rows that Today also showed as an error.

## What changed

Onboarding and profile
- `Services/ProfileService.swift`: forgiving `QuickProfileDraft` parsing (empty
  inches = 0, decimal feet, total inches, cm or metres, either decimal mark),
  per-field `QuickProfileError` with examples, optional sex and date of birth,
  units saved to the profile, water goal follows body weight.
- `Views/OnboardingView.swift`: four steps (about you, fasting, daily plan,
  optional Apple Health). Each step checks only its own fields; body problems
  show inline (`onboarding.bodyHint`). Fasting starts off. School run is
  optional (`ScheduleAnchorDraft.hasSchoolRun`).
- `Models/UserProfile.swift`: neutral defaults for new rows (sex unspecified,
  67 in, 160 lb, device time zone, Achilles check-in off, bodyweight, 3
  sessions, no school run). `usesMetric` and `hasSchoolRun` helpers stored in
  or derived from existing fields and metadata.
- `Components/BodyInfoForm.swift`, `BodyInfoSheet.swift`,
  `Views/TodayView+Insights.swift`: metric entry, "Prefer not to say", no
  "205" placeholder, Today prompt for age and sex can be dismissed for good.

Apple Health
- `Services/HealthKitService.swift`: `healthAccessRequested()` and
  `canSaveWorkouts()` (protocol defaults true for fakes).
- `Services/HealthKitSyncService.swift`: no reads before access; access
  errors are a connection state, not a sync error.
- `Modules/Engagement/SessionLifecycleService.swift`: no Health write (and no
  failure record) when Health does not accept workouts.
- `Views/TodayView+Health.swift`: "Optional. Tap to connect." and a Connect
  Apple Health button instead of an error before authorization.

Units and water
- `Modules/Hydration/HydrationRules.swift`: `WaterUnits` conversions.
- `Modules/Hydration/HydrationTrainingAdjustment.swift`: `HydrationGoal` (35
  ml/kg clamped to 1.5 to 4 L, or a custom goal) applied in
  `followingSchedule(modelContext:)`, which every surface (phone, watch,
  complication, intents, Coach) already uses. Training still raises the day.
- `Services/HabitReminderInstaller.swift`: people with a personal water goal
  get water reminders until an hour before their bedtime.
- `Modules/Hydration/Views/HydrationView.swift`, `Views/Settings/SettingsProfileSections.swift`,
  `PersonalOptimizationWatch/Views/IdleHomeWatchView.swift`: amounts shown in
  mL for metric users; Settings has Units, a daily goal row and the time zone
  copy rewritten (the unused travel toggle is gone from the screen only).

Schedule
- `Modules/Schedule/SchedulePlanner.swift`: templates resolve without school
  run anchors (morning block at wake + 1 h, afternoon slot at bedtime - 5 h).
- `Modules/Schedule/Views/ScheduleEditorView.swift` and `ScheduleSeedGate.swift`:
  "Reset to default" keeps the bundled personal week for the owner's install
  and gives quick-setup installs the Balanced template timed to their anchors.
- `Modules/Schedule/Views/ScheduleTemplateChooserView.swift`: passes the
  profile's anchors.
- `Modules/Schedule/Views/ScheduleAnchorEditorView.swift`: School run toggle.

Generic content and optional AI
- Starter habits, Train tile subtitles, watch swim location and Basketball
  check-in fallback no longer assume the owner.
- Coach, Schedule AI and lab interpretation show a calm "Optional: add your
  Anthropic API key in Settings" note instead of an error.
- Biomarkers read the female reference set only for "female"; anything else
  keeps the male set as before.

## Tests

- Updated: `ProfileServiceTests` (device time zone, new defaults),
  `SchemaV1Tests` (time zone), `testFirstLaunchQuickProfileSetsTodaysWorkoutGoal`
  (inline hint, fasting opt-in, Apple Health step).
- Added unit tests: draft parsing and hints, sex and DOB saving, body-weight
  water goal and override, `personalized`, water cutoff, `WaterUnits`,
  planner without school run, anchor draft, reset gate, Health sync before
  access and access errors.
- Added UI test `testFirstLaunchNewUserMetricReachesTodayWithoutErrors`.

## Verified vs not verified

Verified here: `scripts/check_schema_parity.sh`, `scripts/check_assets.sh`,
`git diff --check`, brace balance on every changed Swift file.

Not verified: no Swift toolchain in this environment, so nothing was compiled
and no test was run. CI is the first build.

## Device-only checks

- Fresh install, metric, height 165, weight 60, inches untouched: setup
  finishes, Today shows Health as optional, no banner.
- Imperial: "5" feet with inches empty, and "5.5" feet, are accepted.
- Connect Apple Health from onboarding and from Today: sheet appears once,
  data syncs after allowing, no error after denying.
- Log a workout before connecting Health: no write-failure on Today.
- Water tab and watch quick log in mL for a metric profile; Settings daily
  goal accepts a typed value and "Use the suggested goal" clears it.
- Owner device after update: water targets, schedule reset and stored
  profile values unchanged.

## Next steps

- Hydration entry edit sheet and lift weights still use oz and lb.
- The watch hydration screen's training note is not metric yet.
- Learning modules keep the owner's Japanese and Pimsleur content.
- The Balanced template still names basketball and swim cardio blocks.
- `LabInterpretationService` sends the raw sex value (now possibly
  "unspecified") in the AI context.
