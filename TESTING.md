# TESTING.md

Test strategy for the v1 build. Tests are required for every milestone close per Quality Gates.

## Frameworks

- XCTest for unit tests.
- XCTest with `XCUIApplication` for navigation, quick logging, and workout/rest UI smoke tests.
- No third-party mocking framework. Hand-rolled test doubles only.

## Coverage Targets

| Layer | Coverage |
|-------|----------|
| Models (SwiftData entities) | 70%+ |
| Services (business logic) | 80%+ |
| Modules (feature logic) | 70%+ |
| Views | 50%+ via Preview validation |
| Parsers (PDF, JSON) | 90%+ |
| Formula calculators (PhenoAge, streaks, adherence) | 95%+ |

Run coverage report: `xcodebuild test -scheme PersonalOptimization -enableCodeCoverage YES`.

## Local Xcode setup

The active checkout on this Mac is `~/Developer/optimization-app`. The previous
Desktop location links to it. Keep the active checkout outside iCloud-managed
Desktop/Documents folders: Xcode's file coordination stalled on the cloud copy.

Local verification uses Xcode 27.2 (iOS and watchOS 27.2 SDKs), the version
CI pins below. Building with the iOS 27 SDK is what lets the app resize on the
iPhone Duo's inner display; an app built with the iOS 26 SDK is shown
centered there with empty space around it. After installing Xcode, accept its
license (`sudo xcodebuild -license accept`; until then xcodebuild, xcrun and
simctl refuse to run), complete its first-launch setup, install the iOS 27.2
simulator runtime (it includes an "iPhone Duo" device), and select Xcode under
Settings > Locations > Command Line Tools. If macOS requests developer-tool
authorization, complete that system dialog before running hosted tests.

```sh
xcode-select -p
xcodebuild -version
/usr/sbin/DevToolsSecurity -status
xcodebuild test \
  -project PersonalOptimization.xcodeproj \
  -scheme PersonalOptimization \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.2' \
  -parallel-testing-enabled NO \
  CODE_SIGNING_ALLOWED=NO \
  COMPILER_INDEX_STORE_ENABLE=NO
```

The shared Test action supplies `--unit-testing`, which uses an in-memory
container and suppresses production launch side effects, and it launches
the unit-test host without LLDB attached (`debugEnabled: false` in
project.yml). UI tests launch the app separately with `--ui-testing` and
seed an onboarded test profile. Normal Run actions do not use either flag.
Five Keychain tests skip when the unsigned simulator lacks Keychain
entitlements; verify them with signing on a device.

Known local flake (Xcode 26.6, iOS 26.5 simulator): xcodebuild sometimes
launches the unit-test host with no arguments and no XCTest environment,
so the test bundle never loads. An unsigned host then dies with `Early
unexpected exit ... signal trap before establishing connection`; a signed
host sits idle until xcodebuild gives up with `The test runner hung before
establishing connection`. Confirm with
`xcrun simctl spawn <udid> launchctl procinfo <host pid>`, which reports
`argument count = 1` in that state. Shut the simulator down
(`xcrun simctl shutdown <udid>`) and rerun. When a fresh boot of the same
device does not clear it, running on another device (`-destination
'platform=iOS Simulator,name=iPhone 17'`) has.
`CODE_SIGNING_ALLOWED=NO` is not the cause; the suite passes with and
without it once the host launches correctly. The same flake can hit a UI
test's app launch: the app starts without `--ui-testing`, so no fixture
exists and the first wait fails. The app log then shows production-only
side effects, such as `CKAccountStatusNoAccount`, a notification
authorization request, or `BG archive submit failed`
(`xcrun simctl spawn <udid> log show --predicate 'process == "PersonalOptimization"'`).
It is not a test or app failure. Seen repeatedly on 2026-09-28 during
back-to-back runs: the simulator relaunched the already-installed app in
the background, without arguments, 20 to 30 s before the first test, and
the first test's launch came up the same way. What cleared it was removing
the app and its UI test runner from the simulator, then booting fully:

```sh
xcrun simctl uninstall <udid> com.rawlins.PersonalOptimization.uitests.xctrunner
xcrun simctl uninstall <udid> com.rawlins.PersonalOptimization
xcrun simctl shutdown <udid>; xcrun simctl boot <udid>; xcrun simctl bootstatus <udid> -b
```

