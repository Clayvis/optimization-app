# One Piece skin: import and sprite lookup fixes, handoff 2026-12-27

## Scope

Bug round on the Grand Line skin (PR 55) asked for by the owner while he filled
the sprite slots from his Mac. Six defects in the sprite lookup, the importer
and the voyage map. No model, schema, sync or wording change. No new source
file, so `project.yml` and the checked-in project are untouched.

- Base commit: `659869e` (`claude/grand-line-skin`, PR 55 head).
- State: committed on `claude/grand-line-skin` on top of `659869e` and pushed
  on 2026-12-27 with the owner's go-ahead, so CI can run the tests. The PR
  stays a draft. Merging is the owner's call.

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

- Nothing was compiled against the iOS SDK before the push, and the real
  XCTest run had not happened. CI on this commit is the first real build and
  test run.
- Defect 6 (map scroll) and the live redraw after an import were checked by
  reading and typechecking only, not on a device or simulator.
- Reading a folder that is still in iCloud (stand-in files, or files without
  their data) follows Apple's file coordination rules but was only exercised
  with a stand-in whose file is missing.

## Next steps

1. Read CI for this commit: the Release build, unit and UI tests on
   iPhone 18 Pro, and UI tests on iPhone Duo. A job that is cancelled before a
   runner picks it up is the known runner shortage, not a test failure.
2. Device checks: import the folder from Files (once from On My iPhone, once
   from iCloud Drive), see the companion on Today change without a relaunch,
   and open the Grand Line screen with more than 14 days logged to see the map
   centered on the ship.
