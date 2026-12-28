# Achievements and goals, 2026-12-28

Local branch `codex/grand-line-art-pass` at base `d4c4b2ade13459d0b2bde50b62d23afe1f460cd7`, following the uncommitted Grand Line art pass documented in `GRAND_LINE_ART_HANDOFF_2026-12-28.md`. No push, deployment, new dependency or schema change.

## Owner experience

- Open Ship > Bounties from the trophy or tile, or use the link under Today on the Grand Line screen. The standard route is Dojo > Achievements.
- The 24 existing identifiers remain intact. There are 116 new achievements, for 140 across seven categories. The 23 arrivals after Dawn Island use the map's own thresholds. Active days continue through 500 and 730. Balanced weeks count a workout, a learning goal and a water goal in the same Monday to Sunday week, including on separate days.
- Goals starts with workouts, water and learning. Edit selects from 11 optional goals and changes their weekly day counts. Training follows the existing workout preference. Recorded days count once per goal. These settings and one long-term pin live in local preferences. No additional daily obligations, reminders, streak penalties or XP.
- All supports search, category filtering and pinning. Earned shows the permanent collection and summarizes unseen unlocks in one batch. Personal history can unlock new achievements on the first evaluation. The ledger records the evaluation date. One achievement adds the existing 10 million berries. The first backfill may advance the displayed rank.
- The water achievement now uses the personalized schedule and recorded effort, replacing a fixed 64 oz check. The archive streak requires distinct consecutive calendar days. Grace, skip, unfinished and future workout events do not count as completed training. No existing awards are revoked.
- The previous private art pack still works. Earned port badges use its local visitor sheets, with the crew flag as a fallback. Keep the private pack and all previews out of the repository.

## Files

- `PersonalOptimization/Modules/Engagement/` contains the updated `AchievementRegistry.swift`, new `AchievementCatalog.swift`, `AchievementProgress.swift`, `WeeklyGoals.swift` and revised `Views/AchievementsView.swift`.
- `PersonalOptimization/Modules/GrandLine/` changes cover `GrandLineProgress.swift`, `GrandLineSnapshot.swift`, `Shared/SkinWord.swift`, `Views/GrandLineHubCard.swift` and `Views/GrandLineView.swift`.
- `PersonalOptimization/Views/RootView.swift` links the Ship trophy. `PersonalOptimization/PersonalOptimizationApp.swift` adds an in-memory history fixture gated by UI test flags. `PersonalOptimization.xcodeproj/project.pbxproj` includes the three new files already selected by the app source directory in `project.yml`. XcodeGen confirmed membership.
- Unit coverage in `PersonalOptimizationTests/Modules/AchievementServiceTests.swift` and `GrandLineSkinTests.swift`. Workflows in `PersonalOptimizationUITests/GrandLineSkinUITests.swift`.

## Verification

- Xcode 27.2, iOS 26.5 simulator. All 1,505 unit tests passed on iPhone 17e including 23 achievement tests. Coverage includes local Monday boundaries across DST, duplicate records, first-run backfill, meal days, subject combinations, personal water adjustments, pinning, preferences and rank progress.
- iPhone 17 Pro light mode passed the full Grand Line screen walkthrough and the new Bounties test. The 17e dark mode Bounties test passed. The first editor test tap landed on the row label. The test now taps the switch itself and verifies its value before closing.
- Local review file `~/Downloads/GrandLine-Progress.html` contains all 140 definitions from the Swift catalog and eight simulator captures. Search, categories and screenshot switching passed an offline script check. The screenshots show sample history.
- Schema parity, icon opacity and whitespace checks passed. The standard-theme UI test on iPhone 17 Pro passed, opening Achievements, following its Water weekly goal and returning. The unsigned arm64 simulator Release build passed. The Release products contained no GrandLineAssets folder, visitor files or dev key. The warning gate passed across both builds and all final test logs. No known failures remain in the tested scope.

## Reproduce

Run from the repository root with the indicated simulator installed.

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

## Next review

Open the private preview for a local review. On a physical iPhone with this build, check a Watch-originated workout, the next weekly rollover and preference persistence after relaunch. Regular-width Duo and the full unrelated UI suite were outside this simulator pass.
