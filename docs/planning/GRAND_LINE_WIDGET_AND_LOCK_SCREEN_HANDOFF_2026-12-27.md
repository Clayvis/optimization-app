# One Piece skin on the widget and the Lock Screen handoff (2026-12-27)

Branch `claude/grand-line-widget-skin`, cut from `main` plus the one test-only
commit on `claude/grand-line-skin` (the Water tap retry).

## Why

Owner's report on 2026-12-27: with the One Piece skin on, the Home Screen
widget still showed the standard mascot, and he asked for a sprite on the Lock
Screen status too.

Cause: the widget and the Lock Screen status are drawn by the widget
extension. The skin switch lives in the app's own defaults and the imported
sprites in the app's own Application Support folder. The extension can read
neither, and nothing told it the skin exists.

## What changed

- **`GrandLineWidgetBridge`** (new, app only,
  `PersonalOptimization/Modules/GrandLine/GrandLineWidgetBridge.swift`).
  With the skin on, it copies the first frame of the captain's current pose
  into the App Group (`GrandLineWidget/<slot>.png`) and writes three keys to
  the App Group defaults: `mascotWidget.skinSprite` (the file name),
  `mascotWidget.skinTitle` and `mascotWidget.skinStateName`. With the skin
  off, or no frame for the pose, it removes the keys and the folder.
- **Home Screen widget** (`MascotHomeWidget.swift`): draws the published
  frame in place of the mascot, with nearest-neighbour scaling. The medium
  size shows the skin's heading and the pose's name. `WidgetSkinSprite` in
  that file is the extension's reader; it repeats the bridge's keys and
  folder name because the extension cannot import the app's file.
- **Lock Screen status** (`DailyGoalLiveActivity.swift`): the content state
  has a new optional `spriteFile`. When it is set, the captain is drawn at
  the trailing edge, 56 points square. The ring, the text and the countdown
  are unchanged. The Dynamic Island is unchanged.
- **When it updates**: Today publishes with the rest of the widget values;
  the status refresh (`ActiveStatusService.refresh`) publishes before it
  updates the Lock Screen; the skin switch, an import, "Remove imported
  files" and "Hide this switch" publish at once and refresh both.
- The widget is reloaded from the status refresh only when the pose changed,
  so background refreshes do not spend the widget's reload budget.

The copied frame is a derived file. The imported sprites are not touched, and
nothing is sent off the iPhone. No sprite is in git.

`GrandLineWidgetBridge.swift` is new: it is inside the app's `sources` path in
`project.yml`, and it was added by hand to the checked-in project (file
reference, group, build file, Sources phase). The local XcodeGen (2.46.0)
does not reproduce the checked-in project byte for byte (it renames the
`Shared` group to `SharedGrandLine` and rewrites the `GrandLineAssets`
reference), so the project was not regenerated.

## Tests

- `DailyGoalLiveActivityControllerTests`: an older content state decodes with
  no frame; the frame name round-trips, changes the state's equality and
  reaches the activity through `refreshInstance`.
- `GrandLineSkinTests`: with the skin off the bridge clears a published name.

## Not verified

Nothing was built or run locally (no Xcode on this Mac). The bridge
type-checks against stand-in types with Swift 6 and warnings as errors; the
extension files only parse. CI builds them. No test draws the widget or the
Lock Screen status, and `ActiveStatusService.refresh` does nothing under the
test arguments, so the result has to be checked on the phone:

1. Turn the skin on. The Home Screen widget shows the captain within a few
   seconds; the medium size shows the skin's heading.
2. With the Lock Screen status running, lock the phone: the captain is at the
   right of the status.
3. Turn the skin off: both return to the standard mascot and ring.
4. A TestFlight build has no bundled sprites, so the captain appears only
   after an import.

## Next steps

1. If the owner wants it, the Dynamic Island and the Watch's mascot
   complication can take the captain the same way.
2. The fasting and workout Lock Screen activities are not skinned.

## Follow-up from the first CI run (2026-12-27, run 52082627792)

Two defects, both fixed on `claude/settings-sounds-reminders-widget`:

1. `GrandLineSettingsSection.swift` declared the environment model context
   without importing SwiftData. The Release build compiled and the
   zero-warning check failed on it. The import was added.
2. `test_widgetBridge_clearsThePublishedFrameWhileTheSkinIsOff` failed on the
   iPhone 18 Pro: the published names were still set. The CI test host is
   unsigned, so the App Group has no folder there, and
   `GrandLineWidgetBridge.sync(state:)` returned before clearing anything.
   The names are now cleared whether or not the folder exists; only the file
   copy needs the folder. The test also checks the third name and removes
   what it wrote.

## Follow-up from the next two CI runs (2026-12-27, commit 8716a65)

Both runs tested the same commit. Neither was green on all three jobs, so
nothing was merged from them.

1. Run 52089209363: Release build and iPhone Duo passed. iPhone 18 Pro failed
   on `testInBodyPhotoPrefillsValuesForReview` with "Failed to terminate", a
   known infrastructure failure. The unit tests passed, the widget bridge test
   included.
2. Run 52097770794 (the same commit pushed to
   `claude/settings-sounds-reminders-widget-rerun`, since the job could not
   be re-run from this session): Release build and iPhone 18 Pro passed.
   iPhone Duo failed on `testNutritionFirstFoodLogsFromTodayWithoutSetup`:
   after the tap on the Today nutrition card, the day view's Add to breakfast
   button did not appear. The same test passed on the Duo in the run before
   and on the Pro in this one, and the branch does not change that path
   (Today gains one call that publishes the widget's skin names).

The test tapped the card once. It now waits for the day view and taps again,
up to twice, while the card can still take a tap, the same step
`openScheduleRow` takes for a Settings row. No assertion is removed. A tap
that opens something else leaves the card covered, so it is not retried and
the test still fails.
