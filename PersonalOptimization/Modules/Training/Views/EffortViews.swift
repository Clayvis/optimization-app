import SwiftUI
import SwiftData
import Charts

// Effort and training-load building blocks: the optional 1-10 rating in each
// session's end flow, the heart-rate zone bar and effort line on session
// rows, and the InBody Coach's training-load section.

/// Optional 1-10 rating on Apple's workout effort scale. Unset by default;
/// leaving it unset is fine (the load then comes from heart rate or the
/// activity's typical effort).
struct EffortRatingPicker: View {
    @Binding var effort: Int?
    let identifier: String

    var body: some View {
        Picker(selection: $effort) {
            Text("Not rated").tag(Int?.none)
            ForEach(1...10, id: \.self) { value in
                Text("\(value), \(TrainingLoad.effortLabel(Double(value)))").tag(Int?.some(value))
            }
        } label: {
            Label("Effort", systemImage: "gauge.with.dots.needle.67percent")
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier(identifier)
        .accessibilityHint("Optional. 1 is easy, 10 is all out.")
    }
}

/// The rating as its own form section, placed just above a session's End button.
struct EffortRatingSection: View {
    @Binding var effort: Int?
    let identifier: String

    var body: some View {
        Section {
            EffortRatingPicker(effort: $effort, identifier: identifier)
        } header: {
            Text("How hard was it?")
        } footer: {
            Text("Optional. 1 is easy, 10 is all out. Your rating sets this workout's training load.")
        }
    }
}

/// Five heart-rate zones as one thin proportional bar, zone 1 to zone 5.
struct HeartRateZoneBar: View {
    let zoneSeconds: [Double]

    private static let colors: [Color] = [.blue, .green, .yellow, .orange, .red]
    private static let spacing: CGFloat = 1

    var body: some View {
        let fractions = TrainingLoadPresentation.zoneFractions(zoneSeconds)
        let shown = fractions.indices.filter { fractions[$0] > 0 }
        GeometryReader { proxy in
            let usable = max(0, proxy.size.width - Self.spacing * CGFloat(max(0, shown.count - 1)))
            HStack(spacing: Self.spacing) {
                ForEach(shown, id: \.self) { index in
                    Rectangle()
                        .fill(Self.colors[index % Self.colors.count])
                        .frame(width: usable * fractions[index])
                }
            }
        }
        .frame(height: 6)
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heart-rate zones: \(TrainingLoad.zoneSummary(zoneSeconds))")
    }
}

/// Effort and heart rate under a session row, with the zone bar when the
/// record has zone time.
struct SessionEffortSummary: View {
    let line: String
    let zoneSeconds: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(line)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            if TrainingLoadPresentation.hasZoneTime(zoneSeconds) {
                HeartRateZoneBar(zoneSeconds: zoneSeconds)
                    .frame(maxWidth: 180)
            }
        }
    }
}

extension View {
    /// Keeps a session's Health polling tied to the screen: it stops when the
    /// screen disappears and restarts when it comes back (tab switch, push
    /// and pop, a fold that rebuilds the hierarchy). `begin()` is idempotent.
    func liveWorkoutMetricsPolling(_ metrics: LiveWorkoutMetrics?) -> some View {
        onAppear { metrics?.begin() }
            .onDisappear { metrics?.end() }
    }
}

// MARK: - InBody Coach: training load

/// Weekly training load for the last 8 weeks, this week's load against the
/// usual, and a note when strength workouts recorded on the watch (or
/// imported from Health) have no logged sets, since growth guidance only
/// reads logged sets.
struct TrainingLoadSection: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<WorkoutEffortRecord> { $0.supersededAt == nil },
           sort: \WorkoutEffortRecord.startDate)
    private var records: [WorkoutEffortRecord]
    @Query(sort: \LiftSession.date, order: .reverse)
    private var lifts: [LiftSession]

    static let weeks = 8

    var body: some View {
        let now = Date()
        let calendar = UserCalendar.current(modelContext: modelContext)
        let window = TrainingLoadPresentation.weeklyWindow(weeks: Self.weeks, asOf: now, calendar: calendar)
        let live = WorkoutEffortService.collapsingDuplicates(records.filter { $0.startDate >= window.start })
        let weekly = TrainingLoadPresentation.weeklyLoads(
            daily: TrainingLoad.dailyLoads(live.map { TrainingLoad.SessionLoad(start: $0.startDate, load: $0.load) },
                                           calendar: calendar),
            weeks: Self.weeks, asOf: now, calendar: calendar)
        let sessions = live.map { TrainingLoad.SessionLoad(start: $0.startDate, load: $0.load) }
        let historyStart = WorkoutEffortService.historyStart(of: records)
        let summary = TrainingLoad.summary(sessions: sessions, asOf: now, calendar: calendar, historyStart: historyStart)
        // The comparison words follow Today's recovery verdict (window ending yesterday).
        let readiness = TrainingLoad.summary(sessions: sessions, asOf: now, calendar: calendar,
                                             includeToday: false, historyStart: historyStart)
        let unlogged = TrainingLoadPresentation.unloggedStrengthLine(count: unloggedStrengthCount(live, asOf: now, calendar: calendar))

        Section("Training load") {
            if weekly.contains(where: { $0.load > 0 }) {
                if let line = TrainingLoadPresentation.weekLine(summary, readiness: readiness) {
                    Text(line).font(.subheadline.weight(.medium))
                }
                Chart(weekly, id: \.weekStart) { week in
                    BarMark(x: .value("Week", week.weekStart, unit: .weekOfYear),
                            y: .value("Load", week.load))
                        .foregroundStyle(Theme.kurenai)
                }
                .adaptiveChartHeight(150)
                .accessibilityLabel("Weekly training load for the last \(Self.weeks) weeks")
                Text("Weekly load is effort (1-10) times minutes for every workout with an effort record.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Finish a workout in the app or on your watch to see your weekly training load.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let unlogged {
                Label(unlogged, systemImage: "applewatch")
                    .font(.subheadline)
                    .accessibilityIdentifier("inbody.unloggedStrength")
            }
        }
    }

    private func unloggedStrengthCount(_ live: [WorkoutEffortRecord], asOf: Date, calendar: Calendar) -> Int {
        let since = calendar.date(byAdding: .day, value: -TrainingLoadPresentation.unloggedStrengthLookbackDays,
                                  to: calendar.startOfDay(for: asOf)) ?? asOf
        let strength = live.filter { $0.activity == .lift && $0.origin != .phone && $0.startDate >= since }
        guard !strength.isEmpty else { return 0 }
        let earliest = strength.map(\.startDate).min()?.addingTimeInterval(-TrainingLoadPresentation.loggedLiftMargin) ?? since
        let logged = lifts.filter { $0.date >= earliest }.map { lift in
            TrainingLoadPresentation.LoggedLift(sessionRef: lift.sessionID?.uuidString, date: lift.date,
                                                setCount: (lift.exercises ?? []).reduce(0) { $0 + ($1.sets ?? []).count })
        }
        return TrainingLoadPresentation.unloggedStrengthCount(
            records: strength.map { TrainingLoadPresentation.StrengthRecord(start: $0.startDate, end: $0.endDate,
                                                                            origin: $0.origin, sessionRef: $0.sessionRef) },
            lifts: logged, asOf: asOf, calendar: calendar)
    }
}
