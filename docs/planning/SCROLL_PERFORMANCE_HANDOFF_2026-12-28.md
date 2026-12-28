# Scroll performance, 2026-12-28

Branch `codex/grand-line-art-pass` at `9e975a0604320c1c469f72161009090bec7b98b8`, on top of `d4c4b2ade13459d0b2bde50b62d23afe1f460cd7`. Follows the three December 28 art and progression handoffs. Clay authorized pushing and merging this work and reported scrolling lag across multiple screens. The earlier local-only status in those handoffs predates this authorization.

## Scope and files

- `Components/DojoComponents.swift` observes SwiftUI scroll phase changes and pauses decorative animation during scrolling. A second swipe within 200 ms cancels the restart. Only decoration reads the pause flag. Fasting, workout clocks, charts and logging stay live. Six landscape crops are shared across screens. Cards use an offset fill for depth in place of a per-card blur. `Components/Theme.swift` holds the adaptive colors once and resolves them at display time.
- `Modules/GrandLine/SeaBackground.swift`, `Modules/GrandLine/Shared/SpriteAnimationView.swift` and `Modules/Character/MascotView.swift` consume the pause signal. It is scoped to a screen, independent of the system and app Reduce Motion settings.
- Shared background integration in TodayView, RootView, OnboardingView, SettingsView, FastingView, HydrationView, TrainingHubView, NewLiftWorkoutView, NutritionDayView, JourneyView, LearningHubView, LearningTimerView, MascotVariantPickerView and AchievementsView. GrandLineView also handles its custom background.
- `Modules/Engagement/AchievementProgress.swift` and `AchievementRegistry.swift` move the saved historical scan to its own actor and fresh read context. A pending edit on the main context keeps the existing synchronous path. Only values cross the actor boundary. Today and Achievements use the new async refresh. Unlocking still happens on the main actor after a fresh ledger read. `PersonalOptimizationTests/Modules/AchievementServiceTests.swift` covers pending edits, subsequent saves, parity with the original calculation and overlapping requests.
- No new dependencies, schema or data retention changes. The private pack, diagnostic code and output files remain outside Git.

## Checks

- The test build and all 1,512 unit tests passed locally on iPhone 17 Pro, iOS 26.5. This included the three new service tests. The final 200 ms restart adjustment followed that unit run and was rebuilt in the diagnostic copy.
- In an isolated simulator build with the private sprite pack, motion enabled and an in-memory profile, a temporary probe issued eight alternating animated scrolls 350 ms apart per screen. It counted SwiftUI timeline callbacks. The first change reduced wave updates but restarted sprites between consecutive swipes. With the restart delay, wave callbacks fell from 44 to 1 on Voyage, 43 to 1 on Haki and 44 to 1 on Ship. Sprite callbacks changed from 48 to 4, 75 to 63 and 238 to 89 respectively. All three resumed within the 650 ms observation window after the last scroll.
- Standard Today, Training and Dojo had no measured display-link gaps over 25 ms in either the original or final run. Water did not expose a scroll view to this probe. The numbers describe renderer work in a simulator, not physical device frame rates. No actual user history was used. CI is the final gate.

## Reproduce and follow up

Run the following from the repository root.

```sh
bash scripts/check_schema_parity.sh
bash scripts/check_assets.sh
git diff --cached --check
xcodebuild test -project PersonalOptimization.xcodeproj -scheme PersonalOptimization \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' -parallel-testing-enabled NO \
  -only-testing:PersonalOptimizationTests \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testDojoCompanionAcrossStandardTabs \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testMascotPreviewsDoNotChangeLiveStateOrEarnWorkoutCredit \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testQuickWaterLogShowsConfirmation \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testTodayCoachCanStartAndSaveWorkoutWithoutSetup \
  -only-testing:PersonalOptimizationUITests/GrandLineSkinUITests
```

Run the PR checks before merging. On a physical iPhone, scroll Today, Water, Training and Dojo repeatedly in both themes with a full history. Check that effects resume at rest and remain still with Reduce Motion. Use Instruments Animation Hitches on the phone if lag persists. No device install or submission is part of this change.
