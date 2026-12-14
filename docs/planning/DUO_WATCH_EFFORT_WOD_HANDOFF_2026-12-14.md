# iPhone Duo support, Watch effort tracking, better workout of the day

Date: 2026-12-14. Base: 1186006 on main. Checkout: /Users/phantom/Developer/optimization-app.

## Request

User: "optimization needs to work on iPhone duo since I have that now and make sure that it works on my apple watch, its almost there but I need it to track my effort better from the watch data to help track my growth/gym/hydration. Also the workout of the days can be better."

## Context found at start

- iPhone Duo is Apple's first foldable (announced September 2026, on sale October 23): 5.4-inch outer display, 7.6-inch inner display, iOS 27. Apple's guidance: build for size classes, not devices; the outer display is compact width like other iPhones; the inner display is regular in both dimensions; folding resizes the running app (no relaunch); apps locked to portrait still get size-class changes; iOS 27 SDK apps fill most of the inner display, iOS 27.1 SDK apps go edge to edge; avoid `UIScreen.main`; standard containers (NavigationSplitView, TabView) adapt; when partially folded, custom views must avoid the fold region; first iPhone with multiple windows (inner display only). Sources: developer.apple.com "Preparing your app for iPhone Duo", HIG "Designing for iPhone Duo", Tech Talks 111461/111463/111464/111466.
- Toolchain: Xcode 27.2 (iOS 27.2 SDK) replaced Xcode 26.6 on this Mac, and its license is not accepted, so `xcodebuild`/`simctl` refuse to run. Simulator device types on disk are still the Xcode 26 set (no iPhone Duo). The user must run `sudo xcodebuild -license accept` (admin password); then first-launch components and an iOS 27 simulator runtime are needed for an iPhone Duo simulator. Notified the user 2026-12-14.
- GitHub CI pins Xcode 26.4.1 (iOS 26 SDK) on macos-26 and runs only on pushes and pull requests to main; there is no `gh` CLI here. Code must keep compiling with the iOS 26 SDK unless CI moves to Xcode 27; iOS 27-only APIs need SDK guards.
- App: iPhone-only (`TARGETED_DEVICE_FAMILY` 1), portrait and upside-down only, deployment iOS 18 / watchOS 11.

## Status

In progress. Understanding done (7-agent audit, results in the session scratchpad `understand-named.json`); design below; implementation on branch `claude/duo-watch-effort-wod`.

### Stage 1, effort data core (agent)

- Changed: `WorkoutEffortRecord` (Models/WorkoutEffortRecord.swift) with its raw-value kinds in Models/WorkoutEffortKinds.swift (Foundation only, so complications and the pure engine share them); SchemaV14 = SchemaV13.models + [WorkoutEffortRecord], lightweight V13 -> V14 stage, `AppSchema.current = SchemaV14`. Pure engine Modules/Training/TrainingLoad.swift (max HR, resting HR median, HRR zones with a 120 s gap cap, effort resolution and basis, load, daily loads, acute/chronic summary with spike/detraining/heavyYesterday, duplicate grouping, coach and UI text). Modules/Training/WorkoutEffortService.swift (@MainActor; record, recordHealthImport, setUserEffort, reconcile, liveRecords with read-time duplicate collapse, dailyLoads, summary(asOf:includeToday:), heartRateProfile, resolveDateOfBirth, needsHealthEnrichment); compiles in the watch target. HealthKitService: workoutEffortScore in share and read sets, estimatedWorkoutEffortScore in the read set; protocol methods heartRateSummary(in:), workoutStatistics(for:), effortScores(for:), saveEffortScore(_:relatedTo:), fetchDateOfBirth() with defaults in the extension and live implementations (HKStatisticsQueryDescriptor, HKSampleQueryDescriptor, predicateForWorkoutEffortSamplesRelated, relateWorkoutEffortSample). WorkoutImportService: ImportedWorkout carries effort fields; `importHealthKitWorkouts(_:healthKit:)` enriches each HKWorkout (skipped when its record is complete) and both callers (HealthKitSyncService.sync, HealthKitObserverService) use it; every import writes or refreshes an effort record; own-watch-app workouts no longer create a WorkoutEvent; reconcile runs after each import batch. RecoveryGate: optional `trainingLoad` input (default nil keeps old behavior); downgrade when heavy yesterday and HRV more than 3% below baseline, or ratio > 1.5, checked after every existing rule; a "Training load" component appears when a load flag fires. JSON backup exports and restores `workoutEffortRecords` (older backups without the key restore and leave current records alone).
- Tests: new TrainingLoadTests, WorkoutEffortServiceTests; extended ReleasedStoreMigrationTests (V13 store upgrades with data intact and an empty effort table; a record saved after upgrade survives reopen), WorkoutImportServiceTests (the double-credit test is now `test_ownWatchWorkoutWritesEffortRecordButNoSecondWorkoutEvent`; effort-record, refresh, watch enrichment, reconcile and overlap tests), RecoveryGateTests (load rule), JSONExportImportTests (effort backup), HealthKitServiceTests (fake effort surface, protocol defaults). FakeHealthKitService and FailingHealthKitService implement the new protocol methods.
- Verified: typecheck.py, all six targets 0 errors and 0 warnings (Xcode 27.2, iOS/watchOS 27.2 simulator SDKs); macOS harness for TrainingLoad (81 checks pass, scratchpad stage1-effort-core); scripts/check_schema_parity.sh passes; xcodegen diff adds only the new files. XCTest not run here (CI).
- Deviations: "HRV below baseline" uses the HRV component's 3% deadband so the card and the verdict agree. Ratio is nil when chronic is below one average session (equivalently fewer than 4 sessions in 28 days). "Heavy yesterday" compares with training days in the chronic window excluding yesterday and needs at least 3 of them. Max HR ignores readings above 230 bpm.
- Open: no caller passes `trainingLoad` to RecoveryGate yet and no phone or watch session writes an effort record yet (stages 2 and 3). No CloudKit-import hook runs `reconcile` (reads collapse duplicates meanwhile). A phone log plus Apple's Workout app still creates two WorkoutEvents (effort records dedupe). The watch never requests HealthKit authorization (stage 2).

