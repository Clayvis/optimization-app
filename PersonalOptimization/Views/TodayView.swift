import SwiftUI
import SwiftData
import WidgetKit
import HealthKit
import UIKit
import os

struct TodayView: View {
    @Environment(\.modelContext) var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [UserProfile]
    /// The one DailyLog with the latest Health sync stamp. History is kept
    /// forever, so the query is bounded to that single row instead of
    /// loading every log to take a max.
    @Query var latestSyncedLogs: [DailyLog]
    /// Setting nutrition targets is the opt-in signal for meal tracking. Once
    /// they exist, protein and calories remaining lead Today so they are
    /// visible without scrolling (nutrition spec success criterion); until
    /// then the daily workout card keeps the top.
    @Query(sort: [SortDescriptor(\NutritionTargets.effectiveFrom, order: .reverse)])
    private var nutritionTargets: [NutritionTargets]
    /// The newest unresolved Health write failure, if any.
    @Query var unresolvedWriteFailures: [HealthKitWriteFailure]
    /// One row per streak domain; refreshed by SwiftData when the counters
    /// are recomputed after a log, instead of a fetch on every render.
    @Query var streakCounters: [StreakCounter]
    @State var now: Date = Date()
    @State private var characterService = CharacterStateService.shared
    @State var logFeedback = LogFeedbackCenter.shared
    @State var hkSyncService: HealthKitSyncService?
    @State var showingProtocolDetail = false
    @State var quoteService = DailyQuoteService()
    @State var dailyQuote: DailyQuote?
    /// What the insights stack loaded for its cards that show nothing until a
    /// value exists (surprise, readiness), kept with the day it was
    /// loaded for. Only the current day's values are drawn, so state that
    /// outlived a collapsed section or an overnight suspension is never shown
    /// (or the surprise marked seen) on a later day.
    @State var insightsContent: DayScoped<TodayInsightsContent>?
    @State private var pendingCelebration: MilestoneUnlock?
    /// A milestone that unlocked while another sheet was up. SwiftUI shows
    /// one sheet at a time and drops the second, so it waits here and is
    /// presented once that sheet closes (or on the next minute tick).
    @State private var deferredCelebration: MilestoneUnlock?
    @State var showingMemorySheet = false
    @AppStorage("today.insightsExpanded") var insightsExpanded = false
    @AppStorage("today.planExpanded") var planExpanded = false
    @State var healthExpanded = false
    @State var healthKitAuthorization: HKAuthorizationStatus?
    @State var showingBodyInfoSheet = false
    /// Suggestion opened from the card inside the List; see PrescribedWorkoutCard.onOpenWorkout.
    @State var openedSuggestion: PrescribedWorkout?
    /// Full persona questionnaire opened from the weekly question card. The
    /// destination lives on the scroll view, which stays on screen when the
    /// card leaves the stack.
    @State var showingPersonaQuestionnaire = false

    // V11 launch-polish (Item 6): services held in @State so they survive
    // body evaluations. Pre-refactor these were computed every render
    // (ScheduleService init does a SwiftData FetchDescriptor walk;
    // DailySummaryService reads bundled hydration targets). The cost
    // multiplied across every TabView re-emission produced the "wonky" feel
    // on daily launch. Lazy-bootstrap via .task.
    @State private var scheduleService: ScheduleService?
    @State private var summaryService: DailySummaryService?
    /// Cached Gap-1 headline. The service runs 6-rule trend detection over
    /// unbounded history; computing it inside the streak strip's body made
    /// every TodayView render pay that cost. Recomputed on appear and on each
    /// confirmed log instead.
    @State var durabilityHeadline: DurabilityHeadline?

    init() {
        var latestSync = FetchDescriptor<DailyLog>(
            predicate: #Predicate<DailyLog> { $0.healthKitSyncedAt != nil },
            sortBy: [SortDescriptor(\DailyLog.healthKitSyncedAt, order: .reverse)]
        )
        latestSync.fetchLimit = 1
        _latestSyncedLogs = Query(latestSync)
        var latestFailure = FetchDescriptor<HealthKitWriteFailure>(
            predicate: #Predicate<HealthKitWriteFailure> { $0.resolved == false },
            sortBy: [SortDescriptor(\HealthKitWriteFailure.timestamp, order: .reverse)]
        )
        latestFailure.fetchLimit = 1
        _unresolvedWriteFailures = Query(latestFailure)
    }

