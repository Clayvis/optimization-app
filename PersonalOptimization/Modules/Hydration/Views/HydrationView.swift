import SwiftUI
import SwiftData
import Charts
import UIKit

/// The Water tab. Holds the day on screen and rolls it over at midnight and
/// when the app comes back to the foreground, so the tab never shows
/// yesterday as today. The day's queries are built for that day.
struct HydrationView: View {
    var embedded = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var day = Calendar.current.startOfDay(for: Date())
    /// Bumped each time the app becomes active, so the pace and totals are
    /// reread even on the same day.
    @State private var wake = 0

    var body: some View {
        HydrationDayView(wake: wake, embedded: embedded)
            // A new day rebuilds the screen and its day-bounded queries.
            .id(day)
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                wake &+= 1
                rollDay()
            }
            // UIKit posts this on the main thread at midnight and when the
            // time zone or clock changes.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                wake &+= 1
                rollDay()
            }
    }

    private func rollDay() {
        let today = Calendar.current.startOfDay(for: Date())
        if today != day { day = today }
    }

    static let defaultQuickPicksCSV = "4,8,12,16,20,24,32"

    /// The header over today's total: the user's own choice for today, else
    /// the day type from their schedule (HydrationTargetsOz.followingSchedule).
    static func dayLabel(_ type: DayType, choice: DailyLogStore.DayChoice? = nil) -> String {
        HydrationDayView.dayLabel(type, choice: choice)
    }
}

private struct HydrationDayView: View {
    let wake: Int
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @State private var service: HydrationService?
    @State private var refreshTrigger = 0
    /// Today's numbers, history and entries, read from SwiftData when a log
    /// or sync changes them, not on every render (a keystroke in the custom
    /// amount field used to rerun every fetch).
    @State private var snapshot: HydrationSnapshot?

    @State private var customAmount: Double = 0
    @State private var customUnit: HydrationUnit = .oz
    @State private var customBeverage: BeverageType = .water
    @State private var editingEntry: HydrationEntry?
    @State private var celebrationTrigger = 0
    @State private var actionError: String?

    /// Live effort records for the days on screen (today and the 7-day
    /// history): the target follows today's training as soon as a workout is
    /// saved or arrives from the watch. Bounded, since history is kept forever.
    @Query private var effortRecords: [WorkoutEffortRecord]

    /// Recent day rows, so a total changed by sync or a reconcile redraws the screen.
    @Query private var recentLogs: [DailyLog]

    @State private var showAllEntries = false

    let embedded: Bool

    init(wake: Int, embedded: Bool) {
        self.embedded = embedded
        self.wake = wake
        let since = Calendar.current.date(byAdding: .day, value: -2, to: Date()) ?? .distantPast
        _recentLogs = Query(filter: #Predicate<DailyLog> { $0.date >= since })
        let effortSince = Calendar.current.date(byAdding: .day, value: -9, to: Date()) ?? .distantPast
        _effortRecords = Query(filter: #Predicate<WorkoutEffortRecord> {
            $0.supersededAt == nil && $0.startDate >= effortSince
        })
    }

    /// Changes whenever a recent day total or a recorded workout changes.
    private var syncSignature: [Double] {
        [recentLogs.reduce(0) { $0 + $1.waterOz },
         effortRecords.reduce(0) { $0 + $1.load },
         Double(effortRecords.count)]
    }

    enum HydrationUnit: String, CaseIterable, Identifiable {
        case oz, mL
        var id: String { rawValue }
    }

    /// Millilitres for people who chose metric; storage stays in ounces.
    private var metric: Bool { profiles.first?.usesMetric == true }

    private var quickPicks: [Double] {
        let csv = profiles.first?.hydrationQuickPicksOzCSV ?? HydrationView.defaultQuickPicksCSV
        // A metric user who never edited the imperial presets gets glass and
        // bottle sizes in millilitres instead of 118, 237, 355 mL...
        if metric && csv == HydrationView.defaultQuickPicksCSV { return WaterUnits.metricPresetsOz }
        return HydrationService.parseQuickPicksCSV(csv)
    }

