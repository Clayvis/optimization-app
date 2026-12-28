import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [UserProfile]

    /// Persistence rung the app launched on. Defaults to `.full` so previews
    /// and any other callers compile unchanged; the app injects the real mode.
    var persistenceMode: PersistenceMode = .full
    var persistenceDiagnostics: String = ""

    @State private var showingPartners = false
    @State private var selectedTab: AppTab = .today
    /// The One Piece skin (owner's install only). Read in `tabRoot` so the
    /// whole tab tree rebuilds with the new colors and wording when it flips.
    @State private var skin = GrandLineSkin.shared

    private enum AppTab: Hashable {
        case today, fasting, hydration, training, dojo
    }

    var body: some View {
        switch persistenceMode {
        case .recovery(let reason):
            PersistenceRecoveryView(reason: reason, diagnostics: persistenceDiagnostics)
        case .full:
            mainContent
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        Group {
            if let profile = profiles.first, profile.onboardingCompleted {
                tabRoot
            } else {
                // After a reset (or a restore that needs setup) the tab
                // selection would otherwise still be the Dojo, where Settings
                // was; a new setup starts on Today.
                OnboardingView()
                    .onAppear { selectedTab = .today }
            }
        }
        .environment(\.mascotReducedMotion, profiles.first?.reducedMotion == true)
    }

    @ViewBuilder
    private var tabRoot: some View {
        // iOS 18 Tab API with the sidebar-adaptable style: a bottom tab bar in
        // compact width (every iPhone, and the iPhone Duo folded); in regular
        // width (the Duo's inner display) the system shows its wide tab bar,
        // which can turn into a sidebar. Same five tabs, same selection.
        TabView(selection: $selectedTab) {
            Tab(SkinWord.tabToday.text, systemImage: skin.isActive ? "map.fill" : "sun.max.fill",
                value: AppTab.today) {
                TodayView()
            }
            Tab(SkinWord.tabFast.text, systemImage: skin.isActive ? "hourglass" : "timer", value: AppTab.fasting) {
                FastingView()
            }
            Tab(SkinWord.tabWater.text, systemImage: "drop.fill", value: AppTab.hydration) {
                HydrationView()
            }
            Tab(SkinWord.tabTrain.text, systemImage: skin.isActive ? "figure.martial.arts" : "figure.run",
                value: AppTab.training) {
                TrainingHubView()
            }
            if skin.isActive {
                Tab(SkinWord.tabHub.text, systemImage: "sailboat.fill", value: AppTab.dojo) {
                    DojoHubView()
                }
            } else {
                // SF Symbols has no torii gate; ToriiGate is a template vector in
                // Assets.xcassets, so it tints like the others.
                Tab(SkinWord.tabHub.text, image: "ToriiGate", value: AppTab.dojo) {
                    DojoHubView()
                }
            }
        }
        // Flipping the skin rebuilds every tab, so colors and wording that
        // are read once per view (Theme tokens, SkinWord) all change together.
        .id(skin.isActive)
        .tabViewStyle(.sidebarAdaptable)
        // Global in-the-moment log confirmation banner (identity copy + haptic).
        .logFeedbackOverlay()
        // Dojo theme: kurenai (crimson) accent everywhere a control reads the
        // environment tint — tab items, buttons, toggles, links, pickers.
        .tint(Theme.kurenai)
        // The companion belongs to every tab. Today disappearing must not
        // stop reactions in the Dojo or during a workout.
        .onAppear {
            startCharacterService()
            PartnerStore.shared.start(modelContext)
        }
        .sheet(isPresented: $showingPartners) {
            NavigationStack {
                TrainingPartnersView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { showingPartners = false } }
                    }
            }
        }
        .task {
            if let route = NotificationActionHandler.shared.takePendingRoute() { open(route: route) }
            FastingService.recordFinishedFast(modelContext: modelContext)
            await NotificationService.shared.cancelHabitReminders()
            await refreshStatus(startIfNeeded: true)
        }
        // Every Lock Screen and reminder refresh goes through one coordinator,
        // so a burst of notifications (a water log posts several) runs one
        // refresh plus at most one more, never overlapping ones.
        .onReceive(NotificationCenter.default.publisher(for: .dailyLogsRecomputed)) { _ in
            PartnerStore.shared.scheduleRefresh()
            Task { await refreshStatus(startIfNeeded: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .userStateChanged)) { _ in
            PartnerStore.shared.scheduleRefresh()
            Task { await refreshStatus(startIfNeeded: scenePhase == .active) }
        }
        .onDisappear {
            CharacterStateService.shared.stop()
            PartnerStore.shared.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            PartnerStore.shared.scheduleRefresh()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                startCharacterService()
                PartnerStore.shared.start(modelContext)
                FastingService.recordFinishedFast(modelContext: modelContext)
                Task { await refreshStatus(startIfNeeded: true) }
            }
            else if phase == .background {
                CharacterStateService.shared.stop()
                PartnerStore.shared.stop()
            }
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
        case "today": selectedTab = .today
        case "fast": selectedTab = .fasting
        case "water": selectedTab = .hydration
        case "train": selectedTab = .training
        case "dojo": selectedTab = .dojo
        case "partners": selectedTab = .dojo; showingPartners = true
        default: selectedTab = .today
        }
    }

    private func startCharacterService() {
        CharacterStateService.shared.start(modelContext: modelContext)
    }

    /// Lock Screen status, then habit reminders, coalesced across callers.
    private func refreshStatus(startIfNeeded: Bool) async {
        await StatusRefreshCoordinator.shared.request(context: modelContext, startIfNeeded: startIfNeeded)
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
                    if GrandLineSkin.isActive {
                        shipHeader
                        GrandLineHubCard(aboard: true)
                    } else {
                        dojoHeader
                    }

                    PartnerDoor()
                    SectionEyebrow(title: SkinWord.hubSectionTitle.text, tint: Theme.kin)
                    // Two tiles a row on the phone, three to five unfolded.
                    AdaptiveTileGrid(spacing: Theme.Space.m) {
                        dojoTile(
                            word: .tileLearning,
                            subtitle: SkinWord.tileLearningSubtitle.text,
                            systemImage: "book.closed.fill",
                            tint: Theme.murasaki,
                            destination: LearningHubView(embedded: true)
                        )
                        dojoTile(
                            word: .tileBody,
                            subtitle: SkinWord.tileBodySubtitle.text,
                            systemImage: "figure.strengthtraining.traditional",
                            tint: Theme.matcha,
                            destination: InBodyProgressView()
                        )
                        dojoTile(
                            word: .tileNutrition,
                            subtitle: SkinWord.tileNutritionSubtitle.text,
                            systemImage: "fork.knife",
                            tint: Theme.matcha,
                            destination: NutritionDayView()
                        )
                        dojoTile(
                            word: .tileJourney,
                            subtitle: SkinWord.tileJourneySubtitle.text,
                            systemImage: "chart.line.uptrend.xyaxis",
                            tint: Theme.matcha,
                            destination: JourneyView(embedded: true)
                        )
                        dojoTile(
                            word: .tileBiomarkers,
                            subtitle: SkinWord.tileBiomarkersSubtitle.text,
                            systemImage: "testtube.2",
                            tint: Theme.ai,
                            destination: BiomarkersView(embedded: true)
                        )
                        dojoTile(
                            word: .tileAchievements,
                            subtitle: SkinWord.tileAchievementsSubtitle.text,
                            systemImage: "trophy.fill",
                            tint: Theme.kin,
                            destination: AchievementsView()
                        )
                        dojoTile(
                            word: .tileSettings,
                            subtitle: SkinWord.tileSettingsSubtitle.text,
                            systemImage: "gearshape.fill",
                            tint: Theme.textSecondary,
                            destination: SettingsView(embedded: true)
                        )
                    }
                }
                .padding()
            }
            .readableWidth(AdaptiveLayoutMetrics.wideReadableWidth)
            .navigationTitle(SkinWord.hubTitle.text)
            .dojoBackground()
        }
    }

    private var shipHeader: some View {
        VStack(spacing: 10) {
            if profiles.first?.mascotEnabled ?? true {
                CharacterView(size: 124)
                NavigationLink("Captain’s reactions") {
                    MascotReactionsGallery(variant: profiles.first?.dojoCompanion ?? "kohaku")
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityIdentifier("mascot.reactionsGallery")
            } else {
                Text(SkinWord.hubTagline.text)
                    .font(.headline)
                    .padding(.top)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.s) { statChips }
                VStack(spacing: Theme.Space.s) { statChips }
            }
            .padding(.bottom, Theme.Space.m)
        }
        .frame(maxWidth: .infinity)
        .background(Theme.inkRaised)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .shadow(color: SeaPalette.navy.opacity(0.15), radius: 6, y: 3)
    }

    private var dojoHeader: some View {
        VStack(spacing: 10) {
            let enabled = profiles.first?.mascotEnabled ?? true
            if enabled {
                CharacterView(size: 134)
            } else {
                DojoBanner {
                    Text(SkinWord.hubTagline.text).font(.system(.title2, design: .serif, weight: .bold))
                } art: {
                    DojoItem.lantern.icon(74)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { dojoLinks(enabled) }
                VStack(spacing: 6) { dojoLinks(enabled) }
            }
            .padding(.horizontal, 12)
            if workoutStreak > 0 || longestStreak > 0 {
                ViewThatFits(in: .horizontal) {
                    HStack { streakChips }
                    VStack { streakChips }
                }
            }
        }
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
        .dojoCardSurface()
    }

    @ViewBuilder
    private func dojoLinks(_ enabled: Bool) -> some View {
        if enabled {
            NavigationLink {
                MascotReactionsGallery(variant: profiles.first?.dojoCompanion ?? "kohaku")
            } label: {
                Label("Reactions", systemImage: "sparkles")
                    .font(.subheadline.bold()).frame(minHeight: 44)
            }
            .accessibilityIdentifier("mascot.reactionsGallery")
        }
        let count = AchievementRegistry.earnedCount(achievements)
        NavigationLink {
            AchievementsView()
        } label: {
            HStack(spacing: 6) {
                DojoItem.cup.icon(26)
                Text("\(count) earned")
                Image(systemName: "chevron.right").font(.caption.bold())
            }
            .font(.subheadline.bold())
            .foregroundStyle(Theme.kin)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Theme.kin.opacity(0.10), in: Capsule())
        }
        .accessibilityLabel("Achievements, \(count) earned. Open goals.")
        .accessibilityIdentifier("dojo.goals")
    }

    @ViewBuilder
    private var streakChips: some View {
        if workoutStreak > 0 {
            StatChip(systemImage: "flame.fill", text: "\(workoutStreak)d streak", tint: Theme.kin)
        }
        if longestStreak > 0 {
            StatChip(systemImage: "crown.fill", text: "best \(longestStreak)d", tint: Theme.textSecondary)
        }
    }

    @ViewBuilder
    private var statChips: some View {
        streakChips
        let count = AchievementRegistry.earnedCount(achievements)
        if GrandLineSkin.isActive {
            let fresh = AchievementRegistry.pendingIDs(achievements).count
            NavigationLink {
                AchievementsView()
            } label: {
                StatChip(systemImage: "trophy.fill", text: fresh > 0 ? "\(fresh) new  ›" : "\(count) earned  ›", tint: Theme.kin)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Bounties, \(count) earned, \(fresh) new. Open goals.")
            .accessibilityIdentifier("ship.bounties")
        }
    }

    private var workoutStreak: Int {
        streaks.first { $0.domain == StreakDomain.workout.rawValue }?.currentStreak ?? 0
    }

    private var longestStreak: Int {
        streaks.map(\.longestStreak).max() ?? 0
    }

    private func dojoTileArt(_ word: SkinWord) -> DojoItem? {
        switch word {
        case .tileLearning: .book
        case .tileBody: .heart
        case .tileNutrition: .rice
        case .tileJourney: .map
        case .tileBiomarkers: .vial
        case .tileAchievements: .cup
        case .tileSettings: .gear
        default: nil
        }
    }

    private func shipTileArt(_ word: SkinWord) -> SpriteSlot? {
        switch word {
        case .tileLearning: .crew(.navigator)
        case .tileBody: .crew(.doctor)
        case .tileNutrition: .crew(.cook)
        case .tileJourney: .crew(.archaeologist)
        case .tileBiomarkers: .crew(.doctor)
        case .tileAchievements: .chestOpen
        case .tileSettings: .crew(.shipwright)
        default: nil
        }
    }

    private func dojoTile<Destination: View>(
        word: SkinWord,
        subtitle: String,
        systemImage: String,
        tint: Color,
        destination: Destination
    ) -> some View {
        let title = word.text
        return NavigationLink {
            destination
        } label: {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                if GrandLineSkin.isActive, let slot = shipTileArt(word) {
                    HStack {
                        DeckSprite(slot: slot, size: 64)
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption.bold()).foregroundStyle(tint)
                    }
                } else if let item = dojoTileArt(word) {
                    HStack(alignment: .top) {
                        item.icon(56)
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption.bold()).foregroundStyle(tint)
                    }
                } else {
                    Image(systemName: systemImage)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 44, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                .fill(tint.opacity(0.14))
                        )
                }

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(GrandLineSkin.isActive ? nil : 2)
                }

                Spacer(minLength: 0)

            }
            .padding()
            .frame(maxWidth: .infinity, minHeight: 172, alignment: .leading)
            .dojoCardSurface()
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(DojoPressStyle())
        .accessibilityLabel("\(title). \(subtitle)")
        // The standard name, so UI tests find a tile whichever skin shows.
        .accessibilityIdentifier("dojo.tile.\(word.standard.lowercased())")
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
