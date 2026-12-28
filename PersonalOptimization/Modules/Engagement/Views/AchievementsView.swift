import SwiftUI
import SwiftData
import os

/// Weekly targets, long-term progress and the append-only collection.
struct AchievementsView: View {
    private enum Tab: String, CaseIterable { case goals = "Goals", catalog = "All", earned = "Earned" }
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \Achievement.unlockedAt, order: .reverse) private var unlocked: [Achievement]
    @State private var progress = AchievementProgress()
    @State private var tab = Tab.goals
    @State private var category: AchievementCategory?
    @State private var search = ""
    @State private var highlights = Set<String>()
    @State private var editing = false
    @State private var failed = false
    @State private var revision = 0
    private let preferences = ProgressPreferences.shared
    private var pirate: Bool { GrandLineSkin.isActive }
    private var definitions: [AchievementDefinition] { AchievementRegistry.allAchievements }

    var body: some View {
        let dates = AchievementRegistry.unlockDates(unlocked)
        let count = definitions.filter { dates[$0.id] != nil }.count
        VStack(spacing: 0) {
            Picker("Progress", selection: $tab) {
                Text("Goals").tag(Tab.goals)
                Text("All \(definitions.count)").tag(Tab.catalog)
                Text("Earned \(count)").tag(Tab.earned)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .accessibilityIdentifier("achievements.tabs")

            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.m) {
                    if failed {
                        Button("Couldn’t refresh progress. Try again") { revision += 1 }
                    }
                    if tab == .goals {
                        summary(earned: count)
                        if let id = preferences.pinnedID, let item = AchievementRegistry.definition(forID: id) {
                            SectionEyebrow(title: "Pinned", tint: Theme.kin)
                            badge(item, earned: dates[id])
                        }
                        weekCard
                        let next = progress.next(earned: Set(dates.keys), pin: preferences.pinnedID)
                            .filter { $0.id != preferences.pinnedID }
                        if !next.isEmpty {
                            SectionEyebrow(title: "Within reach", tint: Theme.kin)
                            ForEach(next) { item in badge(item, earned: nil) }
                        }
                    } else {
                        collection(dates: dates)
                    }
                }
                .padding()
            }
            .id(tab)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await refresh() }
        }
        .readableWidth(AdaptiveLayoutMetrics.wideReadableWidth)
        .dojoBackground()
        .navigationTitle(SkinWord.screenAchievements.text)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editing) {
            WeeklyGoalsEditor(trainingGoal: progress.trainingGoal, preferences: preferences)
        }
        .onChange(of: tab) { _, _ in
            category = nil
            search = ""
            if tab == .earned {
                highlights = AchievementService(modelContext: context).acknowledge(unlocked)
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { revision += 1 } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .dailyLogsRecomputed)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .userStateChanged)) { _ in revision += 1 }
        .task(id: revision) {
            if revision > 0 {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    private func refresh() async {
        do {
            progress = try await AchievementService(modelContext: context).refreshForDisplay()
            failed = false
        } catch is CancellationError {
            return
        } catch {
            failed = true
            Logger.app.error("Failed to refresh achievements: \(error.localizedDescription, privacy: .public)")
        }
    }

    @ViewBuilder
    private func summary(earned: Int) -> some View {
        if pirate {
            let voyage = voyage(earned: earned)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(voyage.rank.uppercased())
                            .font(.caption.bold()).tracking(1.2)
                            .foregroundStyle(SeaPalette.treasureGoldLight)
                        Text(GrandLineProgress.formatBounty(voyage.bounty))
                            .font(.system(.title, design: .serif, weight: .black))
                            .minimumScaleFactor(0.65)
                        Text("\(earned) of \(definitions.count) bounties earned")
                            .font(.footnote.weight(.medium))
                    }
                    Spacer(minLength: 0)
                    if !typeSize.isAccessibilitySize {
                        DeckSprite(slot: .chestOpen, size: 92)
                    }
                }
                .padding()
                .background {
                    PortBackdrop(scenery: voyage.currentIsland.scenery)
                        .overlay(LinearGradient(colors: [SeaPalette.navy, SeaPalette.navy.opacity(0.8), .clear],
                                                startPoint: .leading, endPoint: .trailing))
                }
                SeaPalette.brass.frame(height: 2)
                if let rank = voyage.nextRank {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(GrandLineProgress.formatBounty(rank.remaining)) to \(rank.title)")
                            .font(.subheadline.bold())
                        ProgressView(value: rank.fraction).tint(SeaPalette.brass)
                        Text("Each new achievement adds \(GrandLineProgress.formatBounty(GrandLineProgress.berriesPerAchievement))")
                            .font(.caption).foregroundStyle(SeaPalette.treasureGoldLight)
                    }
                    .padding()
                }
            }
            .foregroundStyle(.white)
            .background(SeaPalette.navy)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("achievements.summary")
        } else {
            DojoBanner {
                VStack(alignment: .leading, spacing: 8) {
                    Text("ACHIEVEMENTS").font(.caption.bold()).tracking(1.4)
                        .foregroundStyle(Color(red: 1, green: 0.83, blue: 0.51))
                    Text("\(earned) of \(definitions.count) unlocked")
                        .font(.system(.title3, design: .serif, weight: .bold))
                    ProgressView(value: Double(earned), total: Double(definitions.count))
                        .tint(Color(red: 1, green: 0.83, blue: 0.51))
                }
            } art: {
                DojoItem.cup.icon(88)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("achievements.summary")
        }
    }

    private func voyage(earned: Int) -> GrandLineProgress {
        var inputs = progress.voyage
        inputs.achievementsEarned = earned
        return GrandLineProgress(inputs: inputs)
    }

    private var weekCard: some View {
        let selected = preferences.selected
        let completed = selected.filter { (progress.daysThisWeek[$0] ?? 0) >= target($0) }.count
        return DojoCard {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        SectionEyebrow(title: pirate ? "Crew goals" : "This week", tint: Theme.kin)
                        if let start = progress.week.first, let end = progress.week.last {
                            let format = Date.FormatStyle().month(.abbreviated).day()
                            Text("\(start.formatted(format)) – \(end.formatted(format)) · \(completed)/\(selected.count) done")
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Button("Edit") { editing = true }
                        .font(.subheadline.bold())
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("Edit weekly goals")
                        .accessibilityIdentifier("achievements.edit")
                }
                ForEach(selected) { goal in
                    Divider()
                    NavigationLink {
                        switch goal {
                        case .training: DailyGoalRoute.destination(.workout)
                        case .water, .trainWater: DailyGoalRoute.destination(.hydration)
                        case .nutrition: NutritionDayView()
                        default: DailyGoalRoute.destination(.learning)
                        }
                    } label: {
                        weeklyRow(goal)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("achievements.week.\(goal.rawValue)")
                }
            }
        }
    }

    private func target(_ goal: WeeklyGoal) -> Int {
        preferences.target(goal, trainingDays: progress.trainingGoal)
    }

    private func weeklyRow(_ goal: WeeklyGoal) -> some View {
        let value = progress.daysThisWeek[goal, default: 0]
        let target = target(goal)
        let done = value >= target
        let tint = done ? Theme.matcha : Theme.kin
        return HStack(spacing: 12) {
            if pirate {
                DeckSprite(slot: .crew(goal.role), size: 52)
            } else {
                goal.art.icon(42)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(goal.title).font(.subheadline.bold()).foregroundStyle(Theme.textPrimary)
                HStack(spacing: 10) {
                    ProgressView(value: Double(min(value, target)), total: Double(target)).tint(tint)
                    Text(target == 1 ? "\(value) / 1 day" : "\(value) / \(target) days")
                        .font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            Image(systemName: done ? "checkmark.circle.fill" : "chevron.right")
                .font(.subheadline.bold()).foregroundStyle(tint)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func collection(dates: [String: Date]) -> some View {
        let items = filtered(dates: dates)
        if tab == .earned && !highlights.isEmpty && category == nil && search.isEmpty {
            HStack(spacing: 12) {
                if pirate {
                    DeckSprite(slot: .coinSpin, size: 46)
                } else {
                    Image(systemName: "trophy.fill").font(.title2).foregroundStyle(Theme.kin)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(highlights.count == 1 ? "One new unlock" : "\(highlights.count) new unlocks")
                        .font(.headline)
                    if pirate {
                        let bonus = GrandLineProgress.berriesPerAchievement * highlights.count
                        Text("+\(GrandLineProgress.formatBounty(bonus)) in bounties")
                            .font(.subheadline.bold()).foregroundStyle(Theme.kin)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.inkRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("achievements.new")
        }
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.textSecondary)
            TextField("Search \(SkinWord.screenAchievements.text.lowercased())", text: $search)
                .autocorrectionDisabled().accessibilityIdentifier("achievements.search")
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(12)
        .background(Theme.inkRaised, in: RoundedRectangle(cornerRadius: 12))
        HStack {
            Menu {
                Picker("Category", selection: $category) {
                    Text("All categories").tag(nil as AchievementCategory?)
                    ForEach(AchievementCategory.allCases, id: \.self) { item in
                        Text(item.displayName).tag(Optional(item))
                    }
                }
            } label: {
                Label(category?.displayName ?? "All categories", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.subheadline.bold())
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("achievements.filter")
            Spacer()
            Text("\(items.count) shown")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
        if items.isEmpty {
            if tab == .earned && category == nil && search.isEmpty {
                ContentUnavailableView("Your first unlock awaits", systemImage: "trophy",
                    description: Text("Open Goals to pick a milestone. Your logs count automatically."))
            } else {
                ContentUnavailableView.search(text: search)
            }
        }
        ForEach(items) { item in badge(item, earned: dates[item.id]) }
    }

    private func filtered(dates: [String: Date]) -> [AchievementDefinition] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = definitions.filter { item in
            (category == nil || category == item.category)
            && (tab != .earned || dates[item.id] != nil)
            && (query.isEmpty || item.title.localizedCaseInsensitiveContains(query)
                || item.description.localizedCaseInsensitiveContains(query))
        }
        if tab == .earned {
            return matches.sorted { (dates[$0.id] ?? .distantPast) > (dates[$1.id] ?? .distantPast) }
        }
        // Surface the closest unfinished milestones first across disciplines.
        return matches.sorted { a, b in
            let wonA = dates[a.id] != nil
            let wonB = dates[b.id] != nil
            if wonA != wonB { return !wonA }
            let scoreA = Double(progress.value(for: a)) / Double(a.target)
            let scoreB = Double(progress.value(for: b)) / Double(b.target)
            if !wonA && scoreA != scoreB { return scoreA > scoreB }
            return a.target < b.target
        }
    }

    private func badge(_ item: AchievementDefinition, earned: Date?) -> some View {
        let pinned = preferences.pinnedID == item.id
        let value = progress.value(for: item)
        let tint = earned == nil ? Theme.kin : Theme.matcha
        return HStack(alignment: .top, spacing: 12) {
            if pirate && earned != nil {
                EarnedArtwork(item: item)
            } else if !pirate && earned != nil {
                DojoItem.medal.icon(44)
            } else {
                Image(systemName: item.glyph)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 42, height: 42)
                    .background(tint.opacity(0.13), in: Circle())
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.headline).foregroundStyle(Theme.textPrimary)
                if pirate, let port = item.port, earned != nil {
                    Text("\(port.sea) · Day \(port.daysNeeded)")
                        .font(.subheadline).foregroundStyle(Theme.textSecondary)
                } else {
                    Text(item.description).font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                if let earned {
                    Label(earned.formatted(date: .abbreviated, time: .omitted), systemImage: "checkmark.seal.fill")
                        .font(.caption.bold()).foregroundStyle(tint)
                } else if item.metric != .diagnostics {
                    ProgressView(value: min(1, Double(value) / Double(item.target)))
                        .tint(tint).accessibilityHidden(true)
                    Text(item.metric.counter(value, target: item.target))
                        .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if earned == nil || pinned {
                Button {
                    preferences.pin(pinned ? nil : item.id)
                } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .foregroundStyle(pinned ? Theme.kurenai : Theme.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(pinned ? "Unpin \(item.title)" : "Pin \(item.title) to Goals")
                .accessibilityIdentifier("achievements.pin.\(item.id)")
            }
        }
        .padding(.vertical, 14)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .background(Theme.inkRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.card)
                .stroke(pinned ? Theme.kin : Theme.hairline, lineWidth: 1)
        }
    }
}

private struct WeeklyGoalsEditor: View {
    @Environment(\.dismiss) private var dismiss
    let trainingGoal: Int
    let preferences: ProgressPreferences

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(WeeklyGoal.allCases) { goal in
                        let enabled = preferences.selected.contains(goal)
                        let days = preferences.target(goal, trainingDays: trainingGoal)
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle(isOn: Binding(get: { preferences.selected.contains(goal) },
                                set: { preferences.set(goal, days: $0 ? goal.defaultDays : 0) })) {
                                Label(goal.title, systemImage: goal.role.symbol)
                            }
                            .disabled(enabled && preferences.selected.count == 1)
                            .accessibilityIdentifier("achievements.toggle.\(goal.rawValue)")
                            if enabled {
                                if goal == .training {
                                    Text(days == 1 ? "1 workout day, set in Today" : "\(days) workout days, set in Today")
                                        .font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Stepper(value: Binding(get: { preferences.target(goal, trainingDays: trainingGoal) },
                                        set: { preferences.set(goal, days: $0) }), in: 1...7) {
                                        Text(days == 1 ? "1 day" : "\(days) days").font(.subheadline)
                                    }
                                    .accessibilityIdentifier("achievements.days.\(goal.rawValue)")
                                }
                            }
                        }
                    }
                } header: {
                    Text("Choose at least one goal")
                } footer: {
                    Text("Each day counts once per goal. Weeks run Monday through Sunday. Changes apply to this week and future weeks. Your earned achievements stay yours.")
                }
            }
            .navigationTitle("Weekly goals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}


/// Static medals keep a large collection cheap to scroll. Only an earned
/// port asks for the visitor sheet. The standard symbol remains a fallback.
private struct EarnedArtwork: View {
    let item: AchievementDefinition
    @State private var visitor: PortVisitor?
    private let assets = GrandLineAssets.shared

    private var slot: SpriteSlot {
        switch item.metric {
        case .activeDays: .flagWave
        case .lifts, .volume: .crew(.swordsman)
        case .workouts, .activities, .games, .custom, .swims, .meters: .hakiArmament
        case .waterEntries, .waterDays, .trainWater: .crew(.sniper)
        case .studyDays, .japanese, .minutes: .crew(.navigator)
        case .music, .guitar: .crew(.musician)
        case .coursework, .multiStudy, .insights: .crew(.archaeologist)
        case .foodDays: .crew(.cook)
        case .fasts: .crew(.helmsman)
        case .schedule, .intentions, .activeIntentions: .crew(.shipwright)
        default: .captainVictory
        }
    }

    var body: some View {
        ZStack {
            if let port = item.port {
                PortBackdrop(scenery: port.scenery)
            } else {
                LinearGradient(colors: [SeaPalette.treasureGoldLight, SeaPalette.brass],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            if let image = visitor?.portrait ?? assets.frames(for: slot).first {
                Image(uiImage: image)
                    .resizable().interpolation(.none).scaledToFit()
                    .padding(5)
            } else {
                Image(systemName: item.glyph).font(.title2).foregroundStyle(SeaPalette.navy)
            }
        }
        .frame(width: 68, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
        .task(id: "\(item.id)-\(assets.generation)") {
            visitor = nil
            guard let port = item.port,
                  let guide = assets.fileURL("visitors.json", in: GrandLineAssets.mediaFolder) else { return }
            let arrival = await PortVisitor.load(day: port.daysNeeded, guide: guide)
            if !Task.isCancelled { visitor = arrival }
        }
    }
}

private extension WeeklyGoal {
    var art: DojoItem {
        switch self {
        case .training: .weights
        case .water: .water
        case .study, .coursework: .book
        case .japanese: .lantern
        case .nutrition: .rice
        case .guitar, .music: .lotus
        case .multiStudy: .map
        case .trainStudy: .uniform
        case .trainWater: .summit
        }
    }
}
