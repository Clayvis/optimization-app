import SwiftUI
import SwiftData
import WidgetKit
import HealthKit
import UIKit

struct TodayView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [UserProfile]
    /// The one DailyLog with the latest Health sync stamp. History is kept
    /// forever, so the query is bounded to that single row instead of
    /// loading every log to take a max.
    @Query private var latestSyncedLogs: [DailyLog]
    /// Setting nutrition targets is the opt-in signal for meal tracking. Once
    /// they exist, protein and calories remaining lead Today so they are
    /// visible without scrolling (nutrition spec success criterion); until
    /// then the daily workout card keeps the top.
    @Query(sort: [SortDescriptor(\NutritionTargets.effectiveFrom, order: .reverse)])
    private var nutritionTargets: [NutritionTargets]
    /// The newest unresolved Health write failure, if any.
    @Query private var unresolvedWriteFailures: [HealthKitWriteFailure]
    /// One row per streak domain; refreshed by SwiftData when the counters
    /// are recomputed after a log, instead of a fetch on every render.
    @Query private var streakCounters: [StreakCounter]
    @State private var now: Date = Date()
    @State private var characterService = CharacterStateService.shared
    @State private var logFeedback = LogFeedbackCenter.shared
    @State private var hkSyncService: HealthKitSyncService?
    @State private var showingProtocolDetail = false
    @State private var quoteService = DailyQuoteService()
    @State private var dailyQuote: DailyQuote?
    /// What the insights stack loaded for its cards that show nothing until a
    /// value exists (surprise, readiness), kept with the day it was
    /// loaded for. Only the current day's values are drawn, so state that
    /// outlived a collapsed section or an overnight suspension is never shown
    /// (or the surprise marked seen) on a later day.
    @State private var insightsContent: DayScoped<TodayInsightsContent>?
    @State private var pendingCelebration: MilestoneUnlock?
    @State private var showingMemorySheet = false
    @AppStorage("today.insightsExpanded") private var insightsExpanded = false
    @AppStorage("today.planExpanded") private var planExpanded = false
    @State private var healthExpanded = false
    @State private var healthKitAuthorization: HKAuthorizationStatus?
    @State private var showingBodyInfoSheet = false
    /// Suggestion opened from the card inside the List; see PrescribedWorkoutCard.onOpenWorkout.
    @State private var openedSuggestion: PrescribedWorkout?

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
    @State private var durabilityHeadline: DurabilityHeadline?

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

    private var profile: UserProfile? { profiles.first }

    /// Pre-bootstrap callers fall back to a transient instance so the view
    /// can render before the .task has run. Once bootstrap completes the
    /// @State copies take over and subsequent renders are free.
    private var service: ScheduleService {
        scheduleService ?? ScheduleService(modelContext: modelContext)
    }

    private var dailySummary: DailySummaryService {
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
            // Dojo ground: layered ink gradient + faint asanoha lattice behind
            // the card stack.
            .background(DojoBackground())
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
            .sheet(isPresented: $showingMemorySheet) {
                CoachMemoryEntrySheet()
                    .presentationSizing(.form)
            }
            .sheet(isPresented: $showingBodyInfoSheet) {
                BodyInfoSheet()
                    .presentationSizing(.form)
            }
        }
    }

    private var nutritionLeads: Bool { !nutritionTargets.isEmpty }

    /// Start of the current day on the app calendar (the one
    /// SurpriseInsightService decides with), following the minute tick.
    private var today: Date {
        UserCalendar.current(modelContext: modelContext).startOfDay(for: now)
    }

    // MARK: - Sections

    /// Apple Health sync status, folded away until it needs attention.
    private var healthSection: some View {
        TodayDisclosureSection(isExpanded: $healthExpanded, identifier: "today.healthDetails") {
            VStack(alignment: .leading, spacing: 4) {
                Label("Apple Health", systemImage: "heart.fill")
                    .foregroundStyle(Theme.kurenai)
                Text(activeHealthKitError == nil ? lastSyncText : "Sync needs attention. Tap to retry.")
                    .font(.caption)
                    .foregroundStyle(activeHealthKitError == nil ? Color.secondary : Color.orange)
            }
        } content: {
            healthKitStatusCard
        }
    }

    /// The next block, the prescription card and today's schedule.
    private var planSection: some View {
        TodayDisclosureSection(isExpanded: $planExpanded, identifier: "today.trainingPlan") {
            Label("Schedule & training plan", systemImage: "calendar")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
        } content: {
            // One fetch of today's blocks per render, shared by the next-block
            // card and the schedule list; the current block is picked from it
            // once instead of refetched for every row.
            let schedule = service
            let blocks = schedule.todayBlocks(for: now)
            let current = schedule.currentBlock(in: blocks, at: now)
            NextBlockCard(current: current,
                          next: schedule.nextBlock(in: blocks, after: now),
                          nowMinutes: schedule.minutesFromMidnight(at: now))
            PrescribedWorkoutCard(onOpenWorkout: { openedSuggestion = $0 })
            scheduleBlocksCard(blocks: blocks, currentID: current?.id)
        }
    }

    private var insightsSection: some View {
        TodayDisclosureSection(isExpanded: $insightsExpanded, identifier: "today.reviewInsights") {
            Label("Habits & insights", systemImage: "scroll.fill")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
        } content: {
            masterMetricCard
            insightsStack
            if let profile, profile.dob == .distantPast,
               profile.metadata("quickProfile.completed", as: Bool.self) != true {
                Button("Add body info for calorie estimates") { showingBodyInfoSheet = true }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("today.bodyInfoPrompt")
            }
        }
    }

    /// Today's blocks; ones that map to a session open it. `currentID` marks
    /// the block in progress.
    private func scheduleBlocksCard(blocks: [ScheduleBlock],
                                    currentID: PersistentIdentifier?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if blocks.isEmpty {
                Text("Your day is open. A workout can fit whenever you're ready.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, Theme.Space.s)
            } else {
                ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                    if index > 0 { Divider() }
                    tappableBlock(block: block, isCurrent: block.id == currentID)
                }
            }
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, Theme.Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    /// HealthKit's synchronous authorization query can wait on its daemon.
    /// Keep that IPC out of SwiftUI rendering so Today remains usable while
    /// Health is starting, unavailable, or unresponsive.
    private func refreshHealthKitAuthorization() async {
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            healthKitAuthorization = .notDetermined
            return
        }
        let status = await Task.detached(priority: .utility) {
            guard HKHealthStore.isHealthDataAvailable() else { return HKAuthorizationStatus.sharingDenied }
            return HKHealthStore().authorizationStatus(for: HKObjectType.workoutType())
        }.value
        guard !Task.isCancelled else { return }
        healthKitAuthorization = status
    }

    private var mostRecentHealthKitSync: Date? {
        latestSyncedLogs.first?.healthKitSyncedAt
    }

    private var activeHealthKitError: String? {
        if let serviceError = hkSyncService?.lastSyncError { return serviceError }
        return unresolvedWriteFailures.first?.errorDescription
    }

    private var healthKitStatusCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(spacing: Theme.Space.m) {
                Image(systemName: activeHealthKitError == nil ? "heart.text.square.fill" : "exclamationmark.heart.fill")
                    .font(.title2)
                    .foregroundStyle(activeHealthKitError == nil ? Theme.kurenai : Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple Health").font(.headline)
                    Text(healthKitAuthorizationText)
                        .font(.caption)
                        .foregroundStyle(healthKitAuthorizationColor)
                }
                Spacer()
                if hkSyncService?.isSyncing == true {
                    ProgressView().controlSize(.small)
                }
            }

            if let error = activeHealthKitError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("healthkit.error")
            } else {
                Label(lastSyncText, systemImage: "clock.arrow.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("healthkit.lastSync")
            }

            HStack {
                Button(healthKitAuthorization == nil || healthKitAuthorization == .notDetermined ? "Connect" : "Sync now") {
                    Task { await requestAndSyncHealthKit() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(hkSyncService?.isSyncing == true)

                if healthKitAuthorization == .sharingDenied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
        .accessibilityIdentifier("today.healthKitStatus")
    }

    private var healthKitAuthorizationText: String {
        guard HKHealthStore.isHealthDataAvailable() else { return "Unavailable on this device" }
        guard let healthKitAuthorization else { return "Checking access…" }
        switch healthKitAuthorization {
        case .notDetermined: return "Not connected"
        case .sharingDenied: return "Workout write access denied"
        case .sharingAuthorized: return "Workout write access allowed"
        @unknown default: return "Access state unknown"
        }
    }

    private var healthKitAuthorizationColor: Color {
        switch healthKitAuthorization {
        case .sharingAuthorized: return .green
        case .sharingDenied: return .orange
        default: return .secondary
        }
    }

    private var lastSyncText: String {
        guard let date = hkSyncService?.lastSyncedAt ?? mostRecentHealthKitSync else {
            return "Never synced"
        }
        return "Last sync \(date.formatted(.relative(presentation: .named)))"
    }

    private func requestAndSyncHealthKit() async {
        if healthKitAuthorization == nil || healthKitAuthorization == .notDetermined {
            do {
                _ = try await LiveHealthKitService.shared.requestAuthorization()
            } catch {
                // The sync service owns the durable/visible error state after
                // the authorization sheet; denied access is shown above.
            }
        }
        await refreshHealthKitAuthorization()
        guard let service = hkSyncService else { return }
        await service.refreshToday()
        NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
    }

    @ViewBuilder
    private var insightsStack: some View {
        let day = today
        let loaded = insightsContent?.value(on: day)
        VStack(spacing: Theme.Space.m) {
            WelcomeBackCard()
            if let quote = dailyQuote {
                Text(quote.displayText)
                    .font(.footnote.italic())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            streakStrip
            DailyProgressBars()
            if let readiness = loaded?.readiness {
                RecoveryCard(detail: readiness)
            }
            PersonaWeeklyQuestionCard()
            PersonaSignalCard()
            if isSunday {
                WeeklyProgramCard()
                WeeklyReflectionCard()
            }
            IntentionsStrip()
            if let surprise = loaded?.surprise {
                SurpriseInsightCard(surprise: surprise, day: day)
                    .id(day)
            }
            CoachInsightCard()
            Button {
                showingMemorySheet = true
            } label: {
                Label("Tell the Coach what's going on", systemImage: "text.bubble.fill")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Space.m)
                    .background(Theme.inkSunken)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip))
            }
            .buttonStyle(.plain)
        }
        // Loaded here, on a view that is always present: those cards render
        // nothing until their value exists, and SwiftUI never runs .task or
        // .onAppear on a view that renders nothing. Runs each time the stack
        // appears (expanding the section, returning to Today) and again when
        // the day changes, which also refreshes the daily quote.
        .task(id: day) { await loadInsights(for: day) }
    }

    /// Works out the insights stack's day-scoped values for `day`. The
    /// surprise and readiness are synchronous; the daily quote loads after.
    private func loadInsights(for day: Date) async {
        let asOf = now
        // A task started under a day that has already ended returns; the
        // task for the new day replaces it.
        guard UserCalendar.current(modelContext: modelContext).isDate(asOf, inSameDayAs: day) else { return }
        var content = insightsContent?.value(on: day) ?? TodayInsightsContent()
        // Deciding does not mark the surprise shown; SurpriseInsightCard
        // marks it once it is on screen.
        content.surprise = SurpriseInsightService(modelContext: modelContext).surpriseForToday(asOf: asOf)
        content.readiness = RecoveryCard.readiness(modelContext: modelContext, profile: profile, asOf: asOf)
        insightsContent = DayScoped(day: day, value: content)
        await loadDailyQuote()
    }

    /// Recomputes readiness after a Health sync or a confirmed log, so new
    /// same-day data shows without leaving Today. The stack's task covers
    /// every appearance; this covers changes while it stays on screen.
    private func refreshReadiness() {
        let day = today
        guard insightsExpanded, insightsContent?.day == day else { return }
        insightsContent?.value.readiness = RecoveryCard.readiness(modelContext: modelContext,
                                                                  profile: profile, asOf: now)
    }

    /// Publishes a compact, privacy-safe snapshot to the App Group. WidgetKit
    /// extensions should not open the live SwiftData/CloudKit store merely to
    /// draw a Home Screen tile; doing so is slower, less reliable under the
    /// extension time budget, and can race a migration. The phone owns the
    /// calculation and the widget only renders these primitive values.
    private func refreshMascotWidget() {
        guard let defaults = UserDefaults(suiteName: AppGroupContainer.identifier) else { return }

        let timezone = UserCalendar.timezone(modelContext: modelContext)
        let inputs = CharacterStateService.gatherInputs(modelContext: modelContext, timezone: timezone)
        let resolved = CharacterStateService.resolve(inputs: inputs)
        let protocolGoal = ProtocolGoalSnapshot.make(modelContext: modelContext, asOf: Date())
        let variant = profile?.mascotVariant ?? "ninja_male"

        defaults.set(resolved.state.rawValue, forKey: "mascotWidget.state")
        defaults.set(resolved.state.assetName(for: variant), forKey: "mascotWidget.assetName")
        defaults.set(resolved.reason, forKey: "mascotWidget.reason")
        defaults.set(protocolGoal.completedDomains, forKey: "mascotWidget.completedGoals")
        defaults.set(protocolGoal.totalDomains, forKey: "mascotWidget.totalGoals")
        defaults.set(protocolGoal.streak, forKey: "mascotWidget.streak")
        defaults.set(Date().timeIntervalSince1970, forKey: "mascotWidget.updatedAt")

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
            pendingCelebration = next
        }
        _ = try? AchievementService(modelContext: modelContext).evaluate()  // MARK: try? justified - best-effort; failure logged inside the called function.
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

    private var masterMetricCard: some View {
        // Rederive the instant a log is confirmed (LogFeedbackCenter bumps its
        // token on every confirm), not only on the 60-second tick.
        _ = logFeedback.token
        let tally = dailySummary.todayProtocol(asOf: now)
        return Button {
            showingProtocolDetail = true
        } label: {
            HStack(spacing: Theme.Space.l) {
                // The day's goal as a crest: ring fills as domains close.
                CrestRing(
                    progress: tally.scheduledCount > 0
                        ? Double(tally.completedCount) / Double(tally.scheduledCount)
                        : 0,
                    lineWidth: 7
                ) {
                    Text("\(tally.completedCount)/\(tally.scheduledCount)")
                        .font(Theme.numeral(17))
                        .foregroundStyle(Theme.textPrimary)
                }
                .frame(width: 64, height: 64)

                VStack(alignment: .leading, spacing: 6) {
                    SectionEyebrow(title: "Today's Protocol")
                    Text(tally.displayText)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    // Goal-gradient: in the final stretch (exactly one domain
                    // left) name what closes the day.
                    if let one = tally.oneMoreToClose {
                        HStack(spacing: 4) {
                            Image(systemName: "target")
                            Text("One more to close: \(one.label)")
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.kin)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dojoCardSurface()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tally.displayText)
        .sheet(isPresented: $showingProtocolDetail) {
            ProtocolDetailView(tally: tally)
        }
    }

    /// Labeled streak card. Identity-framed. Day-count framing makes the chips
    /// read clearly as streaks rather than ambiguous counters. Flame glyph on
    /// chips with active streaks; muted otherwise so non-streaks don't shout.
    @ViewBuilder
    private var streakStrip: some View {
        // The @Query refreshes when ReactiveRecomputeService saves the
        // recomputed StreakCounter rows after a confirmed log.
        let counters = streakCounters
        let workout = counters.first { $0.domain == StreakDomain.workout.rawValue }?.currentStreak ?? 0
        let hydration = counters.first { $0.domain == StreakDomain.hydration.rawValue }?.currentStreak ?? 0
        let learning = counters.first { $0.domain == StreakDomain.learning.rawValue }?.currentStreak ?? 0
        let master = counters.first { $0.domain == StreakDomain.protocolAdherence.rawValue }
        let masterStreak = master?.currentStreak ?? 0
        let masterFreezes = master?.freezesAvailable ?? 0
        let todayProtected = master?.lastCompletedDate.map { Calendar.current.isDateInToday($0) } ?? false
        // Design Principle 2 (streaks need mercy, made visible): smallest freeze
        // balance across the shown domains so the count never over-promises.
        let freezesLeft = [
            counters.first { $0.domain == StreakDomain.workout.rawValue }?.freezesAvailable,
            counters.first { $0.domain == StreakDomain.hydration.rawValue }?.freezesAvailable,
            counters.first { $0.domain == StreakDomain.learning.rawValue }?.freezesAvailable
        ].compactMap { $0 }.min()

        // Gap 1 durability handoff: past the bootstrap window the headline shifts
        // from the raw streak count to an identity + trend narrative, and the
        // streak is demoted so the user is not solely streak-dependent.
        // Cached in @State (recomputed on appear / log-confirm), NOT computed
        // per render: the service walks full history for trend detection.
        let durability = durabilityHeadline
            ?? DurabilityHeadline(phase: .bootstrap, identityLine: "", trendLine: nil, streakDays: 0)

        VStack(alignment: .leading, spacing: 10) {
            // Design Principle 6 (one master metric): one headline, per-domain
            // chips beneath. Bootstrap weeks lead with the streak number; once
            // established, identity leads and the streak demotes to a chip.
            if durability.phase == .established {
                VStack(alignment: .leading, spacing: 4) {
                    Text(durability.identityLine)
                        .font(.title3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let trend = durability.trendLine {
                        Text(trend)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: "flame.fill")
                            .font(.caption2)
                            .foregroundStyle(masterStreak > 0 ? Theme.kin : .secondary)
                            .accessibilityHidden(true)
                        Text("\(masterStreak)-day protocol streak")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(masterStreak) day protocol streak")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "flame.fill")
                        .foregroundStyle(masterStreak > 0 ? Theme.kin : .secondary)
                        .accessibilityHidden(true)
                    Text("\(masterStreak)")
                        .font(.largeTitle.weight(.bold))
                        .monospacedDigit()
                    Text("day protocol streak")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(masterStreak) day protocol streak")
            }
            HStack(spacing: 8) {
                streakChip(label: "Workout", days: workout, systemImage: "figure.strengthtraining.traditional")
                streakChip(label: "Hydration", days: hydration, systemImage: "drop.fill")
                streakChip(label: "Learning", days: learning, systemImage: "book.fill")
            }
            if masterStreak > 0 && masterFreezes > 0 && !todayProtected {
                Button {
                    protectProtocolStreak()
                } label: {
                    Label("Protect today · \(masterFreezes) freeze\(masterFreezes == 1 ? "" : "s") left",
                          systemImage: "shield.lefthalf.filled")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.ai)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Theme.ai.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Spends one streak freeze to keep today's protocol streak alive without faking a log.")
            } else if let freezesLeft, freezesLeft > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.caption2)
                        .foregroundStyle(Theme.ai)
                    Text(IdentityCopy.streakFreezeAvailable(count: freezesLeft))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    /// Spends one freeze on the master protocol streak to keep today alive
    /// (design principle 2: mercy, never fake completion). applyFreeze records
    /// an honest FreezeApplication; confirm() then refreshes the mascot,
    /// counters, and this strip via .userStateChanged.
    private func protectProtocolStreak() {
        let targets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz.followingSchedule(modelContext: modelContext)  // MARK: try? justified - best-effort decode; nil falls back to the default hydration floor.
        let streaks = StreakService(modelContext: modelContext, hydrationTargets: targets)
        if (try? streaks.applyFreeze(domain: .protocolAdherence)) != nil {  // MARK: try? justified - gated by the button; only throws noFreezesAvailable, logged inside the service.
            LogFeedbackCenter.shared.confirm(IdentityCopy.streakProtected)
        }
    }

    /// Reflects today's protocol tally on the daily-goal Live Activity (the goal
    /// as a shape on the lock screen). `startIfNeeded` is true only when a real
    /// log occurred, so opening the app never spawns an activity on its own.
    private func refreshDailyGoalActivity(startIfNeeded: Bool) async {
        await ActiveStatusService.refresh(context: modelContext, startIfNeeded: startIfNeeded)
    }

    private func streakChip(label: String, days: Int, systemImage: String) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.caption2)
                if days > 0 {
                    Image(systemName: "flame.fill")
                        .font(.caption2)
                        .foregroundStyle(Theme.kin)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(days)")
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                Text("d")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Theme.inkSunken)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1)
        )
        .accessibilityLabel("\(label) \(days) day streak")
    }

    /// M4.2 followup: wraps blockRow in a NavigationLink when the block's
    /// module maps to a session view, otherwise renders the plain row. Today
    /// the user can tap a lift / Basketball / Swim / cardio /
    /// learning block and land directly on the matching logging surface.
    @ViewBuilder
    private func tappableBlock(block: ScheduleBlock, isCurrent: Bool) -> some View {
        let module = block.module ?? ""
        if cardioModules.contains(module) {
            blockLink(block, isCurrent: isCurrent) { cardioDestination(for: module) }
        } else if module == "lift_a" || module == "lift_b" {
            // Lift blocks open the same start screen as Train: today's coach
            // plan, an empty workout, or a recent workout to repeat. Workouts
            // vary, so a block no longer implies a fixed template.
            blockLink(block, isCurrent: isCurrent) { NewLiftWorkoutView() }
        } else if module == "basketball" {
            blockLink(block, isCurrent: isCurrent) { BasketballSessionView() }
        } else if module == "swim" {
            blockLink(block, isCurrent: isCurrent) { SwimSessionView() }
        } else if module == "japanese" {
            blockLink(block, isCurrent: isCurrent) {
                LearningTimerView(module: .japanese, service: LearningService(modelContext: modelContext))
            }
        } else if module == "guitar" {
            blockLink(block, isCurrent: isCurrent) {
                LearningTimerView(module: .guitar, service: LearningService(modelContext: modelContext))
            }
        } else {
            blockRow(block: block, isCurrent: isCurrent, opensSession: false)
        }
    }

    private func blockLink<Destination: View>(_ block: ScheduleBlock,
                                              isCurrent: Bool,
                                              @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            blockRow(block: block, isCurrent: isCurrent, opensSession: true)
        }
        .buttonStyle(.plain)
    }

    private let cardioModules: Set<String> = [
        "cardio", "running", "cycling", "walking", "hiit", "yoga", "hiking"
    ]

    /// Resolve a cardio module string to a CustomActivityTemplate session.
    /// Falls back to the templates list if no match (user archived the
    /// matching template). Case-insensitive lookup against template names.
    @ViewBuilder
    private func cardioDestination(for module: String) -> some View {
        let normalized = module.lowercased()
        let lookupName: String? = {
            switch normalized {
            case "running": return "Running"
            case "cycling": return "Cycling"
            case "walking": return "Walking"
            case "hiit":    return "HIIT"
            case "yoga":    return "Yoga"
            case "hiking":  return "Hiking"
            default:        return nil
            }
        }()
        let templates = modelContext.fetchOrEmpty(FetchDescriptor<CustomActivityTemplate>())
        if let lookupName,
           let match = templates.first(where: {
               $0.name.caseInsensitiveCompare(lookupName) == .orderedSame && !$0.archived
           }) {
            CustomActivitySessionView(template: match)
        } else {
            CustomActivitiesSettingsView()
        }
    }

    private func blockRow(block: ScheduleBlock, isCurrent: Bool, opensSession: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(block.activity)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(Theme.textPrimary)
                Text("\(block.startTime) – \(block.endTime)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isCurrent {
                Image(systemName: "circle.fill")
                    .foregroundStyle(.tint)
                    .font(.caption)
                    .accessibilityLabel("Current block")
            }
            if opensSession {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, Theme.Space.s)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var weekdayTitle: String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "EEEE, MMM d"
        return formatter.string(from: now)
    }

    private var isSunday: Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        return ProtocolRules.isoWeekday(for: now, calendar: cal) == 7
    }

    private func loadDailyQuote() async {
        guard let profile else {
            dailyQuote = quoteService.curatedQuote(style: "balanced")
            return
        }
        dailyQuote = await quoteService.dailyQuote(
            style: profile.motivationStyle,
            customStylePrompt: profile.customStylePrompt,
            aiEnabled: profile.aiQuotesEnabled
        )
    }
}