This is simulator-only test data. Never apply it to a device with real data.

Second environmental failure: dozens of unrelated tests fail at once with
`NSCocoaErrorDomain Code=260` for bundled JSON (`default_schedule.json`,
`lift_templates.json`) at a path under `containermanagerd/Dead/`. The
simulator retired the installed app bundle mid-run, usually after
back-to-back `xcodebuild test` installs on one device. Check that the built
`.app` contains the files, shut the simulator down and rerun; it is not a
code failure.

InBody photo reading is tested without any real scan: `InBodySampleSheet`
(Debug builds only) is a synthetic 770-style sheet with made-up values and
the sheet's traps (graph scales, ranges, the control, segmental-fat and
history sections, pound and percent sub-rows, split decimals). Parser tests
use its text layout; `InBodySheetRecognizerTests` renders it and reads it
through Vision; the UI test reads it through `--ui-testing-inbody-photo`,
since tests cannot drive the system photo picker. Never commit a real scan
photo or its values: the repository is public.

UI tests: `isHittable` ignores the software keyboard, so a control low in a
form can report hittable while the tap lands on the number pad. After typing,
tap such controls with `tapClearOfKeyboard(_:in:)` in
PersonalOptimizationSmokeTests, which scrolls until the control's center is
above the keyboard.