## Audit highlights (2026-12-14)

- Duo: no view reads a size class; every screen is one full-width column; Journey's heatmap (475 pt) overflows every portrait iPhone; legacy `.tabItem` TabView; lift live metrics stop on any disappear and never restart; lift resume stacks duplicate Live Activities; Today pushes TrainingHubView, which owns a nested NavigationStack.
- Watch: no HealthKit authorization request on the watch; "avgHR" is the last sample; kcal/max HR/zones dropped for lift, swim and basketball; lift sets are hard-coded 135 x 5 with no RIR; still offers retired "Lift A"/"My Workout"; leaving a workout view orphans the HKWorkoutSession; no workout recovery; watch seeds the default schedule unconditionally; complications store also mirrors CloudKit; hydration complication never reloads.
- Phone pipeline: imported HKWorkouts keep only UUID and times; no effort score, zones, TRIMP or load anywhere; same workout counted twice when HealthKit beats CloudKit; hydration target is a weekday table; water never reaches Health; HRV is "latest of day" SDNN labeled RMSSD.
- Workout of the day: AI context has no exercise history, schedule, weekday or time budget; output saved unvalidated and a parse failure becomes "Rest"; recovery/Achilles not enforced; no progression; no-key path is a walking timer; plan hidden in a collapsed group on Today.
- Toolchain: all five targets already type-check with Xcode 27.2 / Swift 6.4.2 with 0 errors and 0 warnings. GitHub's `xcode-27` runner image has Xcode_27.2 and an "iPhone Duo" simulator (iOS 27.1/27.2); its iPhones are 17, 17e, 18 Pro, 18 Pro Max, Air (no 17 Pro).

## Design

### Verification while Xcode's license is not accepted

