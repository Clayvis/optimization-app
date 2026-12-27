# One Piece skin: import and sprite lookup fixes, handoff 2026-12-27

## Scope

Bug round on the Grand Line skin (PR 55) asked for by the owner while he filled
the sprite slots from his Mac. Six defects in the sprite lookup, the importer
and the voyage map. No model, schema, sync or wording change. No new source
file, so `project.yml` and the checked-in project are untouched.

- Base commit: `659869e` (`claude/grand-line-skin`, PR 55 head).
- State: committed as `107372c` and pushed on 2026-12-27 with the owner's
  go-ahead. A second agent added `b22914c` (UI test only, see CI results).
  PR 55 was merged into `main` on 2026-12-27 as `f41a933` on the owner's word,
  with git from the Mac. The merged tree is the tree CI tested at `b22914c`.

## Defects and fixes

1. **A slot played imported frames followed by placeholders (Debug builds).**
   `GrandLineAssets.frameFileNames` looked each frame number up across both
   places, so 4 imported frames of a 6-frame slot played as 4 real frames plus
   placeholders 05 and 06. An imported still lost to numbered placeholders.
   Fix: `frameURLs(for:)` takes a slot whole from the first place that has any
   frame of it.
2. **A second import with fewer frames kept the old tail.** Importing 6 frames
   and later 4 played 6 (4 new, 2 old). Fix: the importer replaces every slot
   the folder holds as a whole.
3. **Upper-case file names were never found on the iPhone.** The importer kept
   the picked name (`Captain_Idle_01.PNG`); the iPhone's disk is case-sensitive
   and the app looks up `captain_idle_01.png`. Fix: names are stored in lower
   case.
4. **A new picture in another format never showed.** `banner.jpg` imported
   after `banner.png` left both; PNG is tried first. Fix: a known media slot is
   replaced across formats.
5. **Any PNG was copied in and counted as a sprite frame.** Previews, icons and
   misnamed frames inflated "Imported N sprite frames" and hid naming mistakes.
   Fix: only PNGs named for a slot are copied; the rest are listed under the
   Import button. A folder that cannot be opened now reports an error instead
   of "Imported 0".
6. **The voyage map opened on Dawn Island however far the ship was.** The map
   scrolled to the ship in `onAppear`, before `GrandLineView` had loaded
   history. Fix: it also scrolls when the island index changes.

Also changed:

- `GrandLineAssets` is `@Observable` with a `generation` counter that `reload()`
  raises, so sprites and pictures already on screen (the companion on Today,
  the hub card) redraw after an import or a clear. Before, they kept the old
  frames until their view was rebuilt.
- The import runs off the main thread (`Task.detached`), copies into a staging
  folder (`.incoming-<uuid>` inside the import root, removed afterwards) and
  reads under `NSFileCoordinator`, which waits for a file still in iCloud. A
  slot with a frame that cannot be copied keeps its earlier import and the file
  is named in the message. Settings shows "Importing" and disables the two
  buttons meanwhile.

Retention: the importer removes only earlier imported sprite and media files
of the slots the owner is importing again, on his explicit Import from Files.
No SwiftData row is touched.

## Files changed

- `PersonalOptimization/Modules/GrandLine/GrandLineImporter.swift`
- `PersonalOptimization/Modules/GrandLine/Shared/GrandLineAssets.swift`
- `PersonalOptimization/Modules/GrandLine/Shared/SpriteSlot.swift`
  (`stillFileName`, `maxFrames`, `slotBaseName(forFileName:)`)
- `PersonalOptimization/Modules/GrandLine/Views/GrandLineSettingsSection.swift`
- `PersonalOptimization/Modules/GrandLine/Views/VoyageMapView.swift`
- `PersonalOptimization/GrandLineAssets/README.md` (what an import does)
- `PersonalOptimizationTests/Modules/GrandLineSkinTests.swift` (8 new tests)

## Verified

No Xcode build was possible on the machine this was written on. Before the
push it was checked with the Command Line Tools compiler (Swift 6.3.3) on
macOS:

- The changed app files plus `GrandLineSkin.swift`, `GrandLineProgress.swift`,
  `SpriteAnimationView.swift` and `Logger+Categories.swift` typecheck with
  `-swift-version 6 -strict-concurrency=complete -warnings-as-errors`, with a
  small stand-in module named UIKit so the `#if canImport(UIKit)` branches are
  compiled, and stubs for `Theme`, `BuildConfig` and `PhoneSyncCoordinator`.
