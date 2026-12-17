import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
import SwiftData
import os
import UserNotifications

@main
struct PersonalOptimizationApp: App {
    /// True when the process is hosted by the XCTest runner. Set so app launch
    /// can skip CloudKit, HealthKit, BG-task registration, and watch bridge
    /// initialization. Those modules touch system-services that fail or stall
    /// under XCTest, and the unit tests stub their dependencies directly anyway.
    private static let isRunningTests: Bool =
        ProcessInfo.processInfo.arguments.contains("--unit-testing")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
    private static let isUITesting: Bool =
        ProcessInfo.processInfo.arguments.contains("--ui-testing")

    let container: ModelContainer

    /// Which rung the persistent store opened on. Drives both the launch
    /// side-effect gating below and the RootView banner / recovery screen.
    let persistenceMode: PersistenceMode
    let persistenceDiagnostics: String

    init() {
        // Dojo theme chrome (rounded heavy nav titles). Pure appearance, safe
        // under tests; installed before any window exists.
        Theme.installAppearance()

        // Tests build their own services against an in-memory container and
        // must not touch CloudKit/HealthKit/BG tasks/the watch bridge.
        if PersonalOptimizationApp.isRunningTests || PersonalOptimizationApp.isUITesting {
            container = PersistenceBootstrap.inMemory()
            persistenceMode = .full
            persistenceDiagnostics = ""
            if PersonalOptimizationApp.isUITesting {
                // UIKit animations off for UI tests: every XCUITest query waits for
                // the app to go idle and then snapshots its accessibility tree, and
                // on a slow CI simulator (the iPhone Duo's large inner display most
                // of all) pushes, sheets and keyboard slides stretched those waits
                // until queries timed out.
                #if canImport(UIKit)
                UIView.setAnimationsEnabled(false)
                #endif
                // No UI test reads the app's console. On a slow CI simulator those
                // writes blocked the main thread (a spindump from a query that timed
                // out on the iPhone Duo spent 40% of its samples in writev, under
                // the accessibility calls XCTest was making), so UI tests send the
                // console to /dev/null.
                let devNull = open("/dev/null", O_WRONLY)
                if devNull >= 0 {
                    _ = dup2(devNull, STDOUT_FILENO)
                    _ = dup2(devNull, STDERR_FILENO)
                    _ = close(devNull)
                }
                WorkoutPresenceService.shared.end()
                let profile = UserProfile(name: "UI Test")
                profile.onboardingCompleted = !ProcessInfo.processInfo.arguments.contains("--ui-testing-onboarding")
                profile.mascotEnabled = ProcessInfo.processInfo.arguments.contains("--ui-testing-mascot")
                // Body info set so the one-time Today prompt (dob sentinel)
                // stays out of smoke-test screenshots.
                profile.dob = Calendar.current.date(from: DateComponents(year: 1995, month: 1, day: 1)) ?? .distantPast
                container.mainContext.insert(profile)
                if ProcessInfo.processInfo.arguments.contains("--ui-testing-repeat-meals") {
                    do {
                        let service = NutritionService(modelContext: container.mainContext, calendar: .current)
                        let food = try service.createFood(name: "Test oats", servingSize: 40, servingUnit: "g",
                            macros: MacroTotals(calories: 150, protein: 5, carbs: 27, fat: 3))
                        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
                        let entry = try service.logEntry(food: food, servings: 2, meal: .breakfast, at: yesterday)
                        try service.saveMeal(name: "Usual breakfast", entries: [entry])
                        try service.setTargets(NutritionTargetValues(calories: 2000, proteinGrams: 150,
                            carbsGrams: 200, fatGrams: 65))
                    } catch { Logger.app.error("Repeat-meal UI fixture failed: \(error.localizedDescription)") }
                }
                if ProcessInfo.processInfo.arguments.contains("--ui-testing-barcode-food") {
                    // A cached database hit: scanning its barcode logs without the network.
                    let granola = FoodItem(name: "Test granola", brand: "Acme", barcode: "4901234567894",
                                           source: .openFoodFacts, externalID: "4901234567894",
                                           servingSize: 45, servingUnit: "g", servingsPerContainer: 10,
                                           calories: 200, protein: 6, carbs: 30, fat: 7)
                    container.mainContext.insert(granola)
                }
                if ProcessInfo.processInfo.arguments.contains("--ui-testing-seeded-schedule") {
                    // The bundled default week, so editing time anchors offers a re-apply.
                    do { try ScheduleSeed.seedIfNeeded(modelContext: container.mainContext) }
                    catch { Logger.app.error("Schedule UI fixture failed: \(error.localizedDescription)") }
                }
                if ProcessInfo.processInfo.arguments.contains("--ui-testing-suggested-lift") {
                    let plan = #"{"exercises":[{"name":"Goblet squat","sets":3,"reps":10,"weightLbs":40,"restSec":90,"rir":2},{"name":"Seated calf raise","sets":3,"reps":12}]}"#
                    let suggestion = PrescribedWorkout(generatedAt: Date(), forDate: Calendar.current.startOfDay(for: Date()),
                                                       workoutType: .liftA, template: plan, rationale: "UI test plan")
                    suggestion.creativeTitle = "Leg focus"
                    container.mainContext.insert(suggestion)
                }
                try? container.mainContext.save()
            }
            return
        }

        // Open the store behind the non-destructive recovery ladder. This
        // replaces the previous `fatalError` on store-open failure: a migration,
        // CloudKit, corruption, or App Group entitlement failure now degrades to
        // a local-only or recovery launch instead of crashing.
        let bootstrap = PersistenceBootstrap.makeAppContainer()
        container = bootstrap.container
        persistenceMode = bootstrap.mode
        persistenceDiagnostics = bootstrap.diagnostics

        // Run the full launch sequence only against a durable store. In recovery
        // mode the store is a throwaway in-memory one; seeding, HealthKit sync,
        // and CloudKit/observer wiring would write into it and mask the failure,
        // so skip them and let RootView present the recovery screen.
        guard bootstrap.mode.isDurable else {
            Logger.app.fault("Launching in recovery mode; skipping seed, HealthKit, notifications, and watch-bridge wiring.")
            return
        }

        PersonalOptimizationApp.runLaunchSequence(container: bootstrap.container)
    }

