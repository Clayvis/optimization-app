import SwiftUI

struct PartnerCalendarCard: View {
    let season: PartnerSeason
    private let weekdays = ["M", "T", "W", "T", "F", "S", "S"]

    var body: some View {
        let mine = season.mine
        let other = season.theirs
        let posts = mine.posts + other.posts
        let yes = Set(posts.filter { $0.kind == .accept }.compactMap(\.replyTo))
        return DojoCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Training calendar").font(.headline)
                Grid(horizontalSpacing: 5, verticalSpacing: 8) {
                    GridRow {
                        Text("")
                        ForEach(0..<7, id: \.self) { index in Text(weekdays[index]) }
                    }
                    row(mine, me: true)
                    row(other, me: false)
                }
                .font(.caption.bold())
                Text("Filled days are complete. Rings are shared training days.").font(.caption).foregroundStyle(.secondary)
                ForEach(posts.filter { $0.kind == .invitation && ($0.when ?? .distantPast) >= Date() && yes.contains($0.id) }
                    .sorted { ($0.when ?? .distantPast) < ($1.when ?? .distantPast) }) { post in
                    if let date = post.when {
                        Divider()
                        Label(post.text.isEmpty ? "Train together" : post.text, systemImage: "calendar.badge.checkmark")
                        Text(date, format: .dateTime.weekday().month().day().hour().minute()).font(.subheadline)
                    }
                }
            }
        }
    }

    private func row(_ member: PartnerPage, me: Bool) -> some View {
        let days = member.weeks[season.week]?.mask ?? 0
        let tint = me ? Theme.movement : Theme.kurenai
        return GridRow {
            Text(me ? "You" : member.name).lineLimit(1).frame(maxWidth: 66, alignment: .leading)
            ForEach(0..<7, id: \.self) { index in
                let done = days & (1 << index) != 0
                let planned = member.schedule.contains(index + 1)
                Circle().fill(done ? tint : Theme.inkSunken)
                    .overlay(Circle().stroke(planned ? tint : .clear, lineWidth: 2))
                    .frame(maxWidth: 22, maxHeight: 22)
                    .accessibilityLabel("Day \(index + 1), \(done ? "complete" : planned ? "planned" : "open")")
            }
        }
    }
}

struct PartnerFeed: View {
    let store: PartnerStore
    let season: PartnerSeason
    @Binding var composer: PartnerPost.Kind?
    @State private var limit = 20

