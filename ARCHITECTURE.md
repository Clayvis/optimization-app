# ARCHITECTURE.md

Locked technical decisions. Not open for debate during planning. Changing a decision requires writing `.work/decisions/<id>-<topic>.md` first with rationale, alternatives considered, and impact analysis.

## Platforms

- iOS: 18.0+ minimum.
- watchOS: 11.0+ minimum.
- Mac Catalyst: not supported.
- visionOS: not supported.

iOS 18 baseline gives access to: SwiftData, ActivityKit Live Activities (Dynamic Island), App Intents, Control Center widgets, Translation framework, ScreenshotKit. No deployment target lower than iOS 18 supported.

## Language and Framework Versions

- Swift 6.0+ with strict concurrency mode enabled.
- SwiftUI for all UI on both targets.
- Swift Concurrency (async/await, actors). No completion handlers, no Combine for new code.
- `@Observable` macro replaces `ObservableObject` + `@Published`.

## Persistence

- SwiftData for all local persistence.
- All `@Model` classes live in `Models/` directory, one file per model.
- Local only: the App Group store opens with `cloudKitDatabase: .none` (`PersistenceBootstrap`). No iCloud mirroring, no CloudKit code. If the store cannot open, the app falls back to an in-memory recovery store and never deletes the file on disk.
- Schema versioning via `VersionedSchema` from day one. Migration plan for every schema change.
- **Single source of truth for the schema**: `AppSchema.current` (in `Models/AppSchema.swift`). Every production `ModelContainer` MUST construct its `Schema` via `AppSchema.schema()`. Several processes open the same App Group store file (on the iPhone the app and its App Intents; on the Watch the app and its complications), and the iPhone and Watch exchange rows through the sync payloads. If any of them declares a different schema version, one opener migrates the file under another, or a payload carries fields the other side does not know. The safe answer is "do not let that happen". Cross-cutting test CT-1 enforces this.
- **Schema-bump-only-when-required rule** (metadata-blob-first):
  - Bump the schema (new `SchemaVN`) ONLY for actual entity changes: new `@Model` classes, new relationships, type changes.
  - Additive default-valued scalar attributes ride on `metadataBlob: Data?` instead of forcing a new schema version. Read via `metadata(_:as:)`, write via `setMetadata(_:value:)`. Pattern lives on `DailyLog` and `UserProfile` already; extend to other entities when an additive scalar field would otherwise require a new SchemaVN.
  - Migrating a metadata-blob field into a first-class column is allowed on the next legitimate schema bump (consolidate at the next mandatory version).
- **DailyLog writes** must go through `DailyLogStore.upsert(for:)` (in `Services/DailyLogStore.swift`). Direct `DailyLog(date:)` construction is forbidden outside `DailyLog.swift` itself, the store, and the JSON import path. The models were designed for CloudKit, which prohibits `@Attribute(.unique)`, and adding a unique constraint now would need a migration that merges existing duplicates first, so uniqueness stays application-side via the store plus a one-shot dedupe migration (`DailyLogDedupeOnce`).
- **Calendar / time-zone resolution** for app logic (day boundaries, streak rollovers, schedule blocks, notification suppression) must go through `UserCalendar.current(modelContext:)` (in `Services/UserCalendar.swift`). It reads `UserProfile.timezone` by default; the user can opt into device-tz via `UserProfile.travelModeFollowsDevice`. Display formatters (`DateFormatter` for "now" labels) should stay on the device's `TimeZone.current`.

## Sync

