import SwiftUI
import SwiftData

/// Transparent readiness surface (Gap 3: opaque scores). Shows the qualitative
/// verdict, the input components (HRV / resting HR / sleep) with their direction
/// vs the 7-day baseline, and one concrete load adjustment. No black-box number,
/// no false precision. Hides entirely on cold start (no Health data yet) rather
/// than inventing a score: the card shows only when the gate has a same-day
/// input to show (`RecoveryDetail.hasData`).
///
/// Today's insights stack computes the detail (`readiness(...)`) and passes it
/// in, each time the stack appears and again after a Health sync. The card
/// cannot compute it itself: with no detail yet it renders nothing, and
/// SwiftUI never runs `.task` or `.onAppear` on a view that renders nothing,
/// so the card never appeared.
@MainActor
struct RecoveryCard: View {
    let detail: RecoveryDetail

    var body: some View {
        if detail.hasData {
            card(detail)
        }
    }

    /// Today's readiness breakdown: recovery markers plus the training load
    /// before today. Nil without a profile.
    static func readiness(modelContext: ModelContext, profile: UserProfile?, asOf now: Date) -> RecoveryDetail? {
        guard let profile else { return nil }
        return RecoveryGate.withTrainingLoad(modelContext: modelContext,
                                             timezone: UserCalendar.timezone(modelContext: modelContext),
                                             asOf: now)
            .evaluateDetailed(profile: profile, asOf: now)
    }

