import ActivityKit
import WidgetKit
import SwiftUI

struct WorkoutLiveActivity: Widget {
    /// A tap opens the Train tab, where this activity is running.
    static let openURL = URL(string: "personaloptimization://train")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LockScreenWorkoutView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.4))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(Self.openURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.workoutType, systemImage: "figure.run")
                        .foregroundStyle(.tint)
                        .font(.caption.weight(.bold))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.startDate, style: .timer)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let metric = context.state.shownMetric {
                        Text(metric)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: "figure.run").foregroundStyle(.tint)
            } compactTrailing: {
                Text(context.attributes.startDate, style: .timer)
                    .monospacedDigit()
                    .frame(maxWidth: 60)
            } minimal: {
                Image(systemName: "figure.run").foregroundStyle(.tint)
            }
            .widgetURL(Self.openURL)
        }
    }
}

struct LockScreenWorkoutView: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(context.attributes.workoutType, systemImage: "figure.run")
                    .font(.headline)
                Spacer()
                Text(context.attributes.startDate, style: .timer)
                    .monospacedDigit()
                    .font(.subheadline.weight(.semibold))
            }
            if let metric = context.state.shownMetric {
                Text(metric)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }
}

extension WorkoutActivityAttributes.State {
    /// The metric line, or nil while it is still the start placeholder (a
    /// dash the controller sets until a real reading arrives).
    var shownMetric: String? {
        let trimmed = primaryMetric.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed == "\u{2014}" ? nil : trimmed
    }
}
