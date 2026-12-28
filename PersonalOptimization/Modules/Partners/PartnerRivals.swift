import SwiftUI

struct PartnerRivals: View {
    let store: PartnerStore
    let season: PartnerSeason
    @Binding var composer: PartnerPost.Kind?
    @State private var history = 8
    @State private var recap: PartnerMatch?
    @State private var spar = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.mascotReducedMotion) private var appReduce

    private func leader(_ difference: Int) -> String {
        difference == 0 ? "Draw" : (difference > 0 ? season.mine.name : season.theirs.name)
    }

    var body: some View {
        if let match = season.current {
            DojoCard {
                VStack(alignment: .leading, spacing: 12) {
                    SectionEyebrow(title: "Weekly showdown")
                    HStack {
                        VStack(alignment: .leading) {
                            Text(match.mode.rawValue).font(.headline)
                            Text(match.protected ? "Protected week" : "Closes Sunday night").font(.caption)
                        }
                        Spacer()
                        PartnerArt.item(4, 64)
                    }
                    faceOff
                    points("You", match.myPoints, Theme.movement)
                    points(season.theirs.name, match.theirPoints, Theme.kurenai)
                    if let challenge = match.challenge, !challenge.text.isEmpty {
                        Label(challenge.text, systemImage: "gift.fill")
                    }
                    Text("Each training day counts once, up to your own target. Live scores settle after both phones finish the week.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                    Button("View week recap") { recap = match }.accessibilityIdentifier("partners.currentRecap")
                }
            }
        }
        Button("Propose a challenge", systemImage: "flag.checkered") { composer = .challenge }
            .buttonStyle(.borderedProminent).disabled(store.journal?.paused == true)
            .accessibilityIdentifier("partners.challenge")
            .sheet(item: $recap) { item in
                PartnerRecap(season: season, match: item, outcome: outcome(item))
            }
        Text("Accept proposals in Feed. Agree on one challenge per week.")
            .font(.caption).foregroundStyle(.secondary)
        DojoCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow(title: "Rivalry history")
                Text("\(season.wins) wins · \(season.losses) losses · \(season.draws) draws").font(.headline)
                Text("Best winning run · \(season.run)")
                Text(season.belt == 0 ? "Belt still up for grabs" : "Belt holder · \(leader(season.belt))")
                Divider()
                Text("Monthly trophies").font(.headline)
                Text("Weekly goal percentages add up in the month each Sunday falls in. Protected weeks sit out.")
                    .font(.caption).foregroundStyle(.secondary)
                let current = PartnerCalendar.month(season.week)
                let diff = season.matches.filter { $0.played && PartnerCalendar.month($0.id) == current }
                    .reduce(0) { $0 + $1.mine.score - $1.theirs.score }
                Text(diff == 0 ? "Level this month" : "\(leader(diff)) leads by \(abs(diff))")
                ForEach(season.months.keys.sorted(by: >), id: \.self) { month in
                    HStack {
                        DojoItem.cup.icon(26)
                        Text(String(format: "%04d/%02d", month / 100, month % 100))
                        Spacer()
                        Text(leader(season.months[month] ?? 0)).bold()
                    }
                }
            }
        }
        ForEach(season.seasonalWins.keys.sorted(by: >), id: \.self) { quarter in
            if season.seasonalWins[quarter, default: 0] >= 3 {
                HStack {
                    DojoItem.lantern.icon(30)
                    Text(PartnerSeason.event(quarter, sea: GrandLineSkin.isActive)).bold()
                    Spacer()
                    Text("Q\(quarter % 4 + 1) · \(String(quarter / 4))")
                }
            }
        }
        SectionEyebrow(title: "Sunday recaps")
        ForEach(Array(season.matches.reversed().filter { $0.id < season.week }.prefix(history))) { match in
            Button { recap = match } label: {
                DojoCard {
                    HStack {
                        Text(PartnerCalendar.date(match.id + 6), format: .dateTime.month().day().year())
                        Spacer()
                        Text(outcome(match)).font(.subheadline.bold())
                        Image(systemName: "chevron.right").font(.caption)
                    }
                }
            }
        }
        if season.matches.count > history + 1 { Button("Older weeks") { history += 8 } }
    }

    private var faceOff: some View {
        let sea = GrandLineSkin.isActive
        let suited = store.journal?.appearance == 1 && season.level >= 5
        let motion = !reduceMotion && !appReduce
        return Button { spar += 1 } label: {
            HStack {
                Spacer()
                Group {
                    if sea { PartnerArt.item(suited ? 14 : 12, 56) }
                    else if suited { PartnerArt.item(11, 56) }
                    else { KohakuSprite(pose: .training).frame(width: 56, height: 56).scaleEffect(x: -1) }
                }
                .phaseAnimator([0, 1, 2], trigger: spar) { sprite, phase in
                    sprite.offset(x: motion && phase == 1 ? 30 : 0, y: motion && phase == 2 ? -5 : 0)
                } animation: { _ in motion ? .spring(duration: 0.23) : nil }
                Spacer()
                Image(systemName: "bolt.fill").font(.title3).foregroundStyle(Theme.kin)
                Spacer()
                PartnerArt.item(sea ? (suited ? 15 : 13) : (suited ? 10 : 8), 56)
                    .phaseAnimator([0, 1, 2], trigger: spar) { sprite, phase in
                        sprite.offset(x: motion && phase == 2 ? -30 : 0, y: motion && phase == 1 ? -5 : 0)
                    } animation: { _ in motion ? .spring(duration: 0.23) : nil }
                Spacer()
            }
            .padding(.vertical, 6)
            .background(Theme.inkSunken, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Practice sparring. No score change.")
        .sensoryFeedback(.impact, trigger: spar)
    }

    private func points(_ name: String, _ value: Int, _ color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(name)
            Spacer()
            Text("\(value)").font(.title3.bold().monospacedDigit())
        }
    }

    private func outcome(_ match: PartnerMatch) -> String {
        if match.protected { return "Recovery week" }
        if !match.final { return "In progress" }
        return match.played ? leader(match.difference) : "No contest"
    }
}