- Type-check every touched target: `python3 /private/tmp/claude-501/s/357426677076/scratchpad/typecheck.py [Target ...]` (Xcode 27.2's swiftc called directly with the iOS/watchOS 27.2 simulator SDKs, Swift 6 mode, DEBUG; derives sources from the generated project). Required: 0 errors and 0 warnings (warnings are errors in this project).
- Pure logic: also compile it for macOS with `/Library/Developer/CommandLineTools/usr/bin/swiftc` and a small harness in the scratchpad, and run it.
- Unit and UI tests are written as XCTest in the repo; they run in GitHub CI (moved to the `xcode-27` image) on the branch.
- After adding or removing Swift files run `xcodegen generate`; the pbxproj diff must only add/remove those files.

### Data: SchemaV14 adds one model, changes none

- New `WorkoutEffortRecord` (Models/WorkoutEffortRecord.swift); `SchemaV14 = SchemaV13.models + [WorkoutEffortRecord]`; lightweight V13 -> V14 stage; `AppSchema.current = SchemaV14`. No existing @Model class changes, so nothing needs freezing (the freeze rule still applies to any later edit).
- Fields (all defaulted or optional, no unique constraints, CloudKit-safe): `id: UUID`, `startDate`, `endDate`, `activityRaw` (lift, basketball, swim, custom, cardio, other), `title`, `originRaw` (phone, watch, healthImport), `sessionRef: String?` (LiftSession.sessionID or WorkoutEvent.sourceID string), `hkWorkoutUUID: String?`, `durationSeconds`, `activeKcal: Double?`, `avgHR: Double?`, `maxHR: Double?`, `zoneSecondsCSV` (5 values), `userEffort: Double?` (1-10, Apple effort scale), `estimatedEffort: Double?` (Apple's estimate), `load: Double` (computed), `loadBasisRaw` (userEffort, appleEffort, heartRate, default), `supersededAt: Date?`, `createdAt`.
- Dedupe: one live record per `hkWorkoutUUID`; otherwise per activity with start within 2 minutes. Prefer the record with user effort, then watch origin; supersede (never delete) the rest.
- JSON backup exports/imports the records. Released-store tests: a V13 store upgrades to V14 with data intact and the new table empty; current store reopens.

### Effort and training load (pure, Modules/Training/TrainingLoad.swift)

- Max HR: highest HR in the last 120 days of records if it exceeds the age-predicted value (Tanaka 208 - 0.7 x age from HealthKit date of birth); else age-predicted; default 185. Resting HR: median of the last 7 DailyLog values, default 60.
- Zones by % heart-rate reserve: Z1 < 60, Z2 60-70, Z3 70-80, Z4 80-90, Z5 >= 90.
- Session effort (1-10): user rating; else Apple's estimated effort; else from average %HRR (1 + 9 x clamp((hrr - 0.40) / 0.50)); else activity default (lift 6, basketball 7, swim 6, custom 5, cardio 5). Load = effort x minutes (session-RPE units).
- Daily load; acute = 7-day sum; chronic = 28-day sum / 4; ratio = acute / chronic (nil when chronic < 1 session's worth). Flags: spike (ratio > 1.5), detraining (< 0.8), heavy yesterday (yesterday > 1.5 x 28-day average training day).
- RecoveryGate gains one downgrade rule: heavy yesterday and HRV below baseline, or ratio > 1.5. Existing thresholds and tests stay.

### Capture

- Watch (LiveWorkoutSessionService): request HealthKit authorization on the watch (share: workout, active energy, distances, workoutEffortScore; read: heart rate, active energy, distances, resting HR, workoutEffortScore, estimatedWorkoutEffortScore); show a "Health access needed" state instead of silent `try?`. Real avg/max HR from builder statistics, kcal, time-in-zone accumulated from live HR updates, correct end sequence returning the HKWorkout; refuse or cleanly end an existing session before starting another; hide back during a session with End/Discard; handle .ended/.stopped; workout recovery via `WKApplicationDelegateAdaptor.handleActiveWorkoutRecovery`. After End: a 1-10 effort screen (Digital Crown, Skip allowed) that saves a `workoutEffortScore` sample related to the HKWorkout (`relateWorkoutEffortSample`) and the WorkoutEffortRecord; typed session gets the real averages (basketball maxHR and zone minutes, custom kcal); WorkoutEvent.hkWorkoutUUID set.
- Watch lift: real set entry (weight and reps via Digital Crown, RIR 0-5 picker) prefilled from LiftService.suggestedSet; edit/undo last set; exercise add from recent names. Train page: Today's plan (PrescribedWorkout) first, then New workout, Repeat recent (LiftService.recentWorkouts), Basketball, Swim, custom templates. No "Lift A"/"My Workout".
- Phone sessions (lift, swim, basketball, custom): at end, HR average/max and zone seconds from HealthKit samples in the session window, measured kcal (else the existing MET estimate, flagged as estimate), optional 1-10 effort picker in the end flow; writes the WorkoutEffortRecord. Live metrics restart on reappear; no duplicate Live Activity on resume.
- Imports (WorkoutImportService): for every imported HKWorkout, write a WorkoutEffortRecord with duration, kcal, avg/max HR, zones and Apple effort scores (user and estimated). Own-watch-app workouts do not create a second WorkoutEvent; their effort record dedupes against the watch's by UUID. Reconcile duplicates after imports and CloudKit imports. Update WorkoutImportServiceTests accordingly.

### Where effort is used

- Train: This week card shows load, ratio flag and per-session effort; session rows show avg/max HR, zones bar and effort.
- Growth (InBody Coach): training-load trend next to body composition; guidance notes when watch-recorded strength sessions have no logged sets.
- Hydration: target = max(weekday-table target, rest minimum + training adjustment), adjustment = recorded minutes x rate (effort <= 3: 0.2 oz/min, 4-6: 0.35, >= 7: 0.5), capped at 48 oz. Only raises targets, and past days without records are unchanged (streak history stable). Watch/phone totals: reconcile DailyLog.waterOz with the day's HydrationEntry sum so cross-device overwrites cannot lose ounces; dedupe after CloudKit imports; reload the hydration complication after logging.
- Coach context and workout of the day: yesterday's load, ratio, last sessions' effort.

### Workout of the day

- `MuscleGroup` enum and token-based classifier (fixes the substring bug), shared by planners, history and HypertrophyRules.
- `ProgressionEngine` (pure): double progression per exercise from history (case-insensitive names): all planned sets at the top of the rep range at or below target RIR -> +5 lb lower body, +2.5 lb upper/forearms; missed reps -> hold; declining or recovery downgrade -> hold or -5%. Used by LiftService.suggestedSet ("Progression" source) and both planners.
- `LocalWorkoutPlanner` (pure, deterministic): inputs are date, today's scheduled training block, recovery verdict, training load flags, time budget, muscle-group recency and weekly sets from lift history, InBody focus priorities (thighs, calves, forearms), restrictions (Achilles), the user's exercise vocabulary plus a small built-in catalog per muscle group. Output: lift plan (exercises with sets, rep range, RIR, load from ProgressionEngine, rest), or active recovery / rest, with estimated minutes and 2-4 "why today" reasons. Persisted as a PrescribedWorkout (`modelUsed = "local-rules"`) whose template SuggestedLiftPlan accepts (extend it to accept repsMin/repsMax, muscleGroup and reasons while staying compatible with existing rows).
- `PrescriptionGuard` applied to AI and local plans: rest verdict forces rest; downgrade scales sets and loads by 0.7 and adds 1 RIR; Achilles restriction or pain >= 5 removes jumping/running/plyometric/calf-raise-to-failure work and substitutes seated or isometric options.
- CoachService: no API key -> local plan; AI failure, malformed or truncated JSON -> local plan with a "Coach offline, built from your history" note (never a silent Rest); validate the AI lift template before saving; add a recent-training block (14 days of sessions with top sets, RIR, muscle recency), weekday, scheduled block, time budget and load to the context; raise prescription max tokens to 2000; normalize exercise names to history spelling in `startSession(template:)`; regenerate a still-suggested plan when recovery data or the time budget changes; fix the Sunday weekly-program week.
- UI: Today's hero (DailyWorkoutCard) shows today's plan with title, minutes, reasons and one-tap Start; "Short on time" keeps the timer; duration picker 10/20/30/45/60 stored in profile metadata. PrescribedWorkoutCard gets Refresh for suggested plans and shows non-lift details. Train's second tile becomes "Next in rotation" (least recently trained routine).

### iPhone Duo

- Build with the iOS 27.2 SDK (CI on the `xcode-27` image; Xcode Cloud must use Xcode 27.1 or later, which only the user can set in App Store Connect).
- Size-class driven, identity-preserving layouts (AnyLayout swaps, never if/else view trees around stateful views): shared `AdaptiveColumns` and readable-width helpers; RootView on the iOS 18 Tab API with `.tabViewStyle(.sidebarAdaptable)` keeping the same five tabs; Today two columns in regular width; Train and Dojo adaptive grids; readable widths for InBody, Nutrition, Hydration, Fasting, Lift; sheets use `.presentationSizing(.form)`; charts get aspect-ratio heights in regular width; Journey heatmap sized to width; log toast width capped; no nested NavigationStack from Today; confirmationDialog cancel role fix; InBody focus loads once.
- No iOS 27.1-only hinge or reserved-region APIs in this pass (layout must not depend on hinge per Apple); single scene stays.

### Out of scope (follow-ups)

- Auto-starting the watch workout from a phone-logged session (startWatchApp/mirroring) and the phone/watch HK-workout ownership protocol it needs.
- Cleaning existing bad data in the user's store (watch 135 x 5 sets, duplicate WorkoutEvents from before this change); the app will not delete user data on its own.

## Results

(none yet)

## Device-only checks

- iPhone Duo: folded and unfolded, every tab; fold while a sheet is open; partially folded (tabletop) on Train and InBody.
- Apple Watch: start and end a strength workout and a custom activity; effort and heart-rate data reach the phone; hydration and growth views reflect it.
