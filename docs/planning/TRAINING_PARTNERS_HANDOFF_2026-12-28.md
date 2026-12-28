# Training Partners, 2026-12-28

Base `98d01b526d112d61f0d2f9bdeef5ba4b184fb957` on `codex/training-partners`. Clay requested all four phases of the private two-person feature. Separate appearances are required. This request allows a single mutually confirmed partnership. No public leaderboard, backend, cloud database, additional Apple capability, API key or new dependency.

## Scope

- Dojo or Ship > Training partners. Each person creates a nickname and exchanges the public invitation by QR or text. Compare verification strings and confirm on each phone. Local partners discover each other through Bonjour on `_trainpair._tcp`. Leave both apps open nearby. Away from home, use Sharing to send and read encrypted text or a text file. These are directional updates. Each person sends their own. There is no background delivery guarantee, push server, or automatic internet sync. The Mac firewall was left alone.
- One local partnership file under Application Support/Partners. File protection is complete and the folder is excluded from backup. Curve25519 keys stay on the device. Derived directional keys protect the share projection using CryptoKit AES-GCM. This is a separate file from SwiftData and the tracking export. Each phone owns its revision, dates, goal, optional aggregates and posts. Updating a projection cannot write to personal logs. Enabling partner sharing does not enable either theme, change a Watch skin or send a private sprite. Privacy choices are local. Pausing closes the transport, hides glances, protects the week and excludes paused days. Resuming allows messages now and workout totals tomorrow. Explicit Disconnect and Reset erase only this device's partnership. A health restore pauses sharing first.
- Weekly matches use local Monday to Sunday. A target is captured from the current training preference. Points equal round(100 times distinct credited training days / target), capped at 100. Both snapshots must close before the weekly result counts. Recovery, travel, sick and freeze cannot earn exercise credit. A protected week keeps the streak and sits out the rivalry. Monthly trophies total closed competitive score differences by Sunday month. Challenges with optional stakes need acceptance. Personal best compares point improvements over prior bests. Simultaneous accepted proposals resolve deterministically by ID.
- Team XP is both percentages plus 50 for a joint chest. Levels cost 200 XP, stops cost 100. The same level advances either a mountain home or a ship. New scenery at levels 3 and 8. Lanterns, equipment, outfits and trophy at 2, 4, 5 and 6. Each week 160 combined points defeats a boss, three defeats per quarter earn a seasonal trophy. The 73 shared awards are separate from the 140 personal awards. Sunday recaps are shareable images. Notifications are opt-in local notices on receipt with quiet hours. Glances are opt-in. High fives use the existing WatchConnectivity channel separately from the workout replica.
- No deployment, portal or submission activity. The indication of partner updates in the privacy manifests is explanatory. No readable partner content goes to the developer or any app service. Review against [Apple's data collection definition](https://developer.apple.com/app-store/app-privacy-details/) and recheck export compliance before a future submission.

## Files

- `PersonalOptimization/Modules/Partners` includes PartnerSeason, PartnerJournal, PartnerNearby, PartnerStore, PartnerGlance, PartnerArt, PartnerSharing, TrainingPartnersView, PartnerFeed and PartnerRivals. Two original atlas assets in Assets.xcassets/PartnerHomes and PartnerItems.
- RootView, AboutView, SettingsDataSection, RestoreDataView, ResetAppSheet, DataResetService, WorkoutLiveActivityController and BarcodeScanPanel. WatchConnectivityService, IdleHomeWatchView, PartnerWatchCard, LiveActivityBundle and PartnerWidget. Info.plist, both app privacy manifests, docs/PRIVACY_POLICY.md, project.yml, checked-in project, PartnerTests, PrivacyPolicyTests and GrandLineSkinUITests.

## Verification

Xcode 27.2, iPhone 17 Pro simulator, iOS 26.5. The first full regression found a privacy wording failure. Restored the local-storage statement, clarified the opt-in exception, and added coverage without changing the original assertion. All 1,526 unit tests passed, including 13 partner tests and seven policy tests. All eight selected UI tests passed across the suite. They covered the invitation consent boundary, both partner layouts, Rivals, recap, calendar, awards, sharing, existing skin navigation and switch, standard companion, weekly Water and Settings. The three partner UI tests were also run separately. Apple Watch and WidgetKit compiled in the simulator builds.

The Mac command-line Wi-Fi listener was blocked by its firewall. A separate local harness limited to loopback exercised real Bonjour discovery, bidirectional exchange and delivery of an 800-post update. No user data was exchanged. The nearby transport only reports a connection after the first authenticated update. Morning notes are sent during exchange. Only their in-app display is delayed. The protected local journal was tested with separate file-backed stores, duplicate Watch actions, replayed updates, same names, independent targets, pauses, calendar boundaries, scoring, awards and reset. No actual partner was contacted.

The checked-in project built for testing and unsigned arm64 simulator Release. An isolated XcodeGen copy had the same target membership for every new file. No private GrandLineAssets directory or dev API key in Release. Schema parity, plist validation, staged whitespace, the warning gate and all 32 icon opacity checks passed. The final arm64 simulator Release and test builds passed after the feed copy and morning note changes. The final run passed all 1,526 unit tests and the three new UI tests. The offline preview on this Mac is `~/Downloads/Training-Partners-Preview.html`. It contains sample simulator captures and is intentionally outside Git. WebKit loaded both themes and captured all four sections. No GitHub CI or physical device checks in this pass.

## Reproduce

```sh
bash scripts/check_schema_parity.sh
bash scripts/check_assets.sh
git diff --cached --check
xcodebuild test -project PersonalOptimization.xcodeproj -scheme PersonalOptimization \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' -parallel-testing-enabled NO \
  -only-testing:PersonalOptimizationTests \
  -only-testing:PersonalOptimizationUITests/GrandLineSkinUITests \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testDojoCompanionAcrossStandardTabs \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testPrimaryNavigationAndScheduleSettings
xcodebuild build -project PersonalOptimization.xcodeproj -scheme PersonalOptimization \
  -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO \
  COMPILER_INDEX_STORE_ENABLE=NO ONLY_ACTIVE_ARCH=YES ARCHS=arm64
```


## Device-only checks

Pair a Mountain Dojo iPhone and a Grand Line iPhone. Compare codes, allow Local Network, try a real workout, confirm both see the same XP. Reopen after an overnight boundary, test airplane mode and manual exchange. Verify the camera fallback, VoiceOver, Reduce Motion, small screens, Watch haptics, Watch time away from iPhone, widget tap, notification quiet hours and pauses. Test disconnect using disposable profiles only.