    /// Side effects that previously lived in the container-init closure. Kept
    /// verbatim and in the same order; now invoked only when the store is
    /// durable. Runs on the main actor (App init is main-actor isolated).
    @MainActor
    private static func runLaunchSequence(container: ModelContainer) {
        // M4.2 T0a: Gate the bundled-schedule seed. New users (no profile yet,
        // or onboardingCompleted == false) should NOT get Clay's bundled
        // default_schedule.json (onboarding picks their schedule). Existing
        // users (onboardingCompleted == true) on a fresh device wait for
        // CloudKit to sync their data; seedIfNeeded is a stop-gap only if the
        // sync hasn't populated their schedule.
        Task { @MainActor in
            let context = container.mainContext
            let profile = context.fetchFirstOrNil(FetchDescriptor<UserProfile>())
            let shouldSeed = ScheduleSeedGate.shouldSeed(
                storeIsDurable: true,
                onboardingCompleted: profile?.onboardingCompleted ?? false,
                quickProfileCompleted: profile?.metadata("quickProfile.completed", as: Bool.self) == true,
                requiresCloudImport: false,
                cloudImportCompleted: false
            )
            if shouldSeed {
                do {
                    try ScheduleSeed.seedIfNeeded(modelContext: context)
                } catch {
                    Logger.schedule.error("Seed failed: \(error.localizedDescription, privacy: .public)")
                }
            } else {
                Logger.schedule.info("Skipping auto-seed: new install awaits onboarding choice")
            }
            // One-shot dedupe to repair any DailyLog rows accidentally created
            // with inconsistent timezone keys before DailyLogStore landed.
            // UserDefaults-gated, no-op on subsequent launches.
            DailyLogDedupeOnce.runIfNeeded(modelContext: context)
            // The phone and the watch can each create today's DailyLog row
            // before CloudKit shows them the other's, and both add water to
            // it: after every CloudKit import, merge duplicate rows and
            // reconcile recent water totals with their entries. No events
            // fire without CloudKit, so this is inert in local-only mode.
            HydrationSyncRepair.observeImports(container: container)
            // One-shot label migration: seeded "Lift B" blocks become
            // "My Workout" to match the renamed Training slot.
            LiftBRenameOnce.runIfNeeded(modelContext: context)

            // Forgiveness from day one (build sheet Gap 2): refresh the monthly
            // freeze pool on month rollover, then auto-spend one freeze to
            // protect the protocol streak if yesterday would otherwise have
            // broken it. Honest mercy: records a FreezeApplication, never a fake
            // completion, and only fires when it actually saves a live chain.
            let targets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz.followingSchedule(modelContext: context)  // MARK: try? justified - bundled resource; nil falls back to the 64oz floor inside ProtocolRules.
            let streaks = StreakService(modelContext: context, hydrationTargets: targets)
            do {
                try streaks.resetMonthlyFreezes()
                if try streaks.autoApplyGraceIfNeeded() != nil {
                    AutoGraceLog.record()
                    NotificationCenter.default.post(name: .userStateChanged, object: nil)
                }
            } catch {
                Logger.app.error("Auto-grace / monthly reset failed: \(error.localizedDescription, privacy: .public)")
            }

            // M4.2 one-shot keychain migration (legacy device-only key -> synced
            // so it survives uninstall). Gated on the user's CURRENT preference,
            // so it can never silently revert a device-only opt-out. Idempotent.
            KeychainService.shared.migrateApiKeyToICloudSyncedIfDesired(profile?.apiKeyICloudSync ?? true)
        }
        DevSecretsBootstrap.bootstrapIfNeeded()
        FirstLaunchTracker.shared.recordIfNeeded()
        ArchiveBackgroundScheduler.registerHandler(modelContainer: container)
        // Audit perf: the rollup walks up to 31 days of history (3 unbounded
        // fetches + a CloudKit write). Deferring it a few seconds keeps the
        // cold-launch render path clear; BG-task scheduling still covers the
        // overnight case.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))  // MARK: try? justified - cancellation just skips the deferred rollup this launch.
            ArchiveBackgroundScheduler.runRollupNow(modelContainer: container)
        }
        // M4.2: pull today's HealthKit data into DailyLog on launch. No-op when
        // HK isn't authorized; each fetch returns nil silently.
        Task { @MainActor in
            let service = HealthKitSyncService(modelContext: container.mainContext)
            _ = await service.syncToday()
        }
        // Wire the notification action handler + register categories so the
        // hydration quick-action buttons (8 / 16 / 24 / 32 oz, Skip) actually
        // surface on the lock screen and route taps into HydrationService
        // instead of silently dismissing.
        NotificationActionHandler.shared.attach(modelContainer: container)
        Task { @MainActor in
            do {
                // A first launch starts with the user's profile, not a system
                // prompt. Settings requests access when the user chooses it.
                let settings = await UNUserNotificationCenter.current().notificationSettings()
                guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
                _ = try await NotificationService.shared.register()
                // W1/W4: actually schedule the learning reminders. The installer
                // previously had zero call sites, so learning reminders never
                // fired. Stable per-behavior-per-day ids make this idempotent
                // across launches.
                await PersonalOptimizationApp.runLearningReminderInstall(container: container)
            } catch {
                Logger.app.warning("Notification register failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        // Activate phone↔watch bridge so the watch can push session events back
        // in real time. Cheap: the WC session activates async and is a no-op on
        // devices without a paired Watch.
        WatchConnectivityService.shared.activateIfPossible()
        // Consume the WC event stream. Each event fans out into a
        // `userStateChanged` notification (mascot + UI rederive). Workout events
        // also kick a HealthKit sync so today's DailyLog reflects what the watch
        // just finished.
        Task { @MainActor in
            for await event in WatchConnectivityService.shared.lastEventStream {
                WorkoutPresenceService.shared.handle(event)
                NotificationCenter.default.post(name: .userStateChanged, object: event)
                switch event.kind {
                case .workoutStarted, .workoutEnded:
                    await HealthKitSyncService(modelContext: container.mainContext).refreshToday()
                case .waterLogged:
                    // The watch's drink arrives as its own HydrationEntry row
                    // by CloudKit. Reconcile today's total with the entries
                    // already here so a counter overwritten by the other
                    // device cannot hide ounces; the import repair below
                    // runs again when the watch's rows land.
                    do {
                        if try HydrationService.forUser(modelContext: container.mainContext).reconcileRecentDays() {
                            NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
                        }
                    } catch {
                        Logger.app.error("Water reconcile after watch log failed: \(error.localizedDescription, privacy: .public)")
                    }
                default:
                    break
                }
            }
        }
        // Wire HealthKit observer queries + background delivery so late-arriving
        // samples (Garmin, Strava, Withings) retroactively update past DailyLogs
        // and recompute streaks/character state.
        Task { @MainActor in
            await HealthKitObserverService.shared.startObserving(modelContainer: container)
        }
        // Subscribe to dailyLogsRecomputed so late-arriving samples refresh
        // persistent StreakCounter rows. CharacterStateService already
        // subscribes for its own state; this covers the rollup that doesn't have
        // an in-memory observable surface.
        ReactiveRecomputeService.shared.start(modelContainer: container)
    }

    /// W1/W4: schedule the next 7 days of learning reminders. Previously the
    /// installer had zero call sites, so learning reminders never fired. Stable
    /// notification ids make this idempotent across launches; history-based
    /// suppression cuts a redundant same-day nudge.
    @MainActor
    private static func runLearningReminderInstall(container: ModelContainer) async {
        do {
            let scheduleFile = try ScheduleSeed.loadDefaultScheduleFile()
            let context = container.mainContext
            let timezone = UserCalendar.timezone(modelContext: context)
            let history = context.fetchOrEmpty(FetchDescriptor<CompletionHistory>())
            _ = try await LearningReminderInstaller.scheduleNext7Days(
                notification: NotificationService.shared,
                scheduleFile: scheduleFile,
                asOf: Date(),
                timezone: timezone,
                history: history
            )
        } catch {
            Logger.app.warning("Learning reminder install failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(persistenceMode: persistenceMode, persistenceDiagnostics: persistenceDiagnostics)
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, newPhase in
            // Refresh today's HealthKit aggregates (Move kcal, exercise
            // minutes, steps) every time the app comes to the foreground, so
            // the Move bar matches Apple Fitness without a pull-to-refresh.
            guard newPhase == .active,
                  persistenceMode.isDurable,
                  !PersonalOptimizationApp.isRunningTests,
                  !PersonalOptimizationApp.isUITesting else { return }
            Task { @MainActor in
                await HealthKitSyncService(modelContext: container.mainContext).refreshToday()
            }
        }
    }
}