UI tests run on a compact iPhone simulator only; none assumes an iPhone Duo.
Regular-width layouts (the Duo's inner display) are device checks: the
layout math is unit-tested in AdaptiveLayoutTests, and every screen keeps the
same view tree in both size classes, so compact runs exercise the same
views. `--ui-testing-seeded-schedule` seeds the bundled default week (used by
the time-anchors re-apply prompt test).

## Test File Organization

```
PersonalOptimizationTests/
├── Helpers/
│   ├── InMemoryContainer.swift           # ModelContainer factory for tests
│   ├── TestData.swift                    # Sample data builders
│   └── DateHelpers.swift                 # Date math helpers for fixtures
├── Models/
│   ├── UserProfileTests.swift
│   ├── ScheduleBlockTests.swift
│   └── ... (one per model)
├── Modules/
│   ├── ScheduleServiceTests.swift
│   ├── FastingServiceTests.swift
│   ├── HydrationServiceTests.swift
│   ├── HydrationRulesTests.swift         # pure: training adjustment by effort (cap 48, only workouts known that day), raised target and range, note copy, day-total reconcile and duplicate-row merge rules
│   ├── HydrationTotalsTests.swift        # effort-raised targets on Hydration, tally, streak and trend history (unchanged without records), reconciling waterOz with entries, entry-aware dedupe that keeps the same row on every device, electrolytes as one bottle, basketball water logged live with undo
│   ├── NutritionMathTests.swift          # pure macro/target/summary math
│   ├── NutritionServiceTests.swift       # JST day boundary, targets history, HealthKit delete-then-rewrite
│   ├── InBodyCoachTests.swift            # scan comparison, coach verdict bands, import, RIR backup, V12 migration
│   ├── NutritionPhase2Tests.swift        # repeat meals: snapshot copies, all-or-nothing batches, food order, saved-meal backup, Health writes
│   ├── MascotMotionTests.swift           # companion rig: blink timing, training limbs, gentle recovery, celebration settles
│   ├── BarcodeLookupTests.swift          # barcode check digits and spellings, Open Food Facts parsing and transport, lookup caching
│   ├── LiftServiceTests.swift            # set logging, prefill, suggestion-to-session linking, backup of session identity, workouts built as you go, repeats, quick picks
│   ├── TrainingLoadTests.swift           # pure effort engine: max/resting HR, HRR zones, gap cap, effort basis, acute/chronic ratio and flags, duplicate grouping, copy
│   ├── WorkoutEffortServiceTests.swift   # effort records: writes, Health enrichment, reconcile supersedes (never deletes), load summary, HR profile from records, DailyLog and date of birth
│   ├── SessionEffortCaptureTests.swift   # phone session end (lift, swim, basketball, custom): record saved with the session, Health average/max/zones after, estimates never stored as measured, rating sent with the Health workout
│   ├── TrainingLoadPresentationTests.swift # load line in plain words, effort and heart-rate text, zone bar and basketball zone minutes, weekly buckets, session-to-record matching, strength without sets
│   ├── WatchWorkoutSummaryTests.swift    # watch live capture: zone time from live readings (gap cap, pauses), end summary from Health statistics with live fallback, watch effort input, Always On elapsed text
│   ├── WatchTrainMenuTests.swift         # watch Train page order (today's plan, New, three repeats, sports, activities), set-entry clamps, start/end sync payloads, schedule seed gate
│   ├── WatchSessionCaptureTests.swift    # watch end flow through the session services: measured HR on the session, watch effort record and event linked to the HKWorkout, set undo, discard of unfinished sessions only
│   ├── RecoveryGateTests.swift           # recovery thresholds plus the training-load downgrade (spike, heavy yesterday with HRV below baseline)
│   ├── ProgressionEngineTests.swift      # double progression (+5 lb lower, +2.5 lb upper, hold on missed reps or recovery, -5% when declining, bodyweight reps), whole-word muscle classifier, LiftService prefill from history without case and plan names normalized to history spelling
│   ├── LocalWorkoutPlannerTests.swift    # pure workout of the day: schedule, rest and downgrade, Achilles, time budget, muscle rotation, focus priorities; Next in rotation, the coach's history block, the card summary
│   ├── PrescriptionGuardTests.swift      # pure: rest verdict, downgrade x0.7 sets/loads +1 RIR, Achilles (no jumping or running, seated calf work short of failure, basketball to swim at pain 5+), reason order
│   ├── CoachWorkoutPlanTests.swift       # stubbed API: local plan without a key, offline note on failure or malformed/truncated/invalid replies, guarded coach plans, schedule/budget/history in the prompt, rebuild of an unstarted plan, Sunday weekly-program week
│   ├── InBodyPhotoReaderTests.swift      # result-sheet reading: labels, columns, charts, skipped sections, units, dates, two-pass consensus, Vision end to end
│   ├── AdaptiveLayoutTests.swift         # pure iPhone Duo layout math: readable-width inset, chart heights, tile columns (2 compact, 3-5 regular), two-column plan with the same children in both size classes, Journey heat map fitted to a 375 pt phone
│   ├── BiomarkerParserTests.swift
│   ├── PhenoAgeTests.swift
│   ├── PatternDetectionTests.swift
│   ├── CharacterStateServiceTests.swift
│   └── ...
├── Services/
│   ├── HealthKitServiceTests.swift
│   ├── ActiveStatusServiceTests.swift    # Lock Screen status text and freshness deadline
│   ├── ReleasedStoreMigrationTests.swift # stores from released builds (V10, V11, V12, V13) open and upgrade to the current schema
│   ├── PersistenceBootstrapTests.swift  # store ladder: App Group store without CloudKit, in-memory recovery
│   ├── SyncCoreTests.swift               # iPhone and Watch sync core on two in-memory stores: codec, keys, idempotent changes, snapshot windows, epochs, outbox and ledger
│   ├── SyncTransportTests.swift          # Watch save reporting, service hooks, both coordinators end to end over the fake transport
│   ├── SyncSwitchTests.swift             # reset and restore start a new epoch, Watch takes the phone's schedule, resend on activation, nothing sent without a Watch app
│   ├── WorkoutImportServiceTests.swift   # Health workout import: dedupe by UUID, no second event for own-watch workouts, effort records and reconcile
│   ├── KeychainServiceTests.swift
│   └── ...
└── PerformanceTests.swift
```

## In-Memory Container Pattern

All tests use an in-memory ModelContainer to avoid touching disk (the app itself is local only, so `cloudKitDatabase: .none` matches production; `PersistenceBootstrapTests` checks the on-disk store opens without CloudKit):

```swift
import SwiftData
@testable import PersonalOptimization

enum InMemoryContainer {
    static func make() throws -> ModelContainer {
        let schema = Schema([
            UserProfile.self, ScheduleBlock.self, DailyLog.self,
            // ... all 13 models
        ])
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [config])
    }
}
```

## Test Data Builders

```swift
enum TestData {
    static func userProfile(name: String = "Test", sex: String = "male") -> UserProfile {
        UserProfile(name: name, dob: Date(timeIntervalSince1970: 764985600), sex: sex)
    }

    static func scheduleBlock(day: Int = 1, start: String = "09:00", end: String = "10:00") -> ScheduleBlock {
        ScheduleBlock(dayOfWeek: day, startTime: start, endTime: end, activity: "Test", type: .training)
    }

    static func liftSession(exerciseCount: Int = 4) -> LiftSession {
        let session = LiftSession(date: Date(), template: "Lift A")
        for i in 0..<exerciseCount {
            let exercise = LiftExercise(name: "Exercise \(i)", orderIndex: i)
            session.exercises.append(exercise)
        }
        return session
    }

    // ... one builder per entity
}
```

## Test Patterns

### Pattern 1: Pure function

```swift
func test_PhenoAge_KnownInputProducesKnownOutput() {
    let values: [String: Double] = [
        "albumin": 4.6, "creatinine": 1.15, "glucose": 100,
        "hs_crp": 0.5, "lymphocyte_pct": 37.2, "mcv": 88.0,
        "rdw": 13.9, "alk_phos": 56, "wbc": 5.10
    ]
    let result = PhenoAge.calculate(values: values, age: 31.5)
    XCTAssertEqual(result ?? 0, 31.2, accuracy: 0.5)
}
```

### Pattern 2: Service with model context

```swift
@MainActor
func test_ScheduleService_CurrentBlockReturnsCorrectBlock() throws {
    let container = try InMemoryContainer.make()
    let context = container.mainContext

    let block = TestData.scheduleBlock(day: 2, start: "10:00", end: "14:00")
    context.insert(block)
    try context.save()

    let service = ScheduleService(modelContext: context)
    let monday11am = Calendar.current.date(/* Monday 11:00 */)!
    let current = service.currentBlock(at: monday11am)

    XCTAssertEqual(current?.activity, "Test")
}
```

### Pattern 3: State machine with overlapping conditions

```swift
@MainActor
func test_CharacterStateService_UrgentBeatsTired() {
    // Set up data: tired AND urgent both true
    // Verify resolved state is .urgent (higher precedence)
}
```

### Pattern 4: Parser regression

```swift
func test_PDFParser_DODPanelExtracts25Markers() throws {
    let url = Bundle(for: type(of: self)).url(forResource: "sample_lab_dod", withExtension: "pdf")!
    let result = try PDFParser.parse(url: url, sex: "male")
    XCTAssertEqual(result.values.count, 25)
    XCTAssertEqual(result.values["glucose"], 100)
    XCTAssertEqual(result.values["tsh"], 0.425)
    XCTAssertEqual(result.values["creatinine"], 1.15)
    // ... all 25 markers
}
```

## What to Test

### Always test

- Pure functions (formulas, parsers, validators).
- State machines (Pomodoro, Fasting, Character).
- Date math (timezone conversions, day-of-week, fast windows).
- JSON serialization/deserialization round-trips.
- SwiftData @Model relationships and cascade deletes.
- Streak calculators with edge cases (gap day, midnight rollover, timezone change).
- Pattern detection rules with known biomarker fixtures.
- Notification suppression rules.

### Test where reasonable

- Services with model context (use InMemoryContainer).
- Views via `#Preview` rendering (manual verification, not automated assertion).
- Watch complication rendering.

### Skip in v1

- HealthKit integration (test on device manually, requires real data).
- iPhone and Watch sync delivery over a real WatchConnectivity session (test on a paired iPhone and Watch). The sync logic itself is unit-tested with two in-memory stores and `FakeWCTransport`: `SyncCoreTests`, `SyncTransportTests`, `SyncSwitchTests`.
- Notification delivery (test on device).
- Anthropic API calls (mock the URLSession instead of hitting live API).
- Live Activities (test on device).
- Widget timeline updates (test in simulator with widget gallery).

## Test Doubles

No mocking framework. Build hand-rolled doubles when needed:

```swift
// Test double for HealthKitService that returns canned data
final class FakeHealthKitService: HealthKitServiceProtocol {
    var stubbedSleepHours: Double = 7.5
    var stubbedHRV: Double = 45.0
    var stubbedRHR: Int = 58

    func fetchSleepHours(date: Date) async throws -> Double { stubbedSleepHours }
    func fetchHRV(date: Date) async throws -> Double { stubbedHRV }
    func fetchRestingHR(date: Date) async throws -> Int { stubbedRHR }
}
```

This requires defining `HealthKitServiceProtocol` so production code can accept either real or fake. Use protocols for any service that does network or device I/O.

## Test Naming

`test_<UnitUnderTest>_<Scenario>_<ExpectedOutcome>`

Examples:
- `test_PhenoAge_AllRequiredMarkersPresent_ReturnsCalculatedAge`
- `test_PhenoAge_MissingHsCRP_ReturnsNil`
- `test_FastingService_DuringFastWindow_ReturnsFasting`
- `test_FastingService_OutsideFastWindow_ReturnsEating`
- `test_StreakCalculator_GapDay_ResetsStreak`
- `test_StreakCalculator_ConsecutiveDays_IncrementsStreak`

## Snapshot Testing

Deferred to v0.5+. Adding snapshot testing requires either:
- Custom hand-rolled image diff (expensive, error-prone).
- Adopting `swift-snapshot-testing` SPM package (requires architecture decision record).

For v1, use `#Preview` macros with seeded data and visually verify on simulator.

## CI Integration

GitHub Actions runs `.github/workflows/ios-ci.yml` on every pull request to
`main`, every push to `main` or a `claude/**` branch, and manual dispatch.
The job runs on the `xcode-27` image (the `macos-26` image has no Xcode 27),
selects `/Applications/Xcode_27.2.app` (the image's default is 27.1), and
tests against the iPhone 18 Pro / iOS 27.2 simulator. That image has no
iPhone 17 Pro. Xcode Cloud must also build with Xcode 27.1 or later
(App Store Connect > Xcode Cloud > the workflow's Environment) for TestFlight
builds to fill the Duo's inner display. The `xcodeVersion` in project.yml
only stamps the generated project; it does not pick the toolchain. It runs schema parity, asset validation,
the full unit suite, code coverage, and the repository's zero-warning policy.
The `.xcresult` bundle and complete build log are retained for 14 days.

Date-sensitive tests inject their calendar/timezone explicitly. Tests must not
depend on the developer Mac or hosted simulator's `TimeZone.current` value.

TestFlight delivery remains in Xcode Cloud because it owns the Apple signing
configuration. Protect `main` with the `Build and test` status check so Xcode
Cloud only sees commits that passed GitHub CI before merge.

The local pre-push hook runs the same core checks before code leaves a Mac.

Install once per clone:

```sh
sh scripts/install_git_hooks.sh
```

`scripts/pre_push_test_gate.sh` then runs on every `git push`: schema-parity
guard, asset guard, the unit and UI smoke suites, and a zero-warning check.
Like CI, it exempts only Xcode's `appintentsmetadataprocessor` diagnostic
`Metadata extraction skipped. No AppIntents.framework dependency found.`
for test bundles. A red suite or any other build warning blocks the push.

- Bypass once (use sparingly): `git push --no-verify`
- Fast push, parity guards only: `SKIP_TESTS=1 git push`
- Override the simulator: `TEST_SIM='platform=iOS Simulator,name=iPhone 17 Pro' git push`

If a self-hosted macOS runner with the matching Xcode becomes available, the
same `xcodebuild ... test` invocation can move into a GitHub Actions job
verbatim; until then the pre-push hook is the source of truth.

## Manual Test Checklist (per milestone)

In addition to automated tests, run these manually before closing each milestone:

- M1: Boot phone simulator, boot watch simulator, modify on phone, see change on watch.
- M2: Start fast, see Live Activity. Tap watch to log water, see phone update.
- M3: Start lift workout from watch, log 5 sets, end workout, see in Apple Health.
- M4: Run Pomodoro on watch, hear haptic at break.
- M5: Drop sample DOD PDF, parse, see 25 markers extracted.
- M6: Wait until Sunday simulated time, see weekly review notification.
- M6.5: Cycle through all 8 character states by manipulating data, verify each PNG renders.
- M7: Run 7-day simulator test, verify zero crashes.

## Test Independence

- Every test creates a fresh InMemoryContainer.
- Tests must not depend on order.
- Tests must not depend on external state (filesystem, network, current time without `Date(timeIntervalSinceReferenceDate:)`).
- Time-dependent tests inject a `() -> Date` clock function.
