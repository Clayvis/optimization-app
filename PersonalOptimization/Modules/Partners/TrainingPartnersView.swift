import SwiftData
import SwiftUI

struct PartnerDoor: View {
    private let store = PartnerStore.shared
    private var sea: Bool { GrandLineSkin.isActive }

    var body: some View {
        NavigationLink {
            TrainingPartnersView()
        } label: {
            DojoCard(padding: 12) {
                HStack(spacing: 12) {
                    PartnerScene(level: store.season?.level ?? 1, sea: sea, still: true).frame(width: 100)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Training partners").font(.headline)
                        if let season = store.season {
                            Text("\(season.theirs.name) · Lv \(season.level)").font(.subheadline)
                            Text(store.journal?.paused == true ? "Sharing paused" : "\(season.xp) team XP")
                                .font(.caption).foregroundStyle(Theme.kin)
                        } else {
                            Text(sea ? "Start a crew of two" : "Build a shared dojo")
                                .font(.subheadline).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .buttonStyle(DojoPressStyle())
        .accessibilityIdentifier("partners.open")
    }
}

struct TrainingPartnersView: View {
    enum Page: String, CaseIterable {
        case home = "Home", feed = "Feed", rivals = "Rivals", awards = "Awards"
    }
    var store = PartnerStore.shared
    @State private var page = Page.home
    @State private var composer: PartnerPost.Kind?
    @State private var sharing = false
    @Environment(\.modelContext) private var context
    private var sea: Bool { GrandLineSkin.isActive }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let journal = store.journal, journal.confirmed {
                    connection(journal)
                }
                if let error = store.error { ErrorBanner(message: error) { store.error = nil } }
                if let text = store.notice {
                    Button { store.notice = nil } label: {
                        Label(text, systemImage: "checkmark.circle.fill").font(.footnote.bold())
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if let journal = store.journal, journal.confirmed {
                    if journal.paused {
                        DojoCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Sharing is paused", systemImage: "pause.circle.fill").font(.headline)
                                Text("No new posts or progress are exchanged. Your saved history is below.")
                                Button("Resume sharing") { store.change { $0.pause(false, day: PartnerCalendar.day()) } }
                                    .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                    if let season = store.season {
                        Picker("Partner sections", selection: $page) {
                            ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented)
                        switch page {
                        case .home: home(season, journal)
                        case .feed: PartnerFeed(store: store, season: season, composer: $composer)
                        case .rivals: PartnerRivals(store: store, season: season, composer: $composer)
                        case .awards: PartnerCollection(store: store, season: season)
                        }
                    } else {
                        PartnerScene(level: 1, sea: sea)
                        Text("Waiting for your partner").font(.title2.bold())
                        Text("Confirm the match on both phones and keep both apps open nearby. You can also exchange encrypted updates.")
                        Button("Share or read an update") { sharing = true }.buttonStyle(.borderedProminent)
                    }
                } else if !store.blocked {
                    PartnerPairing(store: store)
                }
            }
            .padding()
        }
        .readableWidth(AdaptiveLayoutMetrics.wideReadableWidth)
        .dojoBackground()
        .navigationTitle("Training partners")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.journal != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sharing", systemImage: "slider.horizontal.3") { sharing = true }
                        .accessibilityIdentifier("partners.sharing")
                }
            }
        }
        .sheet(isPresented: $sharing) {
            NavigationStack {
                PartnerSharing(store: store)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sharing = false } } }
            }
        }
        .sheet(isPresented: Binding(get: { composer != nil }, set: { if !$0 { composer = nil } })) {
            if let kind = composer { PartnerComposer(store: store, initial: kind) }
        }
        .onAppear { store.start(context) }
        .onChange(of: page) { _, _ in store.notice = nil }
        .sensoryFeedback(.success, trigger: store.reaction)
    }

    private func connection(_ value: PartnerJournal) -> some View {
        Button { sharing = true } label: {
            HStack {
                Image(systemName: value.paused ? "pause.fill" : "antenna.radiowaves.left.and.right")
                Text(value.paused ? "Paused" : (value.settings.nearby ? store.connection : "Manual exchange"))
                Spacer()
                if let date = value.other?.updated {
                    Text("Updated"); Text(date, style: .relative)
                }
                Image(systemName: "chevron.right")
            }.font(.caption.weight(.medium)).foregroundStyle(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private func home(_ season: PartnerSeason, _ value: PartnerJournal) -> some View {
        DojoCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                PartnerScene(level: season.level, sea: sea, suited: value.appearance == 1 && season.level >= 5,
                             victory: season.current?.chest == true, reaction: store.reaction)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(PartnerArt.house(season.stage, sea: sea)).font(.headline)
                        Spacer()
                        Text("LV \(season.level)").font(.caption.bold()).foregroundStyle(Theme.kin)
                    }
                    ProgressView(value: Double(season.xp % 200), total: 200).tint(Theme.kurenai)
                    HStack {
                        Text("\(season.xp) team XP")
                        Spacer()
                        Text("\(200 - season.xp % 200) to level \(season.level + 1)")
                    }.font(.caption.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                }.padding(14)
            }
        }
        .accessibilityIdentifier("partners.home")
        DojoCard {
            VStack(spacing: 12) {
                HStack {
                    Text("Today").font(.headline)
                    Spacer()
                    Text("Weekly target").font(.caption).foregroundStyle(Theme.textSecondary)
                }
                status(season.mine, week: season.week, me: true)
                Divider()
                status(season.theirs, week: season.week, me: false)
                if !value.paused {
                    HStack {
                        Button { store.post(PartnerPost(kind: .five)) } label: {
                            HStack { PartnerArt.item(7, 24); Text("High five") }
                        }.accessibilityIdentifier("partners.five")
                        Spacer()
                        Button("Check in", systemImage: "plus") { composer = .check }
                    }.buttonStyle(.bordered)
                }
            }
        }
        if let match = season.current {
            PartnerQuest(season: season, match: match)
        } else {
            Text("Waiting for both weekly totals. Unreported days do not count as losses.").font(.callout)
        }
        if !value.paused {
            DojoCard {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Recovery mode", isOn: Binding(get: { value.recovery }, set: { on in
                        store.change { $0.recovery = on }
                    }))
                    Text("Protect this week for both of you. No win or loss, no broken streak, no automatic workout credit.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                    if value.settings.status {
                        Picker("My status today", selection: Binding(get: { value.mine.status ?? .ready }, set: { status in
                            store.change { $0.manualStatus = status; $0.statusDay = PartnerCalendar.day() }
                        })) {
                            ForEach(PartnerStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    }
                }
            }
        }
        PartnerCalendarCard(season: season)
        Button("Plan a workout together", systemImage: "calendar.badge.plus") { composer = .invitation }
            .disabled(value.paused)
    }

    private func status(_ member: PartnerPage, week: Int, me: Bool) -> some View {
        let today = member.today == PartnerCalendar.day()
        let progress = today ? member.progress : nil
        let color = me ? Theme.movement : Theme.kurenai
        return HStack(spacing: 10) {
            ZStack {
                Circle().stroke(Theme.inkSunken, lineWidth: 4)
                Circle().trim(from: 0, to: Double(progress ?? 0) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                if let progress { Text("\(progress)%").font(.caption2.bold()) }
                else { PartnerArt.item(sea ? (me ? 12 : 13) : (me ? 11 : 8), 34) }
            }.frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(me ? "You" : member.name).font(.headline)
                Text(today ? (member.status?.rawValue ?? "Status private") : "Awaiting update")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
            if let stat = member.weeks[week] {
                VStack(alignment: .trailing) {
                    Text("\(stat.score)%").font(.headline.monospacedDigit()).foregroundStyle(color)
                    Text("\(stat.days) of \(stat.target) days").font(.caption)
                }
            } else { Text("Pending").font(.caption) }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PartnerQuest: View {
    let season: PartnerSeason
    let match: PartnerMatch

    var body: some View {
        let sea = GrandLineSkin.isActive
        let month = PartnerCalendar.month(match.id) % 100
        let index = (sea ? 2 : 0) + (month / 3) % 2
        let names = ["Jade dragon", "Ember tiger", "Storm serpent", "Midnight kraken"]
        let target = match.mine.target + match.theirs.target
        DojoCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow(title: "Weekly boss", tint: Theme.kin)
                HStack(spacing: 14) {
                    PartnerArt.item(index, 82)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(names[index]).font(.headline)
                        ProgressView(value: Double(100 - match.boss), total: 100).tint(Theme.movement)
                        Text(match.boss == 100 ? "Defeated" : "\(100 - match.boss) HP left").font(.caption.bold())
                    }
                }
                Text("Reach 160% combined goal progress to win. Each person can contribute up to 100%.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
                Divider()
                HStack {
                    PartnerArt.item(match.chest ? 6 : 5, 48)
                    VStack(alignment: .leading) {
                        Text(match.chest ? "Chest opened · +50 XP" : "Joint reward chest").font(.subheadline.bold())
                        Text(match.protected ? "Recovery week" : "Meet both training goals").font(.caption)
                    }
                }
                Label("Team quest · \(match.combined) of \(target) workouts",
                      systemImage: match.quest ? "checkmark.seal.fill" : "flag")
                    .font(.subheadline.bold())
                Text("Train at least once each and reach the total together.").font(.caption)
                ProgressView(value: Double(min(target, match.combined)), total: Double(max(1, target)))
                Text("\(season.streak) weeks together · Best \(season.longest)").font(.caption)
                Divider()
                let quarter = PartnerSeason.quarter(match.id)
                let count = season.seasonalWins[quarter, default: 0]
                HStack {
                    (count >= 3 ? DojoItem.cup : DojoItem.lantern).icon(44)
                    VStack(alignment: .leading) {
                        Text(PartnerSeason.event(quarter, sea: sea)).font(.headline)
                        Text(count >= 3 ? "Seasonal trophy earned" : "Defeat 3 bosses this quarter · \(count)/3")
                            .font(.caption)
                    }
                }
            }
        }
    }
}

#Preview { NavigationStack { TrainingPartnersView() } }
