import SwiftUI
import UIKit
import WidgetKit

/// The small value object passed from the app to WidgetKit through the shared
/// App Group. It deliberately contains no personal health samples—only the
/// already-resolved mascot presentation and today's aggregate goal count.
private struct MascotHomeEntry: TimelineEntry {
    let date: Date
    let state: String
    let assetName: String
    let reason: String
    let completedGoals: Int
    let totalGoals: Int
    let streak: Int
    /// The app has not written today's tally yet (first run, or the last
    /// write was before midnight): no counts are shown, only a prompt.
    var needsUpdate: Bool = false
    /// One Piece skin: the captain's frame, its heading and the pose's name
    /// as the app published them. All nil with the skin off.
    var spriteFile: String?
    var skinTitle: String?
    var skinStateName: String?

    var progress: Double {
        guard !needsUpdate else { return 0 }
        guard totalGoals > 0 else { return 0 }
        return min(1, max(0, Double(completedGoals) / Double(totalGoals)))
    }
}

private struct MascotHomeProvider: TimelineProvider {
    /// Same App Group the app writes to (BuildConfig is compiled into this
    /// extension and reads TeamBundlePrefix from its Info.plist).
    private let appGroupID = BuildConfig.appGroupID

    func placeholder(in context: Context) -> MascotHomeEntry {
        MascotHomeEntry(
            date: Date(),
            state: "neutral",
            assetName: "NinjaMale_Neutral",
            reason: "Ready for today's protocol",
            completedGoals: 2,
            totalGoals: 4,
            streak: 7
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (MascotHomeEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MascotHomeEntry>) -> Void) {
        let now = Date()
        let entry = loadEntry(now: now)
        var entries = [entry]
        // Yesterday's tally must not carry past midnight: from then on the
        // widget asks for the app until the app writes the new day's.
        if !entry.needsUpdate,
           let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) {
            var tomorrow = Self.needsUpdateEntry(at: midnight, assetName: entry.assetName)
            tomorrow.spriteFile = entry.spriteFile
            tomorrow.skinTitle = entry.skinTitle
            entries.append(tomorrow)
        }
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: now)
            ?? now.addingTimeInterval(1_800)
        completion(Timeline(entries: entries, policy: .after(nextRefresh)))
    }

    private func loadEntry(now: Date = Date()) -> MascotHomeEntry {
        guard let defaults = UserDefaults(suiteName: appGroupID) else {
            return Self.needsUpdateEntry(at: now, assetName: "NinjaMale_Neutral")
        }
        let spriteFile = defaults.string(forKey: WidgetSkinSprite.fileNameKey)
        let skinTitle = defaults.string(forKey: WidgetSkinSprite.titleKey)

        let updatedAt = defaults.double(forKey: "mascotWidget.updatedAt")
        let total = defaults.integer(forKey: "mascotWidget.totalGoals")
        let assetName = defaults.string(forKey: "mascotWidget.assetName") ?? "NinjaMale_Neutral"
        // Only today's tally is shown. An older one (the app has not run
        // since midnight) or a missing total is not today's count.
        guard updatedAt > 0, total > 0,
              Calendar.current.isDate(Date(timeIntervalSince1970: updatedAt), inSameDayAs: now) else {
            var entry = Self.needsUpdateEntry(at: now, assetName: assetName)
            entry.spriteFile = spriteFile
            entry.skinTitle = skinTitle
            return entry
        }

        return MascotHomeEntry(
            date: Date(timeIntervalSince1970: updatedAt),
            state: defaults.string(forKey: "mascotWidget.state") ?? "neutral",
            assetName: assetName,
            reason: defaults.string(forKey: "mascotWidget.reason") ?? "",
            completedGoals: defaults.integer(forKey: "mascotWidget.completedGoals"),
            totalGoals: total,
            streak: defaults.integer(forKey: "mascotWidget.streak"),
            spriteFile: spriteFile,
            skinTitle: skinTitle,
            skinStateName: defaults.string(forKey: WidgetSkinSprite.stateNameKey)
        )
    }

    /// A neutral mascot that asks for the app instead of showing counts.
    static func needsUpdateEntry(at date: Date, assetName: String) -> MascotHomeEntry {
        // The same character ("NinjaMale_Proud" becomes "NinjaMale_Neutral").
        let character = assetName.split(separator: "_").first.map(String.init) ?? "NinjaMale"
        return MascotHomeEntry(
            date: date, state: "neutral", assetName: character == KohakuPose.asset ? character : "\(character)_Neutral",
            reason: "Open Optimization to update", completedGoals: 0, totalGoals: 0, streak: 0,
            needsUpdate: true
        )
    }
}

