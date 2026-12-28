import SwiftUI
import WidgetKit

private struct PartnerEntry: TimelineEntry {
    let date = Date()
    let value: PartnerGlance?
}

private struct PartnerTimeline: TimelineProvider {
    func placeholder(in context: Context) -> PartnerEntry {
        PartnerEntry(value: PartnerGlance(pair: "preview", name: "Partner", mine: 75, theirs: 67, level: 4, updated: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (PartnerEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PartnerEntry>) -> Void) {
        completion(Timeline(entries: [entry], policy: .never))
    }

    private var entry: PartnerEntry {
        let defaults = UserDefaults(suiteName: BuildConfig.appGroupID)
        return PartnerEntry(value: PartnerGlance.decode(defaults?.data(forKey: PartnerGlance.key)))
    }
}

struct PartnerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TrainingPartners", provider: PartnerTimeline()) { entry in
            VStack(alignment: .leading, spacing: 6) {
                if let p = entry.value, p.enabled {
                    Label(p.sea ? "Crew · Lv \(p.level)" : "Dojo · Lv \(p.level)",
                          systemImage: p.sea ? "sailboat.fill" : "house.fill")
                        .font(.headline)
                    HStack {
                        if p.sea {
                            Image(systemName: "sailboat.fill").font(.largeTitle).foregroundStyle(.cyan)
                        } else {
                            KohakuSprite(pose: p.mine == 100 ? .proud : .hello).frame(width: 38, height: 48)
                        }
                        VStack(spacing: 5) {
                            row("You", p.mine, .orange)
                            if p.awaitingWeek { Text("Awaiting partner").font(.caption2) }
                            else { row(p.name, p.theirs, .mint) }
                        }
                    }
                    if let date = p.updated {
                        HStack(spacing: 3) { Text("As of"); Text(date, style: .date) }
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                } else {
                    Label("Training partners", systemImage: "person.2.fill").font(.headline)
                    Text("Enable the widget in Partner sharing.").font(.caption)
                }
            }
            .privacySensitive()
            .containerBackground(for: .widget) { Color(red: 0.04, green: 0.17, blue: 0.2) }
            .foregroundStyle(.white)
            .widgetURL(URL(string: "personaloptimization://partners"))
        }
        .configurationDisplayName("Training partners")
        .description("See both weekly training goals and your shared level.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }

    private func row(_ label: String, _ amount: Int, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(label).lineLimit(1)
                Spacer(minLength: 2)
                Text("\(amount)%").monospacedDigit()
            }.font(.caption2.bold())
            ProgressView(value: Double(amount), total: 100).tint(tint)
        }
    }
}