/// A value worked out for one calendar day. `value(on:)` returns it only on
/// that day, so a view can keep it in @State across a collapsed section or an
/// overnight suspension without ever drawing it on a later day.
struct DayScoped<Value> {
    /// Start of the day the value belongs to.
    let day: Date
    var value: Value

    func value(on day: Date) -> Value? {
        self.day == day ? value : nil
    }
}

extension DayScoped: Equatable where Value: Equatable {}
extension DayScoped: Sendable where Value: Sendable {}

/// Values Today's insights stack loads for the cards that render nothing
/// until they exist. A card cannot load its own first value: SwiftUI never
/// runs `.task` or `.onAppear` on a view that renders nothing.
struct TodayInsightsContent: Equatable, Sendable {
    /// Today's surprise, when the variable schedule picked one.
    var surprise: SurpriseInsight?
    /// The readiness breakdown; RecoveryCard hides it without same-day data.
    var readiness: RecoveryDetail?
}

/// A Today section folded behind one header card. The header is a single
/// button (so `today.trainingPlan` and friends stay one tappable element);
/// the content cards follow it when expanded. The content is built only
/// when expanded, as DisclosureGroup did: a folded section runs none of its
/// cards' fetches on Today's renders.
private struct TodayDisclosureSection<Header: View, Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var isExpanded: Bool
    let identifier: String
    let header: Header
    let content: () -> Content

    init(isExpanded: Binding<Bool>,
         identifier: String,
         @ViewBuilder header: () -> Header,
         @ViewBuilder content: @escaping () -> Content) {
        _isExpanded = isExpanded
        self.identifier = identifier
        self.header = header()
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: Theme.Space.m) {
                    header
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tint)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .padding(Theme.Space.m)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .dojoCardSurface()
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(isExpanded ? "Hides the details" : "Shows the details")

            if isExpanded {
                content()
            }
        }
    }
}

#Preview {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])
    try? ScheduleSeed.seedIfNeeded(modelContext: container.mainContext)  // MARK: try? justified - best-effort; failure logged inside the called function.
    return TodayView().modelContainer(container)
}
