# Grand Line daily feedback • 2026-12-27

Base is PR #55 at 107372c1bc5e0724aea76ae363837fd4f922c70d on claude/grand-line-skin. Keep this follow-up stacked until #55 lands. No merge or release is authorized.

## What changed

- HydrationView and GrandLineCaptain use the existing pace calculation. Behind pace shows the thirsty pose. Meeting the daily minimum shows victory. The cue reflects recorded water only.
- FastingView shows the hungry pose during a fast and the cook during an enabled plan's eating window. TrainingHubView marks resumable sessions and the weekly recap. LearningHubView uses navigator, musician and coin frames. NutritionTodayCard uses the cook on Quick add meal.
- GrandLineView, GrandLineHubCard and WantedPosterView show daily coverage and completion rewards from ProtocolGoalSnapshot, including its existing grace rules. GrandLineView reloads on foreground and pull to refresh. GrandLineSnapshot defaults to the profile calendar. CrewRosterView and the hub adapt for larger type.
- SpriteAnimationView freezes in inactive scenes and for reduced motion. Both system and app preferences suppress automatic clips. Manual playback stays available.
- GrandLineAssets caches pictures until reload and respects root priority across formats. GrandLineImporter rejects duplicate frame names, still/sequence conflicts and numbering gaps per slot before replacement. GrandLineSettingsSection explains skipped groups and shows readable frame counts or decode warnings. Numbering checks do not guarantee PNG validity.
- GrandLineSkinTests and GrandLineSkinUITests cover pace thresholds, a mixed pack with bad groups, format priority and the daily section.

## Verification and next steps

The source archive matched the base Git tree. Schema parity, icon opacity, whitespace and Swift syntax parsing passed locally. This Linux workspace cannot run Xcode or XCTest. Check the push workflow for Release, iPhone 18 Pro and Duo, including the previously reported simulator launch timeout. No new Swift files or project membership changes.

Keep the owner's art and credentials outside Git. The separate owner pack has 112 numbered PNGs and two images. Extract it in Files and select the folder containing Sprites and Media via Settings > One Piece skin > Import from Files. Imported slots replace earlier versions. Check the dashboard, behind/on pace water state, active fast and workout, completed practice, manual clips, both motion controls, large type and return to the standard skin on device. The push workflow listens to claude/** and the pull request workflow targets main.
