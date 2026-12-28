import SwiftData
import SwiftUI

/// The Grand Line screen (One Piece skin): wanted poster with the bounty,
/// Haki training, the Devil Fruit, the voyage map, the crew and the owner's
/// clips. Everything is read from history; nothing here writes data.
struct GrandLineView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.mascotReducedMotion) private var appReduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [UserProfile]
    @Query private var achievements: [Achievement]
    private let preferences = ProgressPreferences.shared
    @State private var progress = GrandLineProgress(inputs: GrandLineInputs())
    @State private var today = ProtocolGoalSnapshot(streak: 0, completedDomains: 0, totalDomains: 0)
    @State private var scheduledTracks: Set<String> = []
    @State private var selectedGoal: StreakDomain?
    @State private var playing: GrandLineClip?
    @AppStorage("grandLine.introShown") private var introShown = false
    private let assets = GrandLineAssets.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                // With a bounty clip in place, tapping the poster plays it.
                if assets.mediaURL(.bountyUp) != nil {
                    Button {
                        play(.bountyUp)
                    } label: {
                        poster
                    }
                    .buttonStyle(DojoPressStyle())
                    .accessibilityHint("Plays your bounty clip")
                } else {
                    poster
                }

                if today.totalDomains > 0 {
                    section(String(localized: "Today")) {
                        dailyOrders
                    }
                }

                bountyLink

                section(String(localized: "Haki training")) {
                    HakiTrainingView(levels: progress.allHaki)
                }

                section(String(localized: "Devil Fruit")) {
                    devilFruit
                }

                section(String(localized: "Voyage")) {
                    VoyageMapView(progress: progress)
                }

                section(String(localized: "Crew")) {
                    CrewRosterView(openTracks: today.openTracks, scheduledTracks: scheduledTracks)
                }

                let clips = GrandLineMedia.allCases.filter { $0.kind == .clip && assets.mediaURL($0) != nil }
                if !clips.isEmpty {
                    section(String(localized: "Clips")) {
                        ForEach(clips, id: \.self) { clip in
                            Button {
                                play(clip)
                            } label: {
                                Label(clip.title, systemImage: "play.rectangle.fill")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.bordered)
                            .tint(Theme.kin)
                        }
                    }
                }
            }
            .padding()
        }
        .readableWidth(AdaptiveLayoutMetrics.wideReadableWidth)
        .background { background }
        .pauseArtworkWhileScrolling()
        .navigationTitle("Grand Line")
        .navigationBarTitleDisplayMode(.inline)
        // Completing a goal removes its row. Keep the destination on the
        // screen until the user chooses Back, even during a Watch sync.
        .navigationDestination(item: $selectedGoal) { domain in
            DailyGoalRoute.destination(domain)
        }
        .accessibilityIdentifier("grandLine.screen")
        .task { load() }
        .onReceive(NotificationCenter.default.publisher(for: .dailyLogsRecomputed)) { _ in refreshDay() }
        .onReceive(NotificationCenter.default.publisher(for: .userStateChanged)) { _ in refreshDay() }
        .refreshable { await MainActor.run { load() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { load() }
        }
        .onAppear {
            // The intro clip plays once, the first time this screen opens
            // with a clip in place.
            if !reduceMotion, !appReduceMotion, assets.animates, !introShown, assets.mediaURL(.intro) != nil {
                introShown = true
                play(.intro)
            }
        }
        .fullScreenCover(item: $playing) { clip in
            GrandLineClipPlayer(url: clip.url)
        }
    }

    private var bountyLink: some View {
        let earned = AchievementRegistry.earnedCount(achievements)
        let pinned = preferences.pinnedID.flatMap(AchievementRegistry.definition(forID:))
        return NavigationLink {
            AchievementsView()
        } label: {
            HStack(spacing: 12) {
                DeckSprite(slot: .chestOpen, size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Bounties · \(earned) of \(AchievementRegistry.allAchievements.count)")
                        .font(.headline).foregroundStyle(Theme.textPrimary)
                    if let pinned {
                        let done = achievements.contains { $0.identifier == pinned.id }
                        Label(pinned.title, systemImage: done ? "checkmark.seal.fill" : "pin.fill")
                            .font(.subheadline).foregroundStyle(done ? Theme.matcha : Theme.kin)
                    } else {
                        Text("Weekly crew goals and next unlocks")
                            .font(.subheadline).foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.kurenai)
            }
            .multilineTextAlignment(.leading)
            .padding()
            .dojoCardSurface()
        }
        .buttonStyle(DojoPressStyle())
        .accessibilityIdentifier("grandLine.bounties")
    }

    private var dailyOrders: some View {
        let complete = today.completedDomains == today.totalDomains
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            dailySummary(complete: complete)
            ForEach(today.openTracks, id: \.self) { track in
                if let domain = DailyGoalRoute.domain(for: track) {
                    Button {
                        selectedGoal = domain
                    } label: {
                        HStack {
                            if let role = CrewRole.assigned(to: track) {
                                SpriteAnimationView(slot: .crew(role))
                                    .frame(width: 42, height: 42)
                                    .accessibilityHidden(true)
                            }
                            Text(track)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text(track))
                    .accessibilityIdentifier("grandLine.open.\(domain.rawValue)")
                }
            }
        }
    }

    private func dailySummary(complete: Bool) -> some View {
        HStack(spacing: Theme.Space.m) {
            SpriteAnimationView(slot: complete ? .chestOpen : .flagWave)
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Goals covered · \(today.completedDomains) of \(today.totalDomains)")
                    .font(.subheadline.bold()).monospacedDigit()
                ProgressView(value: today.progress)
                    .tint(complete ? Theme.matcha : Theme.kin)
                    .accessibilityHidden(true)
                if complete {
                    Text("All goals covered").foregroundStyle(Theme.matcha)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("grandLine.today")
    }

    private var poster: some View {
        WantedPosterView(name: profiles.first?.name ?? "Captain", bounty: progress.bounty, rank: progress.rank,
                         scenery: progress.currentIsland.scenery,
                         captain: today.totalDomains > 0 && today.completedDomains == today.totalDomains
                            ? .captainVictory : .captainIdle)
            .frame(maxWidth: 320)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var background: some View {
        if let picture = assets.image(.background) {
            Image(uiImage: picture)
                .resizable()
                .interpolation(.none)
                .aspectRatio(contentMode: .fill)
                .ignoresSafeArea()
                .overlay {
                    LinearGradient(colors: [Theme.inkBase, Theme.inkBase.opacity(0.15), .clear],
                                   startPoint: .top, endPoint: .center)
                        .ignoresSafeArea()
                }
                .accessibilityHidden(true)
        } else {
            DojoBackground()
        }
    }

    @ViewBuilder
    private var devilFruit: some View {
        HStack(spacing: Theme.Space.m) {
            SpriteAnimationView(slot: .devilFruit)
                .frame(width: 58, height: 58)
                .accessibilityHidden(true)
            if let fruit = progress.devilFruit {
                VStack(alignment: .leading, spacing: 2) {
                    Text(fruit.name)
                        .font(.headline)
                        .foregroundStyle(Theme.murasaki)
                    Text(fruit.power)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                let left = GrandLineProgress.devilFruitBounty - progress.bounty
                VStack(alignment: .leading, spacing: 5) {
                    Text("Unlocks at \(GrandLineProgress.formatBounty(GrandLineProgress.devilFruitBounty))")
                        .font(.subheadline.bold())
                    ProgressView(value: Double(progress.bounty), total: Double(GrandLineProgress.devilFruitBounty))
                        .tint(Theme.murasaki)
                        .accessibilityHidden(true)
                    Text("\(GrandLineProgress.formatBounty(left)) to go")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("grandLine.devilFruit")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionEyebrow(title: title, tint: Theme.kin)
            content()
        }
        .padding(Theme.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    private func play(_ media: GrandLineMedia) {
        guard let url = assets.mediaURL(media) else { return }
        playing = GrandLineClip(media: media, url: url)
    }

    private func load() {
        progress = GrandLineProgress(inputs: GrandLineSnapshot.inputs(modelContext: modelContext))
        refreshDay()
    }

    private func refreshDay() {
        today = ProtocolGoalSnapshot.make(modelContext: modelContext)
        scheduledTracks = Set(today.scheduledTracks)
    }
}