    var profile: UserProfile? { profiles.first }

    /// Pre-bootstrap callers fall back to a transient instance so the view
    /// can render before the .task has run. Once bootstrap completes the
    /// @State copies take over and subsequent renders are free.
    var service: ScheduleService {
        scheduleService ?? ScheduleService(modelContext: modelContext)
    }

    var dailySummary: DailySummaryService {
        if let summaryService { return summaryService }
        // MARK: - try? justified because: ScheduleConfig is a bundled
        // resource; falling back to nil targets keeps DailySummaryService
        // working with its default hydration floor.
        let targets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz.followingSchedule(modelContext: modelContext)  // MARK: try? justified - best-effort decode/fetch; nil result is acceptable.
        return DailySummaryService(modelContext: modelContext, hydrationTargets: targets)
    }

    var body: some View {
        NavigationStack {
            // One card stack in both size classes. Compact width (every
            // iPhone, the iPhone Duo folded) stacks the cards in the order
            // below; regular width (the Duo unfolded) shows two columns: the
            // workout hero and the plan leading, nutrition, Health and
            // insights trailing. The same layout container holds every card
            // either way, so folding never recreates one (an open Quick add
            // sheet or a card's state survives).
            ScrollView {
                AdaptiveColumns(spacing: Theme.Space.l, columnSpacing: Theme.Space.l, leadingFraction: 0.52) {
                    // One Piece skin (owner's install only): bounty, island and Haki first.
                    if GrandLineSkin.isActive {
                        GrandLineHubCard(now: now)
                            .adaptiveColumn(.leading, order: -1)
                    }
                    // Nutrition targets are the opt-in for meal tracking: once
                    // set, protein and calories left lead the stack.
                    NutritionTodayCard(now: now)
                        .adaptiveColumn(.trailing, order: nutritionLeads ? 0 : 2)
                    DailyWorkoutCard(now: now)
                        .adaptiveColumn(.leading, order: 1)
                    WatchReadingsCard(now: now)
                        .adaptiveColumn(.trailing, order: 3)
                    healthSection
                        .adaptiveColumn(.trailing, order: 4)
                    planSection
                        .adaptiveColumn(.leading, order: 5)
                    insightsSection
                        .adaptiveColumn(.trailing, order: 6)
                    graceBannerView
                        .adaptiveColumn(.trailing, order: 7)
                }
                .padding(.horizontal, Theme.Space.l)
                .padding(.vertical, Theme.Space.s)
            }
            .readableWidth(AdaptiveLayoutMetrics.wideReadableWidth)
            .navigationTitle(weekdayTitle)
            .navigationDestination(item: $openedSuggestion) { SuggestedWorkoutDestination(prescription: $0) }
            .navigationDestination(isPresented: $showingPersonaQuestionnaire) { PersonaQuestionnaireView() }
            .dojoBackground()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        ScheduleEditorView()
                    } label: {
                        Label("Edit schedule", systemImage: "calendar.badge.plus")
                    }
                    .accessibilityLabel("Edit schedule")
                }
            }
            .onAppear {
                now = Date()
                bootstrapServices()
                refreshMascotWidget()
                refreshLapseAndMilestones()
                durabilityHeadline = DurabilityHeadlineService(modelContext: modelContext).headline(asOf: now)
                // Update an already-running daily-goal Live Activity, but do not
                // spawn one just for opening the app (startIfNeeded: false).
                Task { await refreshDailyGoalActivity(startIfNeeded: false) }
            }
            .task(id: logFeedback.token) {
                do {
                    _ = try await AchievementService(modelContext: modelContext).refreshForDisplay()
                } catch is CancellationError {
                    return
                } catch {
                    Logger.app.error("Achievement refresh failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            .onChange(of: logFeedback.token) { _, _ in
                now = Date()
                refreshReadiness()
                refreshLapseAndMilestones()
                // A real log happened: surface / refresh the daily-goal Live
                // Activity so today's shape updates on the lock screen.
                Task { await refreshDailyGoalActivity(startIfNeeded: true) }
                durabilityHeadline = DurabilityHeadlineService(modelContext: modelContext).headline(asOf: Date())
                refreshMascotWidget()
            }
            .onChange(of: characterService.currentState) { _, _ in
                refreshMascotWidget()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dailyLogsRecomputed)) { _ in
                now = Date()
                // A Health sync is how same-day readiness data arrives.
                refreshReadiness()
                refreshMascotWidget()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { now = Date() }
            }
            // `now` moves on appear, on each log, on foreground and on the
            // minute tick: each is a chance to show a deferred celebration
            // after a sheet this view does not own has closed.
            .onChange(of: now) { _, _ in presentDeferredCelebration() }
            .onChange(of: activeHealthKitError) { _, error in
                if error != nil { healthExpanded = true }
            }
            // Pull to refresh runs a full HK sync and re-derives downstream
            // state. The spinner above shows for the duration of the sync
            // via the @Observable isSyncing flag.
            .refreshable {
                guard let svc = hkSyncService else { return }
                await svc.syncToday()
                NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
            }
            // V11 launch-polish: build services once per view appearance.
            // Subsequent body evaluations read the @State copies instead of
            // re-allocating per-render.
            .task(id: "todayview.bootstrap") {
                bootstrapServices()
            }
            .task(id: scenePhase) {
                if scenePhase == .active { await refreshHealthKitAuthorization() }
            }
            // SwiftUI-native ticker. The OS pauses the task when the view
            // leaves the screen and resumes it when it returns; no manual
            // Timer lifecycle to manage and no battery cost while idle.
            .task(id: "todayview.tick") {
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(60)) }
                    catch { break }
                    now = Date()
                }
            }
            .sheet(item: $pendingCelebration) { unlock in
                MilestoneCelebrationSheet(unlock: unlock)
            }
            .sheet(isPresented: $showingMemorySheet, onDismiss: { presentDeferredCelebration() }) {
                CoachMemoryEntrySheet()
                    .presentationSizing(.form)
            }
            .sheet(isPresented: $showingBodyInfoSheet, onDismiss: { presentDeferredCelebration() }) {
                BodyInfoSheet()
                    .presentationSizing(.form)
            }
        }
    }

    private var nutritionLeads: Bool { !nutritionTargets.isEmpty }

    /// Publishes a compact, privacy-safe snapshot to the App Group. WidgetKit
    /// extensions should not open the live SwiftData store merely to
    /// draw a Home Screen tile; doing so is slower, less reliable under the
    /// extension time budget, and can race a migration. The phone owns the
    /// calculation and the widget only renders these primitive values.
    private func refreshMascotWidget() {
        guard let defaults = UserDefaults(suiteName: AppGroupContainer.identifier) else { return }

        let timezone = UserCalendar.timezone(modelContext: modelContext)
        let inputs = CharacterStateService.gatherInputs(modelContext: modelContext, timezone: timezone)
        let resolved = CharacterStateService.resolve(inputs: inputs)
        let protocolGoal = ProtocolGoalSnapshot.make(modelContext: modelContext, asOf: Date())
        let variant = profile?.dojoCompanion ?? "kohaku"

        defaults.set(resolved.state.rawValue, forKey: "mascotWidget.state")
        defaults.set(resolved.state.assetName(for: variant), forKey: "mascotWidget.assetName")
        defaults.set(resolved.reason, forKey: "mascotWidget.reason")
        defaults.set(protocolGoal.completedDomains, forKey: "mascotWidget.completedGoals")
        defaults.set(protocolGoal.totalDomains, forKey: "mascotWidget.totalGoals")
        defaults.set(protocolGoal.streak, forKey: "mascotWidget.streak")
        defaults.set(Date().timeIntervalSince1970, forKey: "mascotWidget.updatedAt")
        // One Piece skin: the widget draws the captain in this pose.
        GrandLineWidgetBridge.sync(state: resolved.state)

        WidgetCenter.shared.reloadTimelines(ofKind: "MascotHomeWidget")
    }

    /// V11 launch-polish (Item 6). Lazily allocates the ScheduleService /
    /// DailySummaryService / HealthKitSyncService instances on first view
    /// appearance. Idempotent: later calls are no-ops. ScheduleService keeps
    /// no cached rows (each call fetches), so schedule edits need no reset.
    private func bootstrapServices() {
        if scheduleService == nil {
            scheduleService = ScheduleService(modelContext: modelContext)
        }
        if summaryService == nil {
            // MARK: - try? justified because: ScheduleConfig is a bundled
            // resource; falling back to nil targets keeps DailySummaryService
            // working with its default hydration floor.
            let targets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz.followingSchedule(modelContext: modelContext)  // MARK: try? justified - best-effort decode/fetch; nil result is acceptable.
            summaryService = DailySummaryService(modelContext: modelContext, hydrationTargets: targets)
        }
        if hkSyncService == nil {
            hkSyncService = HealthKitSyncService(modelContext: modelContext)
        }
    }

    /// Walk lapse + milestone services on Today appearance. Cheap (mostly
    /// SwiftData reads) and gives the user immediate feedback when they
    /// cross a threshold or come back from a slump.
    private func refreshLapseAndMilestones() {
        _ = try? LapseDetectionService(modelContext: modelContext).recompute()  // MARK: try? justified - best-effort; failure logged inside the called function.
        let milestones = MilestoneService(modelContext: modelContext)
        _ = try? milestones.evaluate()  // MARK: try? justified - best-effort; failure logged inside the called function.
        if let next = milestones.nextPendingCelebration() {
            presentCelebration(next)
        }
    }

    /// Shows `unlock` now, or defers it while another sheet is up (a second
    /// sheet would be dropped and the celebration lost for the session).
    private func presentCelebration(_ unlock: MilestoneUnlock) {
        // One celebration at a time; the next shows after its Continue.
        guard pendingCelebration == nil else { return }
        if showingMemorySheet || showingBodyInfoSheet || showingProtocolDetail || Self.windowIsPresenting() {
            deferredCelebration = unlock
        } else {
            deferredCelebration = nil
            pendingCelebration = unlock
        }
    }

    /// Presents a celebration deferred by `presentCelebration`, if any.
    func presentDeferredCelebration() {
        guard let unlock = deferredCelebration else { return }
        presentCelebration(unlock)
    }

    /// True while any sheet or cover is up in the key window, including one
    /// a card on Today presented, which this view cannot observe directly.
    private static func windowIsPresenting() -> Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
    }

    /// Travel, sick day or an automatic streak freeze, when one applies today.
    @ViewBuilder
    private var graceBannerView: some View {
        if let profile, let until = profile.travelModeActiveUntil, until >= now {
            graceBanner(text: IdentityCopy.travelBanner,
                        systemImage: "airplane",
                        accent: .blue)
        } else if let profile, let until = profile.sickDayActiveUntil, until >= now {
            graceBanner(text: IdentityCopy.sickBanner,
                        systemImage: "thermometer.medium",
                        accent: .orange)
        } else if let applied = AutoGraceLog.lastApplied(), Calendar.current.isDateInToday(applied) {
            // Forgiveness made visible (design principle 2): a freeze was
            // auto-spent to protect the streak, never a faked completion.
            graceBanner(text: IdentityCopy.streakAutoProtected,
                        systemImage: "shield.lefthalf.filled",
                        accent: .blue)
        }
    }

    private func graceBanner(text: String, systemImage: String, accent: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(accent)
            Text(text)
                .font(.callout.weight(.medium))
            Spacer()
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                .stroke(accent.opacity(0.35), lineWidth: 1)
        )
        .accessibilityLabel(text)
    }

    /// Reflects today's protocol tally on the daily-goal Live Activity (the goal
    /// as a shape on the lock screen). `startIfNeeded` is true only when a real
    /// log occurred, so opening the app never spawns an activity on its own.
    private func refreshDailyGoalActivity(startIfNeeded: Bool) async {
        await ActiveStatusService.refresh(context: modelContext, startIfNeeded: startIfNeeded)
    }

    let cardioModules: Set<String> = [
        "cardio", "running", "cycling", "walking", "hiit", "yoga", "hiking"
    ]

    private var weekdayTitle: String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "EEEE, MMM d"
        return formatter.string(from: now)
    }
}

#Preview {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])
    try? ScheduleSeed.seedIfNeeded(modelContext: container.mainContext)  // MARK: try? justified - best-effort; failure logged inside the called function.
    return TodayView().modelContainer(container)
}