struct MascotHomeWidget: Widget {
    let kind = "MascotHomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MascotHomeProvider()) { entry in
            MascotHomeWidgetView(entry: entry)
                .widgetURL(URL(string: "personaloptimization://today"))
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [Color(red: 0.04, green: 0.045, blue: 0.055),
                                 Color(red: 0.09, green: 0.10, blue: 0.12)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
        }
        .configurationDisplayName("Dojo Mascot")
        .description("Keep your mascot, protocol progress, and streak on your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// The One Piece skin's captain as the app last published it to the App
/// Group (`GrandLineWidgetBridge` in the app, which this extension cannot
/// import; keep the keys and the folder name in step). One PNG frame, read
/// when a widget or the Lock Screen status is drawn.
enum WidgetSkinSprite {
    static let fileNameKey = "mascotWidget.skinSprite"
    static let titleKey = "mascotWidget.skinTitle"
    static let stateNameKey = "mascotWidget.skinStateName"
    static let folderName = "GrandLineWidget"

    /// The published frame, nil when there is none or it cannot be read.
    /// Only a bare file name is accepted, never a path.
    static func image(named fileName: String?) -> UIImage? {
        guard let fileName, !fileName.isEmpty, !fileName.contains("/"), fileName != "..",
              let container = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: BuildConfig.appGroupID)
        else { return nil }
        let url = container.appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent(fileName)
        return UIImage(contentsOfFile: url.path)
    }
}

/// Renders the mascot inside the widget: the One Piece skin's captain when
/// the app published one, else PNG art when installed, else the shared
/// vector illustration. Mirrors the app-side `MascotView` without importing
/// the model layer (the entry carries plain strings).
private struct WidgetMascot: View {
    let assetName: String
    let state: String
    var spriteFile: String?

    var body: some View {
        if let sprite = WidgetSkinSprite.image(named: spriteFile) {
            // Pixel art: nearest-neighbour keeps the edges sharp.
            Image(uiImage: sprite)
                .resizable()
                .interpolation(.none)
                .scaledToFit()
        } else if assetName == KohakuPose.asset {
            KohakuSprite(pose: KohakuPose(rawValue: state) ?? .neutral)
        } else if UIImage(named: assetName) != nil {
            Image(assetName)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
        } else {
            MascotIllustration(stateName: state, palette: .forVariant(assetName))
        }
    }
}

private struct MascotHomeWidgetView: View {
    let entry: MascotHomeEntry
    @Environment(\.widgetFamily) private var family

    private let crimson = Color(red: 0.90, green: 0.22, blue: 0.29)
    private let gold = Color(red: 0.84, green: 0.64, blue: 0.23)

    var body: some View {
        switch family {
        case .systemMedium:
            mediumLayout
        default:
            smallLayout
        }
    }

    private var smallLayout: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.10), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: max(0.001, entry.progress))
                    .stroke(
                        AngularGradient(colors: [crimson, gold], center: .center),
                        style: StrokeStyle(lineWidth: 7, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                WidgetMascot(assetName: entry.assetName, state: entry.state, spriteFile: entry.spriteFile)
                    .padding(10)
            }
            .frame(width: 92, height: 92)

            Text(entry.needsUpdate ? "Open Optimization to update" : "\(entry.completedGoals) of \(entry.totalGoals) complete")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private var mediumLayout: some View {
        HStack(spacing: 14) {
            WidgetMascot(assetName: entry.assetName, state: entry.state, spriteFile: entry.spriteFile)
                .frame(width: 116, height: 116)

            VStack(alignment: .leading, spacing: 8) {
                Text(entry.skinTitle ?? "THE DOJO")
                    .font(.caption2.weight(.bold))
                    .tracking(1.8)
                    .foregroundStyle(crimson)

                Text(entry.skinStateName ?? entry.state.capitalized)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)

                Text(displayReason)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.70))
                    .lineLimit(2)

                if !entry.needsUpdate {
                    ProgressView(value: entry.progress)
                        .tint(crimson)

                    HStack(spacing: 10) {
                        Label("\(entry.completedGoals)/\(entry.totalGoals)", systemImage: "checkmark.seal.fill")
                        if entry.streak > 0 {
                            Label("\(entry.streak)d", systemImage: "flame.fill")
                                .foregroundStyle(gold)
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.82))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private var displayReason: String {
        let reason = entry.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return reason.isEmpty || reason == "default" ? "Ready for today's protocol" : reason
    }

    private var accessibilitySummary: String {
        if entry.needsUpdate { return "Mascot. Open Optimization to update today's goals." }
        return "Mascot \(entry.state), \(entry.completedGoals) of \(entry.totalGoals) goals complete, \(entry.streak) day streak"
    }
}

#Preview(as: .systemSmall) {
    MascotHomeWidget()
} timeline: {
    MascotHomeEntry(date: Date(), state: "proud", assetName: "NinjaMale_Proud",
                    reason: "workout streak milestone", completedGoals: 3, totalGoals: 4, streak: 12)
}

#Preview(as: .systemMedium) {
    MascotHomeWidget()
} timeline: {
    MascotHomeEntry(date: Date(), state: "proud", assetName: "NinjaMale_Proud",
                    reason: "workout streak milestone", completedGoals: 3, totalGoals: 4, streak: 12)
}
