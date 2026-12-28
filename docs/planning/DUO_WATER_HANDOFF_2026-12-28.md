# Grand Line Water navigation on iPhone Duo, 2026-12-28

PR 60 on `codex/grand-line-art-pass`. Base `01658c42a44c48ce7df4877d1e0dd7e8c978dd32`.

## Finding

Run 52234109603 passed Release and iPhone 18 Pro. On iPhone Duo only `GrandLineSkinUITests.test_skinShowsThroughoutAndTurnsOff` failed. The Xcode result recorded one upward swipe and one Water tap at (191, 10.33), in the status bar above the navigation bar at y 24. The old visibility check accepted a midpoint anywhere in the window. The failure tree had Grand Line at the top of the scroll range and Water at y 698 through 742, outside a 678-point window. A retry required an already visible Water button.

## Change

`PersonalOptimizationUITests/GrandLineSkinUITests.swift` uses the frame of Water in the non-lazy stack to choose short drags with a hold at the end. Every attempt requires the entire stationary row to be inside the window clear of the bars and hittable. A missed tap on Grand Line reacquires the row. The test still has at most three taps and must verify the Water screen, return, port preview, crew and skin switch. No app, workflow or fixture changes.

## Verification

Xcode 27.2 with iOS 26.5. On iPhone SE (3rd generation), the prior walkthrough passed but took 14 upward and three downward swipes to find Water. The updated walkthrough passed on the SE and iPhone 17 Pro. Both used a single short drag and opened Water on the first tap. Build for testing, warning check, schema parity, 32 icon opacity checks and staged whitespace passed.

Run `xcodebuild test -project PersonalOptimization.xcodeproj -scheme PersonalOptimization -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' -parallel-testing-enabled NO -only-testing:PersonalOptimizationUITests/GrandLineSkinUITests/test_skinShowsThroughoutAndTurnsOff` to reproduce. The local runtime has no Duo. Confirm the correction on the Duo and require all three PR jobs to pass before merge.
