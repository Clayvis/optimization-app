import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query private var profiles: [UserProfile]

    /// Persistence rung the app launched on. Defaults to `.full` so previews
    /// and any other callers compile unchanged; the app injects the real mode.
    var persistenceMode: PersistenceMode = .full
    var persistenceDiagnostics: String = ""

    /// Local-only sync banner is dismissible per launch.
    @State private var showSyncBanner: Bool = true
    @State private var selectedTab: AppTab = .today

    private enum AppTab: Hashable {
        case today, fasting, hydration, training, dojo
    }

    var body: some View {
        switch persistenceMode {
        case .recovery(let reason):
            PersistenceRecoveryView(reason: reason, diagnostics: persistenceDiagnostics)
        case .full, .localOnly:
            mainContent
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        Group {
            if let profile = profiles.first, profile.onboardingCompleted {
                tabRoot
            } else {
                OnboardingView()
            }
        }
        // Regular width puts the tab bar at the top, so the banner moves to
        // the bottom there (as the log confirmation does) and keeps a phone width.
        .overlay(alignment: sizeClass == .regular ? .bottom : .top) {
            if case .localOnly(let reason) = persistenceMode, showSyncBanner {
                ErrorBanner(message: reason) { showSyncBanner = false }
                    .frame(maxWidth: 560)
                    .padding(.horizontal)
                    .transition(.move(edge: sizeClass == .regular ? .bottom : .top).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .environment(\.mascotReducedMotion, profiles.first?.reducedMotion == true)
        // Handoff receiver. When the paired watch starts a workout it
        // publishes an NSUserActivity via HandoffService; tapping the
        // continuation banner on the iPhone lock screen brings the app to
        // the foreground and fires onContinueUserActivity with the same
        // activity type. We rebroadcast as a Notification so downstream
        // tabs (Training, Learning) can route the user to the matching
        // session screen with the template pre-filled.
        .onContinueUserActivity(HandoffActivityType.lift.rawValue) { activity in
            postHandoffNotification(activity: activity)
        }
        .onContinueUserActivity(HandoffActivityType.basketball.rawValue) { activity in
            postHandoffNotification(activity: activity)
        }
        .onContinueUserActivity(HandoffActivityType.swim.rawValue) { activity in
            postHandoffNotification(activity: activity)
        }
        .onContinueUserActivity(HandoffActivityType.customActivity.rawValue) { activity in
            postHandoffNotification(activity: activity)
        }
        .onContinueUserActivity(HandoffActivityType.learning.rawValue) { activity in
            postHandoffNotification(activity: activity)
        }
    }

    private func postHandoffNotification(activity: NSUserActivity) {
        guard let payload = HandoffPayload(activityType: activity.activityType, userInfo: activity.userInfo) else { return }
        NotificationCenter.default.post(name: .handoffActivityContinued, object: payload)
    }

    @ViewBuilder
    private var tabRoot: some View {
        // iOS 18 Tab API with the sidebar-adaptable style: a bottom tab bar in
        // compact width (every iPhone, and the iPhone Duo folded); in regular
        // width (the Duo's inner display) the system shows its wide tab bar,
        // which can turn into a sidebar. Same five tabs, same selection.
        TabView(selection: $selectedTab) {
            Tab("Today", systemImage: "sun.max.fill", value: AppTab.today) {
                TodayView()
            }
            Tab("Fast", systemImage: "timer", value: AppTab.fasting) {
                FastingView()
            }
            Tab("Water", systemImage: "drop.fill", value: AppTab.hydration) {
                HydrationView()
            }
            Tab("Train", systemImage: "figure.run", value: AppTab.training) {
                TrainingHubView()
            }
            // SF Symbols has no torii gate; ToriiGate is a template vector in
            // Assets.xcassets, so it tints like the others.
            Tab("Dojo", image: "ToriiGate", value: AppTab.dojo) {
                DojoHubView()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // Global in-the-moment log confirmation banner (identity copy + haptic).
        .logFeedbackOverlay()
        // Dojo theme: kurenai (crimson) accent everywhere a control reads the
        // environment tint — tab items, buttons, toggles, links, pickers.
        .tint(Theme.kurenai)
        // The companion belongs to every tab. Today disappearing must not
        // stop reactions in the Dojo or during a workout.
        .onAppear { startCharacterService() }
        .task {
            if let route = NotificationActionHandler.shared.takePendingRoute() { open(route: route) }
            await NotificationService.shared.cancelHabitReminders()
            await ActiveStatusService.refresh(context: modelContext, startIfNeeded: true)
            await HabitReminderInstaller.refresh(context: modelContext)
        }
        .onReceive(NotificationCenter.default.publisher(for: .dailyLogsRecomputed)) { _ in
            Task {
                await ActiveStatusService.refresh(context: modelContext, startIfNeeded: false)
                await HabitReminderInstaller.refresh(context: modelContext)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .userStateChanged)) { _ in
            Task {
                await ActiveStatusService.refresh(context: modelContext, startIfNeeded: scenePhase == .active)
                // A water log or a fast change rewrites the fast-end line.
                await HabitReminderInstaller.refresh(context: modelContext)
            }
        }
        .onDisappear { CharacterStateService.shared.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                startCharacterService()
                Task {
                    await ActiveStatusService.refresh(context: modelContext, startIfNeeded: true)
                    await HabitReminderInstaller.refresh(context: modelContext)
                }
            }
            else if phase == .background { CharacterStateService.shared.stop() }
        }
        .onChange(of: selectedTab) { _, _ in
            CharacterStateService.shared.recompute(force: true)
        }
        // Widget and future App Intent deep links always land on the relevant
        // daily surface even when the app was last left on another tab.
        .onOpenURL { url in
            guard url.scheme == "personaloptimization" else { return }
            open(route: url.host)
        }
        // A tapped reminder lands on its screen the same way.
        .onReceive(NotificationCenter.default.publisher(for: .openAppRoute)) { _ in
            if let route = NotificationActionHandler.shared.takePendingRoute() { open(route: route) }
        }
    }

    private func open(route: String?) {
        switch route {
        case "fast": selectedTab = .fasting
        case "water": selectedTab = .hydration
        case "train": selectedTab = .training
        case "dojo": selectedTab = .dojo
        default: selectedTab = .today
        }
    }

    private func startCharacterService() {
        CharacterStateService.shared.start(modelContext: modelContext)
    }

}

// MARK: - Dojo hub

/// Keeps the root tab bar to five predictable destinations. The previous
/// eight-tab layout was pushed into iOS's automatic "More" controller, which
/// hid core features behind a visually unrelated system list. The Dojo is a
/// deliberate home for the slower-cadence modules while Today, Fast, Water,
/// and Train remain one tap away.
private struct DojoHubView: View {
    @Query private var profiles: [UserProfile]
    @Query private var streaks: [StreakCounter]
    @Query private var achievements: [Achievement]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    // Regular width: the companion and Advanced Setup side by
                    // side; compact width stacks them as before.
                    AdaptiveColumns(spacing: Theme.Space.xl, columnSpacing: Theme.Space.l) {
                        dojoHeader
                            .adaptiveColumn(.leading)
                        VStack(alignment: .leading, spacing: Theme.Space.m) {
                            SectionEyebrow(title: "Tune your practice", tint: Theme.kurenai)
                            NavigationLink {
                                AdvancedSetupView()
                            } label: {
                                HStack(spacing: Theme.Space.l) {
                                    Image(systemName: "slider.horizontal.3")
                                        .font(.title2.weight(.semibold))
                                        .foregroundStyle(Theme.kurenai)
                                        .frame(width: 48, height: 48)
                                        .background(Theme.kurenai.opacity(0.14), in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
                                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                        Text("Advanced Setup").font(.headline)
                                        Text("Time anchors, schedule templates, and AI planning")
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(Theme.kurenai)
                                }
                                .padding()
                                .dojoCardSurface()
                            }
                            .buttonStyle(DojoPressStyle())
                            .accessibilityIdentifier("dojo.advancedSetup")
                        }
                        .adaptiveColumn(.trailing)
                    }

                    SectionEyebrow(title: "Practice halls", tint: Theme.kin)
                    // Two tiles a row on the phone, three to five unfolded.
                    AdaptiveTileGrid(spacing: Theme.Space.m) {
                        dojoTile(
                            title: "Learning",
                            subtitle: "Language, guitar, music",
                            systemImage: "book.closed.fill",
                            tint: Theme.murasaki,
                            destination: LearningHubView(embedded: true)
                        )
                        dojoTile(
                            title: "InBody Coach",
                            subtitle: "Muscle, hydration, training focus",
                            systemImage: "figure.strengthtraining.traditional",
                            tint: Theme.matcha,
                            destination: InBodyProgressView()
                        )
                        dojoTile(
                            title: "Nutrition",
                            subtitle: "Meals, macros, targets",
                            systemImage: "fork.knife",
                            tint: Theme.matcha,
                            destination: NutritionDayView(initialDate: Date())
                        )
                        dojoTile(
                            title: "Journey",
                            subtitle: "Trends, streaks, progress",
                            systemImage: "chart.line.uptrend.xyaxis",
                            tint: Theme.matcha,
                            destination: JourneyView(embedded: true)
                        )
                        dojoTile(
                            title: "Biomarkers",
                            subtitle: "Labs and health signals",
                            systemImage: "testtube.2",
                            tint: Theme.ai,
                            destination: BiomarkersView(embedded: true)
                        )
                        dojoTile(
                            title: "Achievements",
                            subtitle: "Earned wins and milestones",
                            systemImage: "trophy.fill",
                            tint: Theme.kin,
                            destination: AchievementsView()
                        )
                        dojoTile(
                            title: "Settings",
                            subtitle: "Profile, body, devices",
                            systemImage: "gearshape.fill",
                            tint: Theme.textSecondary,
                            destination: SettingsView(embedded: true)
                        )
                    }
                }
                .padding()
            }
            .readableWidth(AdaptiveLayoutMetrics.wideReadableWidth)
            .navigationTitle("The Dojo")
            .background(DojoBackground())
        }
    }

    /// Mascot hero. The Dojo is the character's home: the live state view
    /// (breathing, tap feedback, trigger reason) plus the earned-numbers
    /// strip. Falls back to the torii mark when the mascot is disabled.
    private var dojoHeader: some View {
        DojoCard(accent: Theme.kurenai) {
            VStack(spacing: Theme.Space.m) {
                if profiles.first?.mascotEnabled ?? true {
                    CharacterView(size: 150)
                        .frame(maxWidth: .infinity)
                    NavigationLink("Meet your companion") {
                        MascotReactionsGallery(variant: profiles.first?.mascotVariant ?? "ninja_male")
                    }
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("mascot.reactionsGallery")
                } else {
                    ZStack {
                        Circle()
                            .fill(Theme.kurenai.opacity(0.14))
                        Image("ToriiGate")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 32, height: 32)
                            .foregroundStyle(Theme.kurenai)
                            .accessibilityHidden(true)
                    }
                    .frame(width: 64, height: 64)
                }

                Text("Sharpen the whole system")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)

                HStack(spacing: Theme.Space.s) {
                    if workoutStreak > 0 {
                        StatChip(systemImage: "flame.fill", text: "\(workoutStreak)d streak", tint: Theme.kin)
                    }
                    if longestStreak > 0 {
                        StatChip(systemImage: "crown.fill", text: "best \(longestStreak)d", tint: Theme.textSecondary)
                    }
                    StatChip(systemImage: "trophy.fill",
                             text: "\(achievements.count) earned",
                             tint: achievements.isEmpty ? Theme.textSecondary : Theme.kin)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Workout streak \(workoutStreak) days, longest \(longestStreak) days, \(achievements.count) achievements earned")
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var workoutStreak: Int {
        streaks.first { $0.domain == StreakDomain.workout.rawValue }?.currentStreak ?? 0
    }

    private var longestStreak: Int {
        streaks.map(\.longestStreak).max() ?? 0
    }

    private func dojoTile<Destination: View>(
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color,
        destination: Destination
    ) -> some View {
        NavigationLink {
            destination
        } label: {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Image(systemName: systemImage)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                            .fill(tint.opacity(0.14))
                    )

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)

                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
            }
            .padding()
            .frame(maxWidth: .infinity, minHeight: 172, alignment: .leading)
            .dojoCardSurface()
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(DojoPressStyle())
        .accessibilityLabel("\(title). \(subtitle)")
    }
}

private struct AdvancedSetupView: View {
    var body: some View {
        List {
            Section("Build your week") {
                NavigationLink("Generate with AI", destination: ScheduleGenerationView())
                NavigationLink("Choose a template", destination: ScheduleTemplateChooserView())
                NavigationLink("Edit schedule", destination: ScheduleEditorView())
            }
            Section("Make it fit your life") {
                NavigationLink("Time anchors", destination: ScheduleAnchorEditorView())
                NavigationLink("Implementation intentions", destination: ImplementationIntentionsView())
            }
        }
        .navigationTitle("Advanced Setup")
        .scrollContentBackground(.hidden)
        .background(DojoBackground())
        .accessibilityIdentifier("advancedSetup.screen")
    }
}

#Preview {
    RootView()
        .modelContainer(previewContainer)
}

@MainActor
private let previewContainer: ModelContainer = {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])
    try? ScheduleSeed.seedIfNeeded(modelContext: container.mainContext)  // MARK: try? justified - best-effort; failure logged inside the called function.
    return container
}()