- No iCloud and no server. Health data stays on the user's iPhone and Apple Watch (decided 2026-12-18 for App Review Guideline 5.1.3(ii); see `docs/planning/LOCAL_ONLY_SYNC_*_HANDOFF_2026-12-18.md`). The copy earlier versions put in the user's private iCloud database is neither read nor written; the user deletes it in iOS Settings.
- The iPhone is the source of truth. The iPhone and the Watch sync directly over WatchConnectivity: `PhoneSyncCoordinator` (iPhone) and `WatchSyncCoordinator` (Watch), started at launch only for the durable store and never under tests.
- iPhone to Watch: a snapshot (`PhoneSnapshot`, built by `SnapshotBuilder`) after the iPhone's saves. It carries the whole profile, schedule, custom templates and streaks, and a rolling window of 8 days of daily logs, workout events, effort records, completions and prescriptions (2 days of drinks). It goes as the application context, or as a file above the 48 KB budget. A history file (120 days of sessions, older effort records) goes with the first push and then at most every 6 hours. Nothing is sent when no paired Watch has the app.
- Watch to iPhone: each change the Watch makes (drinks, fasts, minutes, completions, workout events, effort records, finished sessions, prescription status) goes into a persistent outbox (`WatchOutbox`) and is sent as an envelope (`WatchEnvelope`) until a snapshot confirms it.
- Matching and conflicts: rows have no shared ID column, so they are matched by keys (`SyncKeys`: dates within 1 second, workout events by `sourceID`, then HealthKit UUID, lifts by `sessionID`, effort records by `id`). The iPhone applies each change once (`WatchChangeApplier`, idempotent by key, with a per-install watermark for minutes), then runs the repairs (DailyLog dedupe and water reconcile, streak recompute). The Watch replaces its copy inside each window with the snapshot and lays its unconfirmed changes back on top (`WatchSnapshotApplier`).
- A reset or restore on the iPhone starts a new epoch (`dataWasReplaced()`); the Watch then drops its replica and any change made against the old data.
- Sync bookkeeping (`SyncLedger`, `WatchOutbox`) lives in small JSON files in Application Support, not in SwiftData.
- One iPhone and its paired Watch only. A second iPhone or an iPad does not sync. Deleting the app deletes its data; the JSON export in Settings > Data is the way to keep or move it.

## HealthKit

- Read: bodyMass, restingHeartRate, heartRateVariabilitySDNN, sleepAnalysis, stepCount, activeEnergyBurned, basalEnergyBurned, walkingHeartRateAverage, vo2Max.
- Write: workouts (.functionalStrengthTraining for lift, .basketball, .swimming), bodyMass on manual entry, dietaryWater on hydration log.
- Background delivery: enabled for sleepAnalysis and bodyMass.
- Privacy manifest entry required for each data type.

## Workouts

- Lift: HKWorkoutSession with .functionalStrengthTraining, indoor location.
- Basketball: HKWorkoutSession with .basketball, configurable indoor/outdoor.
- Swim: HKWorkoutSession with .swimming, pool location, configurable pool length (default 25m for McTureous).
- Live data: HKLiveWorkoutBuilder on watch, mirrored to phone via WatchConnectivity.
- Auto-pause: enabled via WorkoutConfiguration where supported.

## Notifications