    private var screen: some View {
        content
            .navigationTitle(SkinWord.screenHydration.text)
            .scrollContentBackground(.hidden)
            .background(DojoBackground())
    }

    var body: some View {
        Group {
            if embedded { screen } else { NavigationStack { screen } }
        }
        .task {
            loadService()
            if metric { customUnit = .mL }
        }
        .appHaptic(.increase, trigger: celebrationTrigger)
        .sheet(item: $editingEntry) { entry in
            if let service {
                HydrationEntryEditSheet(entry: entry, service: service, metric: metric) {
                    refreshTrigger += 1
                }
                .presentationSizing(.form)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let service {
            mainContent(service: service)
        } else {
            ProgressView()
        }
    }

    @ViewBuilder
    private func mainContent(service: HydrationService) -> some View {
        // The first render reads synchronously; the task below rereads when a
        // log, an edit or a sync changes the inputs.
        let snap = snapshot ?? HydrationSnapshot.make(service: service, at: Date(), metric: metric)

        ScrollView {
            VStack(spacing: 16) {
                if let actionError {
                    ErrorBanner(message: actionError) { self.actionError = nil }
                }

                progressCard(service: service, intake: snap.intake, target: snap.target, dayType: snap.dayType,
                             choice: snap.choice, trainingNote: snap.trainingNote, electrolytes: snap.electrolytes)

                // A clock tick must not fetch the seven-day history again.
                TimelineView(.periodic(from: .now, by: 60)) { tick in
                    paceCard(intake: snap.intake, target: snap.target, now: tick.date)
                }

                quickLogCard(service: service)

                customLogCard(service: service)

                recentEntriesCard(service: service, entries: snap.entries)

                historyCard(days: snap.history)
            }
            .padding()
        }
        .readableWidth()
        .onReceive(NotificationCenter.default.publisher(for: .dailyLogsRecomputed)) { _ in
            refreshTrigger &+= 1
        }
        .task(id: HydrationRefreshKey(trigger: refreshTrigger, wake: wake, signature: syncSignature, metric: metric)) {
            snapshot = HydrationSnapshot.make(service: service, at: Date(), metric: metric)
        }
    }

    @ViewBuilder
    private func progressCard(service: HydrationService, intake: Double, target: ClosedRange<Double>,
                              dayType: DayType, choice: DailyLogStore.DayChoice?,
                              trainingNote: String?, electrolytes: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // The day type is the user's to change: rest a scheduled
            // training day, or train on a scheduled rest day.
            Menu {
                Button("Training day", systemImage: "figure.strengthtraining.traditional") {
                    saveDayChoice(.train, service: service)
                }
                Button("Rest day", systemImage: "leaf") { saveDayChoice(.rest, service: service) }
            } label: {
                Label(Self.dayLabel(dayType, choice: choice), systemImage: "chevron.up.chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Today is \(Self.dayLabel(dayType, choice: choice).lowercased()). Change")
            .accessibilityIdentifier("hydration.dayType")

            HStack(alignment: .lastTextBaseline) {
                Text("\(WaterUnits.value(intake, metric: metric))")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(WaterUnits.unit(metric: metric))
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing) {
                    Text("Target")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(WaterUnits.value(target.lowerBound, metric: metric))–\(WaterUnits.text(target.upperBound, metric: metric))")
                        .font(.subheadline.weight(.medium))
                }
            }

            ProgressView(value: min(max(0, intake) / max(1, target.lowerBound), 1.0))
                .tint(progressTint(intake: intake, target: target))

            if let trainingNote {
                Label(trainingNote, systemImage: "figure.strengthtraining.traditional")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("hydration.trainingAdjustment")
            }
            if electrolytes > 0 {
                Label("\(electrolytes) electrolyte drink\(electrolytes == 1 ? "" : "s") today",
                      systemImage: "bolt.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("hydration.electrolytes")
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    @ViewBuilder
    private func paceCard(intake: Double, target: ClosedRange<Double>, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let hourFraction = currentDayFraction(now: now)
            let idealAtNow = target.lowerBound * hourFraction
            let delta = intake - idealAtNow

            if GrandLineSkin.isActive {
                HStack(spacing: 12) {
                    SpriteAnimationView(slot: GrandLineCaptain.waterSlot(
                        intake: intake, goal: target.lowerBound, expected: idealAtNow
                    ))
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Water pace").font(.caption.bold()).foregroundStyle(.secondary)
                        if intake >= target.lowerBound {
                            Text("Daily goal reached").font(.headline)
                        } else {
                            Text("\(WaterUnits.text(target.lowerBound - intake, metric: metric)) to goal")
                                .font(.headline).monospacedDigit()
                        }
                    }
                }
                .accessibilityIdentifier("grandLine.water")
            } else {
                HStack(spacing: 12) {
                    if let profile = profiles.first, profile.mascotEnabled {
                        MascotView(state: intake >= target.lowerBound ? .proud : delta < 0 ? .thirsty : .neutral,
                                   variant: profile.dojoCompanion)
                            .frame(width: 60, height: 60).accessibilityHidden(true)
                    } else {
                        DojoItem.water.icon(48)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        SectionEyebrow(title: "Water pace", tint: Theme.ai)
                        if intake >= target.lowerBound {
                            Text("Daily goal reached").font(.headline)
                        } else {
                            Text("\(WaterUnits.text(target.lowerBound - intake, metric: metric)) to goal")
                                .font(.headline).monospacedDigit()
                        }
                    }
                }
            }

            HStack {
                Text(delta >= 0 ? "Ahead by \(WaterUnits.text(abs(delta), metric: metric))"
                                : "Behind by \(WaterUnits.text(abs(delta), metric: metric))")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.skin(delta >= 0 ? Theme.matcha : Theme.kin, delta >= 0 ? .green : .orange))
                Spacer()
                Text("By now: \(WaterUnits.text(idealAtNow, metric: metric))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // The dot stays on the chart: before 6 AM it sits at the left
            // edge, after 10 PM at the right, and the scale grows to fit an
            // intake past the target.
            let yMax = max(max(target.upperBound, intake) * 1.1, 1)
            Chart {
                LineMark(x: .value("Hour", 6), y: .value("Pace", 0))
                LineMark(x: .value("Hour", 22), y: .value("Pace", target.lowerBound))
                    .foregroundStyle(.secondary)
                PointMark(
                    x: .value("Now", min(max(currentJSTHour(now), 6), 22)),
                    y: .value("Intake", min(max(intake, 0), yMax))
                )
                .foregroundStyle(Theme.skin(delta >= 0 ? Theme.matcha : Theme.kin, delta >= 0 ? .green : .orange))
                .symbolSize(120)
            }
            .adaptiveChartHeight(120, aspectRatio: 3)
            .chartYAxis(.hidden)
            .chartXScale(domain: 6...22)
            .chartYScale(domain: 0...yMax)
            .chartPlotStyle { plot in plot.clipped() }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    @ViewBuilder
    private func quickLogCard(service: HydrationService) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Quick log")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Beverage", selection: $customBeverage) {
                    ForEach(BeverageType.allCases, id: \.rawValue) { b in
                        Text(b.displayName).tag(b)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel("Beverage type")
            }

            let columns = [GridItem(.adaptive(minimum: 64), spacing: 8)]
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(quickPicks, id: \.self) { oz in
                    Button {
                        recordDrink {
                            _ = try service.logBeverage(amountOz: oz, beverageType: customBeverage)
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Text("\(WaterUnits.value(oz, metric: metric))")
                                .font(.title3.weight(.bold))
                            Text(WaterUnits.unit(metric: metric))
                                .font(.caption2)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .dojoCardSurface()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Log \(WaterUnits.text(oz, metric: metric)) of \(customBeverage.displayName)")
                    .accessibilityIdentifier(metric ? "hydration.quick.\(WaterUnits.value(oz, metric: true))mL"
                                                    : "hydration.quick.\(Int(oz))")
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    @ViewBuilder
    private func customLogCard(service: HydrationService) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Custom amount")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                DecimalField("Amount", value: $customAmount, zeroIsEmpty: true)
                    .keyboardType(.decimalPad)
                    .padding(8)
                    .dojoCardSurface()
                Picker("Unit", selection: $customUnit) {
                    Text("oz").tag(HydrationUnit.oz)
                    Text("mL").tag(HydrationUnit.mL)
                }
                .pickerStyle(.segmented)
                .frame(width: 110)
                Button {
                    logCustom(service: service)
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.borderedProminent)
                .disabled(customAmount <= 0)
                .accessibilityLabel("Log custom amount")
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    @ViewBuilder
    private func recentEntriesCard(service: HydrationService, entries: [HydrationEntry]) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Today's log")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Tap to edit · touch and hold to delete")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                // The newest eight show at first; every drink today stays
                // reachable for editing.
                ForEach(showAllEntries ? Array(entries) : Array(entries.prefix(Self.collapsedEntryCount)),
                        id: \.persistentModelID) { entry in
                    Button {
                        editingEntry = entry
                    } label: {
                        HStack {
                            Image(systemName: iconFor(beverage: entry.beverageType))
                                .foregroundStyle(colorFor(beverage: entry.beverageType))
                            Text("\(WaterUnits.text(entry.amountOz, metric: metric)) · \(entry.beverageType.displayName)")
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(entry.date.formatted(date: .omitted, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // Rows sit in a VStack inside a ScrollView, where
                    // swipeActions does nothing (it needs a List row).
                    .contextMenu {
                        Button(role: .destructive) {
                            do {
                                try service.deleteEntry(entry)
                                actionError = nil
                            } catch {
                                actionError = "Couldn't delete the drink. \(error.localizedDescription)"
                            }
                            refreshTrigger += 1
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
                if entries.count > Self.collapsedEntryCount {
                    Button(showAllEntries ? "Show fewer" : "Show all \(entries.count)") {
                        showAllEntries.toggle()
                    }
                    .font(.footnote.weight(.semibold))
                    .accessibilityIdentifier("hydration.showAllEntries")
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .dojoCardSurface()
        }
    }

    /// The last 7 days against each day's target, so a dry stretch shows
    /// before it costs a workout. The same numbers go to the coach.
    @ViewBuilder
    private func historyCard(days: [HydrationService.DaySummary]) -> some View {
        let logged = days.filter { $0.intakeOz > 0 }
        if !logged.isEmpty {
            let average = logged.map(\.intakeOz).reduce(0, +) / Double(logged.count)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Last 7 days")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("On target \(days.filter(\.met).count) of \(days.count) · avg \(WaterUnits.text(average, metric: metric))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(days) { day in
                    HStack(spacing: 8) {
                        Text(dayFormatter.string(from: day.day))
                            .font(.subheadline)
                            .frame(width: 44, alignment: .leading)
                        ProgressView(value: min(day.intakeOz / max(day.targetMinOz, 1), 1.0))
                            .tint(day.met ? .green : .orange)
                        Text("\(WaterUnits.value(day.intakeOz, metric: metric))/\(WaterUnits.value(day.targetMinOz, metric: metric))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 64, alignment: .trailing)
                        Image(systemName: day.trained ? "figure.run" : "bed.double")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .frame(width: 16)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(dayFormatter.string(from: day.day)): \(WaterUnits.value(day.intakeOz, metric: metric)) of \(WaterUnits.text(day.targetMinOz, metric: metric))"
                                        + (day.trained ? ", training day" : ""))
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .dojoCardSurface()
            .accessibilityIdentifier("hydration.history")
        }
    }

    /// Saves today's rest-or-train choice; Today's workout card follows it.
    private func saveDayChoice(_ choice: DailyLogStore.DayChoice, service: HydrationService) {
        do {
            try service.setDayChoice(choice, for: Date())
            actionError = nil
            refreshTrigger += 1
            NotificationCenter.default.post(name: .userStateChanged, object: nil)
        } catch {
            actionError = "Couldn't save today's choice. \(error.localizedDescription)"
        }
    }

    /// The header over today's total: the user's own choice for today, else
    /// the day type from their schedule (HydrationTargetsOz.followingSchedule).
    static func dayLabel(_ type: DayType, choice: DailyLogStore.DayChoice? = nil) -> String {
        switch choice {
        case .rest?: return "REST DAY"
        case .train?: return "TRAINING DAY"
        case nil: break
        }
        switch type {
        case .rest: return "REST DAY"
        case .lift: return "TRAINING ON YOUR SCHEDULE"
        case .basketball: return "BASKETBALL ON YOUR SCHEDULE"
        case .swim: return "SWIM ON YOUR SCHEDULE"
        }
    }

    private var dayFormatter: DateFormatter {
        let f = DateFormatter()
        f.timeZone = TimeZone.current
        f.dateFormat = "EEE"
        return f
    }

    /// Rows in Today's log before "Show all".
    static let collapsedEntryCount = 8

    private func logCustom(service: HydrationService) {
        let amount = customAmount
        guard amount > 0 else { return }
        let unit = customUnit
        let beverage = customBeverage
        let logged = recordDrink {
            switch unit {
            case .oz: _ = try service.logBeverage(amountOz: amount, beverageType: beverage)
            case .mL: _ = try service.logBeverage(amountML: amount, beverageType: beverage)
            }
        }
        if logged { customAmount = 0 }
    }

    /// Runs a drink log; confirms it only when it saved, else shows why.
    @discardableResult
    private func recordDrink(_ write: () throws -> Void) -> Bool {
        do {
            try write()
            actionError = nil
            refreshTrigger += 1
            celebrationTrigger += 1
            LogFeedbackCenter.shared.confirm(IdentityCopy.hydrationLogged)
            return true
        } catch {
            actionError = "Couldn't log the drink. \(error.localizedDescription)"
            refreshTrigger += 1
            return false
        }
    }

    private func iconFor(beverage: BeverageType) -> String {
        switch beverage {
        case .water: return "drop.fill"
        case .coffee: return "cup.and.saucer.fill"
        case .tea: return "leaf.fill"
        case .electrolyte: return "bolt.fill"
        case .other: return "drop.halffull"
        }
    }

    private func colorFor(beverage: BeverageType) -> Color {
        switch beverage {
        case .water: return .blue
        case .coffee: return .brown
        case .tea: return .green
        case .electrolyte: return .yellow
        case .other: return .gray
        }
    }

    private func progressTint(intake: Double, target: ClosedRange<Double>) -> Color {
        if intake >= target.lowerBound { return .green }
        if intake >= target.lowerBound * 0.5 { return .yellow }
        return .orange
    }

    private func currentDayFraction(now: Date) -> Double {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        return HydrationRules.paceFraction(at: now, calendar: cal)
    }

    private func currentJSTHour(_ date: Date) -> Double {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        let comps = cal.dateComponents([.hour, .minute], from: date)
        return Double(comps.hour ?? 0) + Double(comps.minute ?? 0) / 60
    }

    /// The shared factory: the user's calendar, and the placeholder targets
    /// (logged) if the bundled config cannot be read, so logging never stops.
    private func loadService() {
        if service == nil {
            service = HydrationService.forUser(modelContext: modelContext)
        }
    }
}

/// Task id for rereading the hydration snapshot.
private struct HydrationRefreshKey: Hashable {
    let trigger: Int
    let wake: Int
    let signature: [Double]
    let metric: Bool
}

/// What the hydration screen shows for one moment: the same service reads
/// the screen made on every render, taken once per change.
private struct HydrationSnapshot {
    let dayType: DayType
    let choice: DailyLogStore.DayChoice?
    let target: ClosedRange<Double>
    let trainingNote: String?
    let intake: Double
    let electrolytes: Int
    let history: [HydrationService.DaySummary]
    /// Today's entries, newest first.
    let entries: [HydrationEntry]

    @MainActor
    static func make(service: HydrationService, at now: Date, metric: Bool = false) -> HydrationSnapshot {
        let trainingOz = service.trainingAdjustmentOz(for: now)
        let target = service.targetRange(for: now, trainingAdjustmentOz: trainingOz)
        let trainingNote = HydrationRules.trainingNote(
            adjustmentOz: trainingOz,
            raisedTarget: target.lowerBound > service.dayTypeRange(for: now).lowerBound,
            metric: metric
        )
        return HydrationSnapshot(dayType: service.dayType(for: now),
                                 choice: service.dayChoice(for: now),
                                 target: target,
                                 trainingNote: trainingNote,
                                 intake: service.intakeForDay(of: now),
                                 electrolytes: service.electrolyteCount(for: now),
                                 history: service.recentDays(7, asOf: now),
                                 entries: service.entriesForDay(of: now))
    }
}

/// Editor for a single HydrationEntry. Lets the user fix mis-entered amounts
/// or change the beverage type retroactively. Delete is also exposed here,
/// beside the row's touch-and-hold menu.
private struct HydrationEntryEditSheet: View {
    @Bindable var entry: HydrationEntry
    let service: HydrationService
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draftAmount: Double
    @State private var draftBeverage: BeverageType
    @State private var error: String?

    private let metric: Bool

    init(entry: HydrationEntry, service: HydrationService, metric: Bool, onChange: @escaping () -> Void) {
        self.metric = metric
        self.entry = entry
        self.service = service
        self.onChange = onChange
        _draftAmount = State(initialValue: WaterUnits.editAmount(entry.amountOz, metric: metric))
        _draftBeverage = State(initialValue: entry.beverageType)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Amount") {
                    HStack {
                        DecimalField("Amount", value: $draftAmount)
                            .keyboardType(.decimalPad)
                        Text(WaterUnits.unit(metric: metric)).foregroundStyle(.secondary)
                    }
                    Stepper(metric ? "Adjust by 25 mL" : "Adjust by 1 oz", value: $draftAmount,
                            in: 0...(metric ? 200 * WaterUnits.mlPerOz : 200), step: metric ? 25 : 1)
                        .labelsHidden()
                }
                Section("Beverage") {
                    Picker("Type", selection: $draftBeverage) {
                        ForEach(BeverageType.allCases, id: \.rawValue) { b in
                            Text(b.displayName).tag(b)
                        }
                    }
                    .pickerStyle(.menu)
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(.red).font(.footnote)
                    }
                }
                Section {
                    Button(role: .destructive) {
                        do {
                            try service.deleteEntry(entry)
                            onChange()
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    } label: {
                        Label("Delete this entry", systemImage: "trash")
                    }
                }
            }
            .navigationTitle("Edit hydration")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try service.updateEntry(entry,
                                                    newAmountOz: WaterUnits.editedOunces(
                                                        draftAmount, original: entry.amountOz, metric: metric
                                                    ),
                                                    newBeverageType: draftBeverage)
                            onChange()
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                    .disabled(!draftAmount.isFinite || draftAmount <= 0)
                }
            }
        }
    }
}

#Preview {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])
    return HydrationView().modelContainer(container)
}
