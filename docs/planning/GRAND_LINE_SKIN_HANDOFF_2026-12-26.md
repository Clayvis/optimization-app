# One Piece skin ("Grand Line") handoff, 2026-12-26

## Scope

Owner-only One Piece skin, switched on and off in Settings. The owner asked for
One Piece wording (haki, bounties, crew, Devil Fruit, Grand Line voyage), for
his own use only, with his own sprites added later from his Mac. No One Piece
art or ripped sprites are in the repo: the sprite slots ship plain placeholders
that the owner replaces.

- Base commit: `8eba1c0` (main, PR 53 merge).
- Branch: `claude/grand-line-skin`.

## How it is gated

- `GrandLineSkin` (`Modules/GrandLine/Shared/GrandLineSkin.swift`) holds two flags
  in `UserDefaults.standard`: `grandLine.unlocked` and `grandLine.enabled`.
- The Settings switch (`GrandLineSettingsSection`) shows only when unlocked.
- Unlock: Settings > About, hold the Version row for 2 seconds (toggles; an alert says
  which). Locking also turns the skin off.
- Unit tests: memory only, always off. UI tests: memory only, on only with
  `--ui-testing-grand-line`, so no test leaves the skin on for the next launch.
- The Watch follows the iPhone through `PhoneSnapshot.grandLineSkin` (optional,
  older snapshots decode as nil and change nothing).

## What the skin changes

- Colors: every `Theme` token is computed and returns `SeaPalette` colors while the
  skin is on. `RootView` puts `.id(skin.isActive)` on the TabView, so the whole app
  rebuilds when the switch flips.
- Background: `DojoBackground` draws `SeaBackground` (sky and pixel-stepped waves).
- Wording: `SkinWord` (standard and One Piece columns). Standard column pinned by
  `GrandLineSkinTests.test_wording_standardMatchesTheOriginalApp`.
- Companion: `MascotView` / `AnimatedMascotView` play the captain sprite slot for the
  state (`GrandLineCaptain`); names from `GrandLineCaptain.name`.
- New: `GrandLineView` (wanted poster, Haki, Devil Fruit, voyage map, crew, clips),
  `GrandLineHubCard` on Today and the Ship tab.
- Progress math: `GrandLineProgress` (pure) from `GrandLineSnapshot.inputs` (read only).
- Accessibility identifiers of Dojo tiles stay on the standard names.

## Sprite and media folder

- `PersonalOptimization/GrandLineAssets/` with `Sprites/` (112 placeholder PNGs from
  `scripts/make_grand_line_placeholders.py`) and `Media/`. README lists every file.
- Folder reference in both project.yml (`type: folder`) and the checked-in project,
  Debug only: Release `EXCLUDED_SOURCE_FILE_NAMES = "anthropic_key.txt GrandLineAssets"`.
  CI's Release job fails if a `GrandLineAssets` folder ends up in the Release products.
- TestFlight path: Settings > One Piece skin > Import from Files copies a folder into
  `Application Support/GrandLineAssets/` (wins over the bundle).

## Files

New: `Modules/GrandLine/**` (19 Swift files), `GrandLineAssets/**`,
`PersonalOptimizationTests/Modules/GrandLineSkinTests.swift`,
`PersonalOptimizationUITests/GrandLineSkinUITests.swift`,
`scripts/make_grand_line_placeholders.py`.
Changed: `Theme.swift`, `DojoComponents.swift`, `MascotView.swift`, `CharacterView.swift`,
`RootView.swift`, `TodayView.swift`, `TodayView+Streaks.swift`, `TodayView+Insights.swift`,
`DailyProgressBars.swift`, screen titles (Fasting, Hydration, Training, Learning, Journey,
Achievements, Labs, InBody), `SettingsView.swift`, `AboutView.swift`, `ProtocolGoalSnapshot.swift`
(`scheduledTracks`), `SyncPayloads.swift`, `SnapshotBuilder.swift`, `WatchSyncCoordinator.swift`,
`IdleHomeWatchView.swift`, `PersonalOptimizationApp.swift`, `PersonalOptimizationWatchApp.swift`,
`project.yml`, `project.pbxproj`, `.github/workflows/ios-ci.yml`.

## Verified

Nothing compiled locally (Linux, no Xcode).

- PR run 51934294741 on 490cbc8, all green: Release build of the checked-in project
  (zero warnings; no GrandLineAssets in the Release products), iPhone 18 Pro (1406 unit
  tests incl. the 19 in GrandLineSkinTests, 23 UI tests), iPhone Duo (23 UI tests incl.
  GrandLineSkinUITests, 84 s). The Watch app compiles in both builds.
- XCTest logs "Invalid frame dimension" once in GrandLineSkinUITests; the existing
  check_warnings.sh exception for UI tests covers it.
- The screenshot artifact can't be fetched from the agent's network (blob host blocked);
  a CI step now prints small JPEG copies into the job log.
- 6052aec (poster WANTED on one line, crew titles on one line, "1 day at sea"): run
  51945986136. Release green, iPhone Duo green twice (GrandLineSkinUITests passes; screenshots
  checked). iPhone 18 Pro: 1406 unit tests green both attempts; UI attempt 1 passed 22 of 23
  (GrandLineSkinUITests passed), `test_resetAppReturnsToSetup` failed with "Failed to terminate"
  (simulator, reset untouched by this PR); the one re-run's UI runner crashed before any UI
  test started (XCTWaiter stall). Both are runner problems, not this diff.

## Known limits

- Widgets, Live Activity and complications keep the standard wording.
- The Watch shows skin wording only; sprites stay on the iPhone (the Watch has no
  copy of the imported files).
- Unlock gesture is not covered by a UI test (the UI test launches already unlocked).

## Device-only checks

- Hold About > Version 2 s, see the alert, find Settings > One Piece skin.
- Import a folder from Files on a TestFlight build; Sprites and clips checklist counts.
- Clips play with sound and close at the end.
- Watch wording follows within one snapshot after the switch flips.

## Next steps

1. Push, open a draft PR, watch CI on both phones.
2. Fix any compile errors; re-run.
3. Report screenshots (artifact `grand-line-screenshots-<device>`).