    private func card(_ d: RecoveryDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("READINESS")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(d.headline)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tint(d.recommendation))
            }

            Text(d.reason)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                ForEach(d.components) { component in
                    componentChip(component)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: icon(d.recommendation))
                    .font(.caption)
                Text(d.loadAdjustment)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(tint(d.recommendation))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Readiness: \(d.headline). \(d.reason). \(d.loadAdjustment).")
    }

    private func componentChip(_ c: RecoveryComponent) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 3) {
                Image(systemName: arrow(c.direction))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(c.isFavorable ? .green : .orange)
                    .accessibilityHidden(true)
                Text(c.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(c.valueText)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
            if let baseline = c.baselineText {
                Text(baseline)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .dojoCardSurface()
    }

    private func tint(_ recommendation: RecoveryRecommendation) -> Color {
        switch recommendation {
        case .normal:    return .green
        case .downgrade: return .orange
        case .rest:      return .red
        }
    }

    private func icon(_ recommendation: RecoveryRecommendation) -> String {
        switch recommendation {
        case .normal:    return "checkmark.circle.fill"
        case .downgrade: return "arrow.down.circle.fill"
        case .rest:      return "bed.double.fill"
        }
    }

    private func arrow(_ direction: RecoveryComponent.Direction) -> String {
        switch direction {
        case .up:   return "arrow.up"
        case .down: return "arrow.down"
        case .flat: return "minus"
        }
    }
}

// MARK: - Watch readings

/// One day's Apple Watch readings, copied out of its DailyLog so the
/// comparison below is plain values.
struct WatchDay: Equatable, Sendable {
    var hrv: Double?
    var restingHR: Int?
    var sleepHours: Double?
    var respiratoryRate: Double?
    var oxygenPercent: Double?
    var wristTemperatureC: Double?
    var steps: Int?
    var daylightMinutes: Int?

    init(hrv: Double? = nil, restingHR: Int? = nil, sleepHours: Double? = nil,
         respiratoryRate: Double? = nil, oxygenPercent: Double? = nil,
         wristTemperatureC: Double? = nil, steps: Int? = nil, daylightMinutes: Int? = nil) {
        self.hrv = hrv
        self.restingHR = restingHR
        self.sleepHours = sleepHours
        self.respiratoryRate = respiratoryRate
        self.oxygenPercent = oxygenPercent
        self.wristTemperatureC = wristTemperatureC
        self.steps = steps
        self.daylightMinutes = daylightMinutes
    }

    init(log: DailyLog) {
        self.init(hrv: log.hrvRmssd, restingHR: log.restingHR, sleepHours: log.sleepHours,
                  respiratoryRate: log.respiratoryRate, oxygenPercent: log.oxygenSaturationPercent,
                  wristTemperatureC: log.wristTemperatureCelsius, steps: log.stepCount,
                  daylightMinutes: log.timeInDaylightMinutes)
    }
}

/// One tile: today's value and, when there is one, the 7-day average.
struct WatchReading: Identifiable, Equatable, Sendable {
    var id: String { label }
    let label: String
    let value: String
    let comparison: String?
}

enum WatchReadings {
    /// Today's readings in a fixed order, each beside the average of the
    /// earlier days that have one. A reading missing today is left out.
    /// Wrist temperature shows only as a change from the average, the way
    /// Health shows it.
    static func make(today: WatchDay, history: [WatchDay]) -> [WatchReading] {
        var readings: [WatchReading] = []
        func add(_ label: String, _ value: Double?, _ past: [Double], _ format: (Double) -> String) {
            guard let value else { return }
            readings.append(WatchReading(label: label, value: format(value),
                                         comparison: mean(past).map { "7-day avg \(format($0))" }))
        }
        add("HRV", today.hrv, history.compactMap(\.hrv)) { "\(Int($0.rounded())) ms" }
        add("Resting heart rate", today.restingHR.map(Double.init), history.compactMap(\.restingHR).map(Double.init)) {
            "\(Int($0.rounded())) bpm"
        }
        add("Sleep", today.sleepHours, history.compactMap(\.sleepHours), sleepText)
        add("Respiratory rate", today.respiratoryRate, history.compactMap(\.respiratoryRate)) {
            String(format: "%.1f br/min", $0)
        }
        add("Blood oxygen", today.oxygenPercent, history.compactMap(\.oxygenPercent)) { "\(Int($0.rounded()))%" }
        if let temp = today.wristTemperatureC, let average = mean(history.compactMap(\.wristTemperatureC)) {
            let changeF = (temp - average) * 9 / 5
            readings.append(WatchReading(label: "Wrist temperature",
                                         value: String(format: "%+.1f°F", changeF),
                                         comparison: "vs your 7-day avg"))
        }
        add("Steps", today.steps.map(Double.init), history.compactMap(\.steps).map(Double.init)) {
            Int($0.rounded()).formatted()
        }
        add("Daylight", today.daylightMinutes.map(Double.init), history.compactMap(\.daylightMinutes).map(Double.init)) {
            "\(Int($0.rounded())) min"
        }
        return readings
    }

    static func sleepText(_ hours: Double) -> String {
        let minutes = Int((hours * 60).rounded())
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

/// Today's Apple Watch readings beside their 7-day averages, on Today, so
/// they don't need Health to read. Renders nothing until Health has synced
/// at least one of them for today.
@MainActor
struct WatchReadingsCard: View {
    @Query private var logs: [DailyLog]
    let now: Date

    init(now: Date) {
        self.now = now
        let day = Calendar.current.startOfDay(for: now)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? now
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: day) ?? day
        _logs = Query(filter: #Predicate<DailyLog> { $0.date >= weekAgo && $0.date < tomorrow && $0.supersededAt == nil },
                      sort: \DailyLog.date)
    }

    private var readings: [WatchReading] {
        let calendar = Calendar.current
        let today = logs.last { calendar.isDate($0.date, inSameDayAs: now) }
        guard let today else { return [] }
        let history = logs.filter { !calendar.isDate($0.date, inSameDayAs: now) }.map(WatchDay.init(log:))
        return WatchReadings.make(today: WatchDay(log: today), history: history)
    }

    var body: some View {
        let items = readings
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                SectionEyebrow(title: "FROM YOUR WATCH", tint: Theme.kurenai)
                Text("Today, next to your last 7 days.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading),
                                    GridItem(.flexible(), alignment: .topLeading)],
                          alignment: .leading, spacing: Theme.Space.m) {
                    ForEach(items) { tile($0) }
                }
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dojoCardSurface()
            .accessibilityIdentifier("today.watchReadings")
        }
    }

    private func tile(_ reading: WatchReading) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(reading.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
            Text(reading.value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(Theme.textPrimary)
            if let comparison = reading.comparison {
                Text(comparison)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    // swiftlint:disable force_try
    let container = try! ModelContainer(
        for: AppSchema.schema(),
        configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    )
    let context = container.mainContext
    let profile = UserProfile()
    context.insert(profile)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = .current
    // Seed a few days of HK signals so the card has data to render.
    for i in 0..<5 {
        let log = DailyLog(date: cal.date(byAdding: .day, value: -i, to: Date())!)
        log.hrvRmssd = i == 0 ? 42 : 58
        log.restingHR = i == 0 ? 56 : 50
        log.sleepHours = i == 0 ? 5.2 : 7.4
        context.insert(log)
    }
    let detail = RecoveryCard.readiness(modelContext: context, profile: profile, asOf: Date())!
    return List {
        RecoveryCard(detail: detail)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }
    .modelContainer(container)
    // swiftlint:enable force_try
}
