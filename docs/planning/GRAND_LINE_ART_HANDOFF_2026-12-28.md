# Grand Line art pass, 2026-12-28

Local branch `codex/grand-line-art-pass` started at `origin/main` commit `d4c4b2ade13459d0b2bde50b62d23afe1f460cd7`. No push, deployment or submission.

## Scope

The owner-only iPhone theme follows the existing 24-stop route. Voyage shows the current port, next stop, bounty and four daily goals. Ship brings the crew onto the deck. The Grand Line screen has a framed wanted poster, crew shortcuts, Haki progress and a port guide. Tapping another port previews its scenery and visitor. Returning to the ship restores the current view. Browsing never logs progress. A personal poster photo takes priority. The original single-banner pack remains usable.

The owner's private ZIP contains 26 animations (112 frames), the original banner and background, eight backdrops, 23 unmodified sheets and a visitor index. Laugh Tale keeps the flag or captain. The local folder includes credits and mappings. Keep the ZIP, preview, screenshots and source art outside Git and Release builds.

## Changed files

Under `PersonalOptimization/Modules/GrandLine/` the route and asset work is in `GrandLineProgress.swift`, `GrandLineImporter.swift`, `Shared/GrandLineAssets.swift`, `SeaBackground.swift` and `SeaPalette.swift`. The updated screens in `Views/` are `GrandLineHubCard.swift`, `GrandLineView.swift`, `WantedPosterView.swift`, `VoyageMapView.swift`, `CrewRosterView.swift`, `HakiTrainingView.swift` and `GrandLineSettingsSection.swift`.

Other iPhone files are `Views/RootView.swift`, `Modules/Character/{CharacterView,MascotView,MascotVariantPickerView}.swift`, `Modules/Engagement/Views/DailyWorkoutCard.swift`, `Modules/Fasting/Views/FastingView.swift` and `GrandLineAssets/README.md`. No model, target membership or dependency changes.

Tests changed in `PersonalOptimizationTests/Modules/GrandLineSkinTests.swift`, `PersonalOptimizationUITests/GrandLineSkinUITests.swift` and `PersonalOptimizationTests/Services/NotificationServiceTests.swift`.

## Verified locally

- Xcode 27.2 on the iOS 26.5 simulator. All 1,496 unit tests passed. Five iterations of the 35 skin and nine workout reminder tests passed, 220 executions in all.
- The Grand Line UI test passed on iPhone 17 Pro in light mode and iPhone 17e in dark mode. It opens Water, previews Shells Town, returns to Dawn Island, checks the crew and switches back to standard tabs. Captures use sample data and paused animations. The old pack also rendered on the smaller phone at Accessibility Medium.
- Simulator walkthroughs read files placed in the simulator's Application Support directory. Separately, a local Swift harness ran the app importer on the extracted ZIP. It accepted 112 frames and 34 media files with no failures, invalid slots or unrecognized files. The port renderer decoded all 23 portraits.
- The unsigned arm64 simulator Release build passed. The products contained no GrandLineAssets folder, visitor sheets, visitor index or dev key. Warning, schema, icon and diff checks passed.

## Failures investigated

A shared card shadow experiment coincided with a SwiftUI launch crash. That experiment was reverted in full before both passing walkthroughs. No shared card edits remain. A later unit run reported a crash during the first asset test. The crash report showed an overlapping workout reminder task appending to the fake notification center's array. The test double now locks reads and mutations of that array. Production notifications are unchanged. No known failing checks remain in the tested scope.

## Reproduce

Run these commands from the repository root with a local iPhone 17 Pro simulator. The generic Debug bundle contains placeholders. Use the private import for visual review.

```sh
bash scripts/check_schema_parity.sh
bash scripts/check_assets.sh
git diff --check
xcodebuild test -project PersonalOptimization.xcodeproj -scheme PersonalOptimization \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' \
  -parallel-testing-enabled NO -only-testing:PersonalOptimizationTests \
  -only-testing:PersonalOptimizationUITests/GrandLineSkinUITests
xcodebuild build -project PersonalOptimization.xcodeproj -scheme PersonalOptimization \
  -configuration Release -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO ONLY_ACTIVE_ARCH=YES ARCHS=arm64 -jobs 4
```

## Next review and device-only checks

Open `~/Downloads/GrandLine-Preview.html` locally for nine comparisons and the port gallery. For an iPhone running this branch, extract `GrandLine-Voyage.zip` in Files. If needed, hold Version for two seconds under Settings > Data and about > About. In Settings > Look > One Piece skin > Import from Files, select the extracted folder containing Sprites and Media. The pack replaces matching imported slots. Check animation timing, Reduce Motion, a personal poster photo and switching back to the standard look. The physical Files picker, Watch, regular-width Duo layout and full unrelated UI suite remain untested.