    var body: some View {
        let mine = Set(season.mine.posts.map(\.id))
        let all = (season.mine.posts + season.theirs.posts).sorted { $0.date > $1.date }
        let replies = Set(all.compactMap(\.replyTo))
        let paused = store.journal?.paused == true
        Menu {
            ForEach(PartnerPost.Kind.allCases.filter { $0 != .accept && $0 != .decline }, id: \.self) { kind in
                Button(kind.rawValue) { composer = kind }
            }
        } label: {
            Label("Send an update", systemImage: "plus.bubble.fill").frame(maxWidth: .infinity)
        }.buttonStyle(.borderedProminent).disabled(paused)
        PartnerCalendarCard(season: season)
        ForEach([true, false], id: \.self) { me in
            let member = me ? season.mine : season.theirs
            if let stats = member.weeks[season.week] {
                DojoCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(member.name).font(.headline)
                        let sessions = stats.sessions == 1 ? "1 workout" : "\(stats.sessions) workouts"
                        let days = stats.days == 1 ? "1 active day" : "\(stats.days) active days"
                        Label("\(sessions) · \(days)", systemImage: "figure.run")
                        if let awards = stats.awards {
                            Label(awards == 1 ? "1 achievement" : "\(awards) achievements", systemImage: "medal")
                        }
                        if stats.score == 100 { Label("Weekly goal met", systemImage: "checkmark.seal.fill") }
                        if let minutes = stats.minutes {
                            Text(minutes == 1 ? "1 training minute" : "\(minutes) training minutes").font(.subheadline)
                        }
                        let best = member.weeks.filter { $0.key < season.week && $0.value.closed && !$0.value.protected }
                            .map(\.value.score).max()
                        if let best, stats.score > best {
                            Label("New best · \(stats.score - best) points up", systemImage: "rosette")
                        }
                        HStack {
                            ForEach(0..<7, id: \.self) { offset in
                                if stats.mask & (1 << offset) != 0 {
                                    Text(PartnerCalendar.date(season.week + offset), format: .dateTime.weekday(.abbreviated))
                                        .font(.caption.bold()).foregroundStyle(Theme.kurenai)
                                }
                            }
                        }
                        Text(member.updated, format: .dateTime.weekday().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        if all.isEmpty { Text("Send a high five or make a plan together.").foregroundStyle(.secondary) }
        ForEach(Array(all.prefix(limit))) { post in
            let me = mine.contains(post.id)
            DojoCard(accent: me ? Theme.movement : Theme.kurenai) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        if post.kind == .five { PartnerArt.item(7, 34) }
                        Text(me ? "You" : season.theirs.name).bold()
                        Spacer()
                        Text(post.date, format: .dateTime.month().day().hour().minute()).font(.caption)
                    }
                    Text(post.kind.rawValue).font(.headline)
                    if let mode = post.mode, let week = post.week {
                        Text("\(mode.rawValue) · \(PartnerCalendar.date(week).formatted(date: .abbreviated, time: .omitted))")
                    }
                    if let date = post.when { Text(date, format: .dateTime.weekday().month().day().hour().minute()) }
                    if !me, post.kind == .note, let reveal = post.when {
                        TimelineView(.explicit([Date(), reveal])) { moment in
                            if moment.date >= reveal { Text(post.text) }
                            else { Label("A note for tomorrow morning", systemImage: "sunrise.fill") }
                        }
                    } else if !post.text.isEmpty { Text(post.text) }
                    if let source = post.replyTo, let original = all.first(where: { $0.id == source }) {
                        Text(original.text.isEmpty ? original.kind.rawValue : original.text).font(.callout).foregroundStyle(.secondary)
                    }
                    if let answer = all.first(where: { $0.replyTo == post.id }) {
                        Text(answer.kind.rawValue).font(.caption.bold()).foregroundStyle(Theme.kurenai)
                    } else if !me && post.needsReply && !replies.contains(post.id) && !paused {
                        if (post.when ?? .distantFuture) < Date() || (post.week ?? season.week) < season.week {
                            Text("Ended").foregroundStyle(.secondary)
                        } else {
                            HStack {
                                Button("Accept") { store.post(PartnerPost(kind: .accept, replyTo: post.id)) }
                                    .buttonStyle(.borderedProminent).accessibilityIdentifier("partners.accept")
                                Button("Decline") { store.post(PartnerPost(kind: .decline, replyTo: post.id)) }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
        }
        if all.count > limit { Button("Show older posts") { limit += 20 } }
    }
}

struct PartnerComposer: View {
    let store: PartnerStore
    let initial: PartnerPost.Kind
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var when = UserCalendar.deviceCalendar().date(byAdding: .hour, value: 1, to: Date()) ?? Date()
    @State private var mode = MatchMode.training
    @State private var week = PartnerCalendar.monday(PartnerCalendar.day()) + 7
    @State private var energy = 3
    @State private var motivation = 3
    @State private var morning = false

    var body: some View {
        NavigationStack {
            Form {
                if initial == .challenge {
                    Picker("Challenge", selection: $mode) {
                        ForEach(MatchMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    let current = PartnerCalendar.monday(PartnerCalendar.day())
                    Picker("Week", selection: $week) {
                        Text("This week").tag(current)
                        Text("Next week").tag(current + 7)
                    }
                    Text("Training goals compare percentages. Active days count distinct workout days. "
                        + "Personal best compares gains over each person’s best previous score.")
                        .font(.caption)
                }
                if initial == .invitation {
                    DatePicker("Start", selection: $when, in: Date()...)
                }
                if initial == .note {
                    Toggle("Open tomorrow at 8 AM", isOn: $morning)
                    if morning { Text("Sent on exchange. The feed hides the text until 8 AM in your time zone.").font(.caption) }
                }
                if initial == .check {
                    Stepper("Energy \(energy) of 5", value: $energy, in: 1...5)
                    Stepper("Motivation \(motivation) of 5", value: $motivation, in: 1...5)
                }
                Section {
                    TextField(initial == .challenge ? "Stakes, e.g. winner picks dinner" : "Write a message", text: $text, axis: .vertical)
                        .lineLimit(2...5).accessibilityIdentifier("partners.message")
                } footer: {
                    Text("\(bodyText.count)/180 · Visible to your partner on the next exchange.")
                }
                if let error = store.error { ErrorBanner(message: error) { store.error = nil } }
            }
            .navigationTitle(initial.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        let post = PartnerPost(kind: initial, text: bodyText, when: delivery,
                                               mode: initial == .challenge ? mode : nil, week: initial == .challenge ? week : nil)
                        store.post(post)
                        if store.journal?.mine.posts.last?.id == post.id { dismiss() }
                    }
                    .disabled(bodyText.count > 180 || (bodyText.isEmpty && [.note, .request, .record].contains(initial)))
                    .accessibilityIdentifier("partners.send")
                }
            }
        }
    }

    private var delivery: Date? {
        if initial == .invitation { return when }
        guard initial == .note, morning else { return nil }
        let calendar = UserCalendar.deviceCalendar()
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()) else { return nil }
        return calendar.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow)
    }

    private var bodyText: String {
        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if initial == .check { return "Energy \(energy)/5 · Motivation \(motivation)/5\n\(note)" }
        return note
    }
}
