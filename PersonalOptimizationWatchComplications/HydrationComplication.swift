import WidgetKit
import SwiftUI
import SwiftData

/// Hydration progress complication. Surfaces today's intake vs the day's
/// target as a circular ring + corner glyph + inline text. Reload-on-write
/// is event-driven: the watch app reloads this kind after a water log, a
/// saved workout and a sync from the phone (`WatchComplications`).
/// This complication itself uses a 30-min timeline cadence as the safe
/// fallback when no reload event fires.
struct HydrationComplicationEntry: TimelineEntry, Sendable {
    let date: Date
    let progress: Double           // 0...1
    let intakeOz: Double
    let targetOz: Double
    /// Millilitres for people who chose metric; storage stays in ounces.
    var metric: Bool = false
    /// No profile on this Watch yet (the iPhone's first snapshot has not
    /// arrived), or its store could not open: no numbers to show.
    var needsPhone: Bool = false

    var intakeValue: Int { WaterUnits.value(intakeOz, metric: metric) }
    var targetValue: Int { WaterUnits.value(targetOz, metric: metric) }
    var unit: String { WaterUnits.unit(metric: metric) }
}

struct HydrationTimelineProvider: TimelineProvider {

    func placeholder(in context: Context) -> HydrationComplicationEntry {
        HydrationComplicationEntry(date: Date(), progress: 0.5, intakeOz: 32, targetOz: 64)
    }

    func getSnapshot(in context: Context, completion: @escaping (HydrationComplicationEntry) -> Void) {
        let entry = MainActor.assumeIsolated { Self.makeEntry(at: Date()) }
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HydrationComplicationEntry>) -> Void) {
        let entries: [HydrationComplicationEntry] = MainActor.assumeIsolated {
            let now = Date()
            // Sparse 30-min ticks for the rest of the day; reloads after a
            // log will refresh on demand.
            return stride(from: TimeInterval(0), through: 12 * 3600, by: 30 * 60)
                .map { Self.makeEntry(at: now.addingTimeInterval($0)) }
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    @MainActor
    static func makeEntry(at date: Date) -> HydrationComplicationEntry {
        guard let container = sharedContainer() else {
            return HydrationComplicationEntry(date: date, progress: 0, intakeOz: 0, targetOz: 0, needsPhone: true)
        }
        let context = container.mainContext
        guard let profile = context.fetchFirstOrNil(FetchDescriptor<UserProfile>()) else {
            return HydrationComplicationEntry(date: date, progress: 0, intakeOz: 0, targetOz: 0, needsPhone: true)
        }
        // Device/user timezone (same source the phone uses), not a hardcoded
        // JST pin: the day boundary and weekday-target both follow travel.
        let cal = UserCalendar.current(modelContext: context)
        let day = cal.startOfDay(for: date)
        let descriptor = FetchDescriptor<DailyLog>(
            predicate: #Predicate<DailyLog> { $0.date == day && $0.supersededAt == nil }
        )
        let log = (try? context.fetch(descriptor))?.first  // MARK: try? justified - a failed fetch reads as nothing logged yet today.
        let intake = log?.waterOz ?? 0
        let targets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz.followingSchedule(modelContext: context)  // MARK: try? justified - bundled resource; nil falls back to the 64oz floor.
        // Raised by the day's recorded training, like the app's own screens.
        let target = ProtocolRules.hydrationTargetMin(for: date, targets: targets, calendar: cal,
                                                      modelContext: context)
        let progress: Double = target > 0 ? min(1.0, intake / target) : 0
        return HydrationComplicationEntry(
            date: date,
            progress: progress,
            intakeOz: intake,
            targetOz: target,
            metric: profile.usesMetric
        )
    }

    @MainActor
    private static func sharedContainer() -> ModelContainer? {
        ComplicationStore.container()
    }
}

struct HydrationComplication: Widget {
    let kind: String = "HydrationComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HydrationTimelineProvider()) { entry in
            HydrationComplicationView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Hydration")
        .description("Shows today's hydration progress.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

struct HydrationComplicationView: View {
    let entry: HydrationComplicationEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        if entry.needsPhone {
            needsPhoneView
        } else {
            progressView
        }
    }

    /// Before the first sync: points to the iPhone instead of a zero.
    @ViewBuilder
    private var needsPhoneView: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "iphone")
                    .font(.caption)
            }
            .accessibilityLabel("Open Optimization on your iPhone")
        case .accessoryCorner:
            Text("Open iPhone")
                .font(.caption2.weight(.bold))
                .widgetCurvesContent()
                .accessibilityLabel("Open Optimization on your iPhone")
        default:
            Text("Open Optimization on iPhone")
        }
    }

    @ViewBuilder
    private var progressView: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Circle()
                    .stroke(Color.blue.opacity(0.25), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: entry.progress)
                    .stroke(Color.blue, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Image(systemName: "drop.fill")
                        .font(.caption)
                        .foregroundStyle(.blue)
                    Text("\(entry.intakeValue)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                }
            }
        case .accessoryCorner:
            Text("\(entry.intakeValue)\(entry.unit)")
                .font(.caption2.weight(.bold))
                .widgetCurvesContent()
        case .accessoryInline:
            Text("Hydration \(entry.intakeValue) / \(entry.targetValue) \(entry.unit)")
        default:
            Text("\(entry.intakeValue) / \(entry.targetValue) \(entry.unit)")
        }
    }
}