- A command-line harness built from the same real source files ran 59 checks,
  the same scenarios as the new XCTest cases: all pass, on the Mac's disk and
  on a case-sensitive APFS volume (like the iPhone's).
- The same scenarios against the files at `659869e` reproduce defects 1 to 5.
- The owner's real import folder (112 frames, 2 pictures) imports whole and
  fills all 26 slots with the expected frame counts.
- The asset and importer tests in `GrandLineSkinTests.swift` (4 earlier ones
  and the 8 new ones) were compiled unchanged against a small stand-in for
  XCTest and run on macOS, with the PR's placeholder folder beside the binary:
  12 pass, 73 assertions, no warning in the test file.

## Not verified

- Defect 6 (map scroll) and the live redraw after an import were checked by
  reading and typechecking only, not on a device or simulator.
- Reading a folder that is still in iCloud (stand-in files, or files without
  their data) follows Apple's file coordination rules but was only exercised
  with a stand-in whose file is missing.

## CI results

- `107372c`, run 52021239247: Release build and iPhone 18 Pro (unit and UI
  tests, zero-warning gate) passed on the first attempt. The iPhone Duo job
  was cancelled without a runner, then on its re-run failed
  `GrandLineSkinUITests.test_skinShowsThroughoutAndTurnsOff`: a swipe carried
  the One Piece skin section past the top of the Settings screen and the test
  only swiped up.
- `b22914c` (the other agent's fix: the test swipes up, then back down), run
  52033115509: Release build and iPhone 18 Pro passed. The iPhone Duo passed
  the skin test and failed
  `PersonalOptimizationSmokeTests.testPrimaryNavigationAndScheduleSettings`
  (the tap on the Time anchors row landed, the screen did not open), then
  passed everything on its one re-run. All three jobs ended green.
- That Duo failure is the Settings list jump named in `AGENTS.md` section 7.
  `ScreenWalkTests` retried the tap; this smoke test did not. See the UI test
  changes below.

## CI change made after the merge (2026-12-27)

A push to a branch with an open pull request started two full runs for one
commit, a push run and a pull_request run, and the macOS runner pool cannot
serve six jobs at once: jobs were cancelled after about 20 minutes without a
runner on 2026-12-26 and 2026-12-27. The owner asked to stop the duplicates
and keep both phone jobs.

- `.github/workflows/ios-ci.yml`: the concurrency group is now the branch name
  for push runs and for pull requests from this repository, so the later of
  the two runs cancels the other. A pull request from a fork keeps a group
  keyed by its number.
- `AGENTS.md`: the note on concurrency in section 5, and the runner shortage
  message added to the known infrastructure failures in section 6.
- Checked: the YAML parses and the expression is balanced. Not yet exercised
  on GitHub. The first push to a branch with an open pull request to `main`
  should show one run cancelled and one run through.

## Changes that ride on PR 57 (2026-12-27)

The owner asked for PR 57 (`claude/grand-line-daily-feedback`) to be checked,
updated and run through CI. `main` was merged into its branch, which brings in
`b22914c`. The CI change above went in with the same push, so one run covers
both. Two UI test steps were made sturdier, with no assertion removed:

- `PersonalOptimizationSmokeTests.openScheduleRow`: after the tap it waits
  for the screen the row opens and taps again, up to twice, while the row can
  still take a tap. This is the lost tap that failed
  `testPrimaryNavigationAndScheduleSettings` on the Duo.
- `GrandLineSkinUITests`: the new step that opens Water from the Grand Line
  screen scrolls with `reveal` (up, then back down) instead of up only, the
  same weakness `b22914c` fixed for the Settings switch.

Neither edit could be compiled or run on the Mac they were written on (no
Xcode build there). CI on the push is the first build and run.

## After PR 57 was merged (2026-12-27)

- PR 57's branch at `85051c4` (run 52058096854) passed all three jobs on the
  first attempt and was merged into `main` as `0f46a69` on the owner's word.
- The run on `main` for the same tree (52064244044) passed Release and
  iPhone 18 Pro and failed the iPhone Duo at
  `GrandLineSkinUITests.swift:56`: after the tap on Water in the Grand Line
  screen's Today section, the Water screen did not show within 15 seconds.
  The step is new in PR 57. It passed on the Duo an hour earlier and on the
  Pro in both runs.
- Cause not confirmed. The CI log and the screenshots need a GitHub sign-in
  that this session did not have. The working guess is a lost tap, the same
  kind `PersonalOptimizationSmokeTests` describes for a list that is still
  gliding after a swipe.
- Change: the step now waits for the Water screen and, while the Water row
  can still take a tap, saves a screenshot (`05a-water-tap-N-did-not-open`)
  and taps again, up to twice. The final check is unchanged and now prints
  the screen when it fails. If a run needed the second tap, the screenshot is
  in the grand-line-screenshots artifact. A product fault that keeps the
  first tap from opening Water would also show up there, so look at it once.
- Pushed to `claude/grand-line-skin` on top of `main`, which also lets GitHub
  mark PR 57 as merged (its base was that branch). It needs the owner's yes
  before it goes to `main`.

## Next steps

1. Device checks: import the folder from Files (once from On My iPhone, once
   from iCloud Drive), see the companion on Today change without a relaunch,
   and open the Grand Line screen with more than 14 days logged to see the map
   centered on the ship.
2. Watch the first run after the CI change for the single-run behavior.
3. On the phone, tap an open goal in the Grand Line screen's Today section a
   few times and confirm it opens every time.