private struct PartnerRecap: View {
    let season: PartnerSeason
    let match: PartnerMatch
    let outcome: String
    @Environment(\.dismiss) private var dismiss
    @State private var image: Image?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                card.padding()
                if let image {
                    ShareLink(item: image, preview: SharePreview("Our training week", image: image)) {
                        Label("Share illustrated recap", systemImage: "square.and.arrow.up")
                    }.buttonStyle(.borderedProminent)
                }
                if failed { ErrorBanner(message: "Could not prepare the recap image.") }
            }
            .navigationTitle("Sunday recap").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task {
                let renderer = ImageRenderer(content: card.frame(width: 360).padding().background(Theme.inkBase))
                renderer.scale = 3
                if let output = renderer.uiImage { image = Image(uiImage: output) }
                else { failed = true }
            }
        }
    }

    private var card: some View {
        DojoCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(PartnerCalendar.date(match.id + 6), format: .dateTime.weekday(.wide).month().day().year())
                    .font(.headline)
                PartnerScene(level: season.level, sea: GrandLineSkin.isActive, victory: match.chest, still: true)
                Text("Showdown · \(outcome)").font(.title3.bold())
                Text("\(season.mine.name) \(match.myPoints)   /   \(season.theirs.name) \(match.theirPoints)")
                    .font(.headline.monospacedDigit())
                Text(match.mode.rawValue).font(.caption)
                Divider()
                let count = match.combined == 1 ? "1 workout" : "\(match.combined) workouts"
                Text("\(count) · \(match.xp) team XP")
                if let a = match.mine.minutes, let b = match.theirs.minutes {
                    Text(a + b == 1 ? "1 training minute" : "\(a + b) training minutes")
                }
                if let a = match.mine.awards, let b = match.theirs.awards {
                    Text(a + b == 1 ? "1 new personal achievement" : "\(a + b) new personal achievements")
                }
                if match.boss == 100 { Label("Boss defeated", systemImage: "star.fill") }
                if match.quest { Label("Team quest complete", systemImage: "flag.checkered") }
                if match.chest { Label("Joint chest earned", systemImage: "gift.fill") }
                if let last = season.matches.last(where: { $0.played && $0.id < match.id }) {
                    let a = match.mine.score - last.mine.score
                    let b = match.theirs.score - last.theirs.score
                    if max(a, b) > 0 {
                        let name = a == b ? "Both" : (a > b ? season.mine.name : season.theirs.name)
                        Text("Biggest comeback · \(name) +\(max(a, b)) points")
                    }
                }
                Text(match.chest ? "Next challenge · Beat your personal best" : "Next challenge · One more day in sync")
                    .font(.subheadline.bold()).foregroundStyle(Theme.kurenai)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct PartnerCollection: View {
    let store: PartnerStore
    let season: PartnerSeason
    @State private var filter = "All"
    private var sea: Bool { GrandLineSkin.isActive }

    var body: some View {
        let earned = store.journal?.medals ?? []
        let suited = store.journal?.appearance == 1 && season.level >= 5
        PartnerScene(level: season.level, sea: sea, suited: suited, victory: season.current?.chest == true)
        DojoCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(season.title).font(.title3.bold())
                if sea { Text("Crew bounty · \(season.bounty) berries") }
                Text("Lv 2 lanterns · Lv 3 new home · Lv 4 weights · Lv 5 outfits · Lv 6 trophy · Lv 8 final home")
                    .font(.footnote)
                Toggle("Matching outfits", isOn: Binding(get: { suited }, set: { on in
                    store.change { $0.appearance = on ? 1 : 0 }
                })).disabled(season.level < 5)
                Divider()
                Text(sea ? "Island expedition" : "Mountain expedition").font(.headline)
                PartnerRoute(season: season, sea: sea)
                Text("Stop \(season.expedition + 1) · \(100 - season.xp % 100) XP to the next stop")
                Text("Each percentage point toward your weekly goals adds 1 XP. Joint chests add 50 XP.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        Text("Partner awards · \(earned.count) of \(season.medals.count)").font(.headline)
        Picker("Award filter", selection: $filter) {
            Text("All").tag("All")
            Text("Earned").tag("Earned")
            Text("Next").tag("Next")
        }.pickerStyle(.segmented)
        ForEach(season.medals.filter { filter == "All" || (filter == "Earned") == earned.contains($0.id) }) { medal in
            let unlocked = earned.contains(medal.id)
            DojoCard {
                HStack(spacing: 12) {
                    DojoItem.medal.icon(44).grayscale(unlocked ? 0 : 1).opacity(unlocked ? 1 : 0.5)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(medal.title).font(.headline)
                        Text("\(medal.target) \(medal.detail)").font(.subheadline)
                        if unlocked {
                            Label("Earned", systemImage: "checkmark.seal.fill").font(.caption.bold()).foregroundStyle(Theme.matcha)
                        } else {
                            ProgressView(value: Double(medal.value), total: Double(medal.target))
                            Text("\(medal.value) / \(medal.target)").font(.caption.monospacedDigit())
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct PartnerRoute: View {
    let season: PartnerSeason
    let sea: Bool

    var body: some View {
        let start = max(0, season.expedition - 2)
        HStack(spacing: 0) {
            ForEach(start..<(start + 5), id: \.self) { stop in
                VStack {
                    if stop == season.expedition { PartnerArt.item(sea ? 12 : 11, 36) }
                    else { (sea ? DojoItem.map : DojoItem.summit).icon(36) }
                    Text("\(stop + 1)").font(.caption.bold())
                }.frame(maxWidth: .infinity).opacity(stop <= season.expedition ? 1 : 0.4)
            }
        }
        .padding(8)
        .background(Theme.inkSunken, in: RoundedRectangle(cornerRadius: 12))
    }
}
