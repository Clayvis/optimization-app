import ActivityKit
import WidgetKit
import SwiftUI
import UIKit

/// The daily protocol goal as a glanceable shape on the lock screen and Dynamic
/// Island. A ring fills as the day's tracks close; the streak sits at the center.
/// No number is required to read state, which is the point. A tap opens Today,
/// where the schedule behind the countdown and the open tracks are.
struct DailyGoalLiveActivity: Widget {
    static let openURL = URL(string: "personaloptimization://today")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DailyGoalActivityAttributes.self) { context in
            LockScreenDailyGoalView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.4))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ZStack {
                        DailyGoalRing(progress: context.state.progress, lineWidth: 4)
                        RingCenter(state: context.state, iconSize: 9, numberFont: .caption.weight(.bold))
                    }
                    .frame(width: 40, height: 40)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(context.state.streak > 0 ? "\(context.state.streak)-day streak"
                                                                 : "\(context.state.completedDomains) of \(context.state.totalDomains) closed")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    // What is left reads better than a count of what is done,
                    // which starts every day at 0.
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(context.state.isComplete ? "Done" : "\(context.state.remaining) left")
                            .font(.headline.weight(.bold))
                            .monospacedDigit()
                            .lineLimit(1)
                        Text(context.state.isComplete ? "all closed" : "to close")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    IslandFocusLine(state: context.state, isStale: context.isStale)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.nudge)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        ProgressView(value: context.state.progress)
                            .tint(.orange)
                    }
                }
            } compactLeading: {
                ZStack {
                    DailyGoalRing(progress: context.state.progress, lineWidth: 2.5)
                    Image(systemName: context.state.isComplete ? "checkmark" : "flame.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.orange)
                }
                .frame(width: 20, height: 20)
            } compactTrailing: {
                IslandCompactTrailing(state: context.state, isStale: context.isStale)
            } minimal: {
                DailyGoalRing(progress: context.state.progress, lineWidth: 3)
                    .frame(width: 18, height: 18)
            }
            .widgetURL(Self.openURL)
        }
    }
}

/// Compact trailing slot: a live countdown when a block is under way or
/// starts within the hour, otherwise what is left to close.
struct IslandCompactTrailing: View {
    let state: DailyGoalActivityAttributes.State
    var isStale = false

    var body: some View {
        // One clock read: the countdown's target is after this `now`, so the
        // timer's range can never be inverted.
        let now = Date()
        if !isStale, let countdown = state.countdown(asOf: now) {
            Text(timerInterval: now...countdown.target, countsDown: true)
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(countdown.isNow ? .green : .orange)
                .frame(maxWidth: 44)
                .accessibilityLabel(DailyGoalActivityAttributes.State.countdownLabel(title: countdown.title,
                                                                                    isNow: countdown.isNow))
        } else {
            Text(state.compactLabel)
                .font(.caption2.weight(.bold))
                .lineLimit(1)
                .frame(maxWidth: 52)
        }
    }
}

/// Expanded center: the block under way or next, with a live countdown.
struct IslandFocusLine: View {
    let state: DailyGoalActivityAttributes.State
    var isStale = false

    var body: some View {
        if isStale {
            Text("Open app to update status")
                .font(.caption2)
                .foregroundStyle(.secondary)
        } else if let title = state.focusTitle, let start = state.focusStart {
            let now = Date()
            if let end = state.focusEnd, start <= now, now < end {
                HStack(spacing: 4) {
                    Text(DailyGoalActivityAttributes.State.countdownLabel(title: title, isNow: true))
                        .lineLimit(1)
                    Text(timerInterval: now...end, countsDown: true)
                        .monospacedDigit()
                        .foregroundStyle(.green)
                        .frame(maxWidth: 56)
                }
                .font(.caption2)
            } else if start > now {
                HStack(spacing: 4) {
                    Text(DailyGoalActivityAttributes.State.countdownLabel(title: title, isNow: false))
                        .lineLimit(1)
                    Text(start, style: .relative)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
                .font(.caption2)
            } else {
                Text(state.statusMessage ?? "\(state.streak)-day streak")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        } else {
            Text(state.statusMessage ?? "\(state.streak)-day streak")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }
}

/// Lock Screen: the ring, what is left, and, when a block is under way or
/// starts within 12 hours, a line that names it beside its timer
/// ("Deep work ends in 12:03"), so the timer says what it counts.
struct LockScreenDailyGoalView: View {
    let state: DailyGoalActivityAttributes.State
    var isStale = false

    var body: some View {
        // One clock read: the countdown's target is after this `now`, so the
        // timer's range can never be inverted.
        let now = Date()
        let countdown = isStale ? nil : state.countdown(asOf: now, window: 12 * 3600)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                ZStack {
                    DailyGoalRing(progress: state.progress, lineWidth: 6)
                    RingCenter(state: state, iconSize: 11, numberFont: .headline.weight(.bold))
                }
                .frame(width: 56, height: 56)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(state.streak > 0
                                    ? "\(state.completedDomains) of \(state.totalDomains) closed, \(state.streak)-day streak"
                                    : "\(state.completedDomains) of \(state.totalDomains) closed")

                VStack(alignment: .leading, spacing: 4) {
                    Text(isStale ? "Active status" : state.nudge)
                        .font(.headline)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                    Text(isStale ? "Open app to update status" : (state.statusMessage
                         ?? "\(state.completedDomains) of \(state.totalDomains) tracks closed."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(countdown == nil ? 2 : 1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
                // One Piece skin: the captain in today's pose. Pixel art, so
                // nearest-neighbour keeps the edges sharp.
                if let sprite = WidgetSkinSprite.image(named: state.spriteFile) {
                    Image(uiImage: sprite)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFit()
                        .frame(width: 56, height: 56)
                        .accessibilityHidden(true)
                }
            }
            if let countdown {
                HStack(spacing: 6) {
                    Image(systemName: countdown.isNow ? "timer" : "clock")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                    Text(DailyGoalActivityAttributes.State.countdownLabel(title: countdown.title,
                                                                         isNow: countdown.isNow))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(timerInterval: now...countdown.target, countsDown: true)
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .frame(maxWidth: 76, alignment: .leading)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(countdown.isNow ? .green : .orange)
                .accessibilityElement(children: .combine)
            }
        }
        .padding()
        .widgetURL(DailyGoalLiveActivity.openURL)
    }
}

/// The ring's center: the streak when there is one, else the icon alone. A
/// streak of 0 read as a bare "0", which says nothing.
struct RingCenter: View {
    let state: DailyGoalActivityAttributes.State
    let iconSize: CGFloat
    let numberFont: Font

    var body: some View {
        let icon = state.isComplete ? "checkmark" : "flame.fill"
        if state.streak > 0 {
            VStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: iconSize, weight: .bold))
                    .foregroundStyle(.orange)
                Text("\(state.streak)")
                    .font(numberFont)
                    .monospacedDigit()
            }
        } else {
            Image(systemName: icon)
                .font(.system(size: iconSize * 1.8, weight: .bold))
                .foregroundStyle(.orange)
        }
    }
}

/// Reusable completion ring. Filled arc + faint track, rounded cap.
struct DailyGoalRing: View {
    let progress: Double
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.orange.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, progress)))
                .stroke(Color.orange, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}