- UserNotifications framework, local only.
- No remote push, no APNs, no notification service extension.
- Categories registered at app launch in `NotificationService.shared.register()`.
- Smart suppression rules implemented as filters before scheduling.
- Critical alerts entitlement NOT requested (Achilles pain doesn't qualify).

## Live Activities (M2 onward)

- ActivityKit framework.
- Active activities: fasting timer, current workout, study Pomodoro.
- Dynamic Island presentations: compact, expanded, minimal.
- Lock screen presentation included.
- Activity attributes use ContentState pattern with start/end dates so OS can compute progress without app updates.

## Glanceable surfaces (as-built)

The original standalone iOS Home Screen widget extension was REMOVED (commit
bd2d46a): a new extension bundle ID broke Xcode Cloud archive auto-signing.
Re-adding it requires registering the App ID (with App Groups) in the Developer
portal first. The glanceable surfaces that shipped instead, with no new bundle
IDs:

- **Watch Complications extension** (`PersonalOptimizationWatchComplications`):
  WidgetKit timeline providers for hydration progress, fast countdown, current
  block, the protocol-goal ring, and the mascot. Share one process-lifetime
  `ComplicationStore` container and read the App-Group store with device-tz day
  boundaries.
- **Live Activity extension** (`PersonalOptimizationLiveActivity`): the fasting
  timer, the workout, and the DailyGoal "goal as a shape" on the lock screen +
  Dynamic Island. Its widget bundle also carries `MascotHomeWidget`, the iOS
  Home Screen mascot widget, so it needs no bundle ID of its own.
- Any further iOS widget would render the same `ProtocolGoalSnapshot` the
  complication uses, so the number can never drift.

## Secrets

- Keychain via custom `KeychainService` wrapper.
- Stored items: Anthropic API key (single string).
- Access: by default `kSecAttrAccessibleAfterFirstUnlock` with `kSecAttrSynchronizable`, so the key follows the user through iCloud Keychain (M4.2). Settings > AI can switch it to `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (`UserProfile.apiKeyICloudSync`). This is the app's only use of iCloud.
- Never log keys, never write to UserDefaults, never include in JSON export.

## PDF Parsing

- Primary: PDFKit `PDFDocument.string` for text-based PDFs.
- Fallback: Vision `VNRecognizeTextRequest` for scanned PDFs (detected when text extraction yields fewer than 50 lines).
- Algorithm: see `References/biomarker-tracker.html` `parseLines()`. Port directly.
- DOD MTF detection: count of "Laboratory" sentinel lines >= 3 triggers DOD pair extraction.

## Anthropic API

- Endpoint: `https://api.anthropic.com/v1/messages`.
- Models (`ClaudeModel`, `Services/ClaudeModel.swift`): offered are `claude-sonnet-5-6` (a new profile's choice), `claude-opus-5-6` and `claude-haiku-5-5`. `claude-opus-4-7`, `claude-sonnet-4-6` and `claude-haiku-4-5-20251001` still work for a profile that stored one, with the request they always had.
- The offered models always think before they answer. For them `ClaudeAPIClient.requestPlan` sends `output_config.effort` (`low` for short replies, `medium` for plans), raises `max_tokens` by 30% plus room for thinking, and waits 60 or 120 seconds. A declined request (`stop_reason` "refusal") or a reply with no text is `ClaudeAPIError.noAnswer` and falls back to the next model.
- API version header: `2023-06-01`.
- API calls only on explicit user action (never automatic, never silent).
- Every Coach, workout, schedule, quote and lab call counts against Daily AI use (`TokenBudgetService`); Off stops them.
- Network calls in dedicated `ClaudeAPIClient`. URLSession with default configuration; the earlier models keep timeoutInterval=30s.
- Errors surfaced to UI via ErrorBanner component with user-readable message.

## Charts

- Swift Charts framework.
- iPhone: trend visualizations, biomarker overlays, weekly review aggregates.
- Watch: simple gauges and progress bars only (Swift Charts support on watchOS limited).

## Animations

- All animations native SwiftUI: `.animation`, `.transition`, `.scaleEffect`, `.opacity`, `.offset`, `withAnimation`.
- Mascot character: static PNGs with cross-fade transitions, subtle breathing scale animation, alert-triggered scale pulse.
- Reduced motion: `@Environment(\.accessibilityReduceMotion)` toggles all decorative animations.
- No third-party animation libraries.

## Project Structure

```
PersonalOptimization.xcodeproj
├── PersonalOptimization (iOS app target, deployment iOS 18.0)
├── PersonalOptimizationWatch (watchOS app target, deployment watchOS 11.0)
├── PersonalOptimizationWatchComplications (watchOS WidgetKit extension)
├── PersonalOptimizationLiveActivity (iOS WidgetKit extension: Live Activities + Home Screen mascot widget)
├── PersonalOptimizationTests (unit test target)
└── PersonalOptimizationUITests (UI test target)
```

## Code Organization

```
PersonalOptimization/
├── PersonalOptimizationApp.swift             # @main, ModelContainer setup
├── Resources/                                 # Bundled JSON seed data
├── Assets.xcassets/                           # Images, colors, mascot PNGs
├── Models/                                    # SwiftData @Model classes
├── Modules/                                   # Feature modules
│   └── <ModuleName>/
│       ├── <ModuleName>Service.swift         # Business logic singleton
│       ├── <ModuleName>View.swift            # Top-level view
│       └── Components/                        # Module-specific subviews
├── Services/                                  # Cross-cutting services
├── Views/                                     # Top-level navigation
└── Components/                                # Reusable UI
```

## SwiftData Models (final list, see DATA_MODELS.md)

13 models total:

1. UserProfile
2. ScheduleBlock
3. DailyLog
4. LiftSession + LiftExercise + LiftSet (3 related)
5. BasketballSession
6. SwimSession
7. LabDraw
8. WearableEntry
9. ProtocolEntry
10. PomodoroSession
11. AdminTask
12. LearningStreak
13. CharacterStateLog (added at M6.5)

Adding any model requires writing a decision record.

## Testing

- XCTest for unit tests.
- No mocking framework. Hand-rolled test doubles only.
- Snapshot tests deferred until v0.5+.
- CI: GitHub Actions on push to main and PR. Build, test, lint.
- See TESTING.md for full strategy.

## Linting

- SwiftLint via SPM build plugin (Apple-supported pattern, not third-party runtime).
- If SwiftLint causes friction, drop it. Code style enforced by review.

## Localization

- Base: en-US. All user-facing strings in `Localizable.xcstrings` from day one.
- No additional locales for v1.

## Accessibility

- VoiceOver labels on all custom controls.
- Dynamic Type respected via `@ScaledMetric`.
- Reduced motion variants for all decorative animations.
- Color contrast: AA minimum, AAA for primary text.

## CI / Build

- CI (`.github/workflows/ios-ci.yml`) builds and tests with Xcode 27.2: a
  Release build of the checked-in project, and the test matrix on iPhone 18 Pro
  (unit + UI tests) and iPhone Duo (UI tests).
- `xcodebuild` from CLI for headless builds.
- Build commands run by Claude Code:
  - `xcodebuild -scheme PersonalOptimization -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build`
  - `xcodebuild test -scheme PersonalOptimization -only-testing:PersonalOptimizationTests -destination 'platform=iOS Simulator,name=iPhone 18 Pro'` (unit tests; there is no `PersonalOptimizationTests` scheme)
- Watch builds: `-scheme PersonalOptimizationWatch -destination 'platform=watchOS Simulator,name=Apple Watch Ultra 2 (49mm)'`
- There is no separate widget scheme. The `PersonalOptimization` scheme builds
  the Live Activity extension (an app dependency) and, through the watch app,
  the Watch Complications extension. Shared schemes: `PersonalOptimization`
  and `PersonalOptimizationWatch` (see `project.yml`).

## Apple Developer Account

- Free personal team works for development and 7-day device installs.
- Paid Apple Developer Program ($99/year) required for:
  - HealthKit background delivery
  - Push notifications (not used in v1)
  - TestFlight distribution
  - App Store submission
- Decision required before M7. Default assumption: paid account by M7.

## Privacy Manifest

`PrivacyInfo.xcprivacy` required from M1. Updated as features land:

| Milestone | Privacy entries added |
|-----------|----------------------|
| M1 | NSUserTrackingUsageDescription (none, set to N/A) |
| M2 | NSHealthShareUsageDescription, NSHealthUpdateUsageDescription |
| M3 | Workout types added to HealthKit usage |
| M5 | Camera/Photo access if PDF photo capture added (DEFER, file picker only for v1) |
| M6 | Widget timeline data |
| M7 | Notification authorization rationale |

## Dependencies

ZERO. All Apple frameworks. If any third-party need arises, write a decision record first and pause for user approval.

## What's Different from a Generic iOS App

1. **Privacy-first by default**: no analytics, no crash reporting third-party SDKs, no marketing pixels. Use MetricKit for crash data, OSLog for diagnostics.
2. **Watch-first UX**: phone is for configuration and review, watch is for daily interaction. Optimize watch performance over phone.
3. **Offline-first**: app fully functional without internet. Anthropic API calls are the only network operations and are explicitly opt-in.
4. **Single user**: no auth flow, no user switching, no profiles beyond UserProfile entity.
5. **Mascot as retention**: character emotional state is core UX, not decoration. Drives behavior.
