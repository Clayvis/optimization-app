import SwiftUI
import SwiftData

extension TodayView {
    // MARK: - Streaks

    /// Labeled streak card. Identity-framed. Day-count framing makes the chips
    /// read clearly as streaks rather than ambiguous counters. Flame glyph on
    /// chips with active streaks; muted otherwise so non-streaks don't shout.
    @ViewBuilder
    var streakStrip: some View {
        // The @Query refreshes when ReactiveRecomputeService saves the
        // recomputed StreakCounter rows after a confirmed log.
        let counters = streakCounters
        let workout = counters.first { $0.domain == StreakDomain.workout.rawValue }?.currentStreak ?? 0
        let hydration = counters.first { $0.domain == StreakDomain.hydration.rawValue }?.currentStreak ?? 0
        let learning = counters.first { $0.domain == StreakDomain.learning.rawValue }?.currentStreak ?? 0
        let master = counters.first { $0.domain == StreakDomain.protocolAdherence.rawValue }
        let masterStreak = master?.currentStreak ?? 0
        let masterFreezes = master?.freezesAvailable ?? 0
        let todayProtected = master?.lastCompletedDate.map { Calendar.current.isDateInToday($0) } ?? false
        // Design Principle 2 (streaks need mercy, made visible): smallest freeze
        // balance across the shown domains so the count never over-promises.
        let freezesLeft = [
            counters.first { $0.domain == StreakDomain.workout.rawValue }?.freezesAvailable,
            counters.first { $0.domain == StreakDomain.hydration.rawValue }?.freezesAvailable,
            counters.first { $0.domain == StreakDomain.learning.rawValue }?.freezesAvailable
        ].compactMap { $0 }.min()

        // Gap 1 durability handoff: past the bootstrap window the headline shifts
        // from the raw streak count to an identity + trend narrative, and the
        // streak is demoted so the user is not solely streak-dependent.
        // Cached in @State (recomputed on appear / log-confirm), NOT computed
        // per render: the service walks full history for trend detection.
        let durability = durabilityHeadline
            ?? DurabilityHeadline(phase: .bootstrap, identityLine: "", trendLine: nil, streakDays: 0)

        VStack(alignment: .leading, spacing: 10) {
            // Design Principle 6 (one master metric): one headline, per-domain
            // chips beneath. Bootstrap weeks lead with the streak number; once
            // established, identity leads and the streak demotes to a chip.
            if durability.phase == .established {
                VStack(alignment: .leading, spacing: 4) {
                    Text(durability.identityLine)
                        .font(.title3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let trend = durability.trendLine {
                        Text(trend)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: "flame.fill")
                            .font(.caption2)
                            .foregroundStyle(masterStreak > 0 ? Theme.kin : .secondary)
                            .accessibilityHidden(true)
                        Text(GrandLineSkin.isActive
                             ? String(localized: "\(masterStreak) \(SkinWord.protocolStreakCaption.text)")
                             : String(localized: "\(masterStreak)-day protocol streak"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(masterStreak) day protocol streak")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let flame = Image(systemName: "flame.fill")
                    .foregroundStyle(masterStreak > 0 ? Theme.kin : .secondary)
                    .accessibilityHidden(true)
                let count = Text("\(masterStreak)")
                    .font(.largeTitle.weight(.bold))
                    .monospacedDigit()
                let caption = Text(SkinWord.protocolStreakCaption.text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                // One line when it fits; at large Dynamic Type the caption
                // drops under the number instead of being clipped.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        flame
                        count
                        caption
                        Spacer()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            flame
                            count
                        }
                        caption
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(masterStreak) day protocol streak")
            }
            let chips = Group {
                streakChip(label: "Workout", days: workout, systemImage: "figure.strengthtraining.traditional")
                streakChip(label: "Hydration", days: hydration, systemImage: "drop.fill")
                streakChip(label: "Learning", days: learning, systemImage: "book.fill")
            }
            // Three chips in a row when they fit; stacked at large Dynamic
            // Type so the labels are never clipped.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { chips }
                VStack(spacing: 8) { chips }
            }
            if masterStreak > 0 && masterFreezes > 0 && !todayProtected {
                Button {
                    protectProtocolStreak()
                } label: {
                    Label(GrandLineSkin.isActive
                          ? String(localized: "\(SkinWord.protectToday.text) · \(masterFreezes) anchor\(masterFreezes == 1 ? "" : "s") left")
                          : String(localized: "Protect today · \(masterFreezes) freeze\(masterFreezes == 1 ? "" : "s") left"),
                          systemImage: "shield.lefthalf.filled")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.ai)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Theme.ai.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Spends one streak freeze to keep today's protocol streak alive without faking a log.")
            } else if let freezesLeft, freezesLeft > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.caption2)
                        .foregroundStyle(Theme.ai)
                    Text(IdentityCopy.streakFreezeAvailable(count: freezesLeft))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    /// Spends one freeze on the master protocol streak to keep today alive
    /// (design principle 2: mercy, never fake completion). applyFreeze records
    /// an honest FreezeApplication; confirm() then refreshes the mascot,
    /// counters, and this strip via .userStateChanged.
    private func protectProtocolStreak() {
        let targets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz.followingSchedule(modelContext: modelContext)  // MARK: try? justified - best-effort decode; nil falls back to the default hydration floor.
        let streaks = StreakService(modelContext: modelContext, hydrationTargets: targets)
        if (try? streaks.applyFreeze(domain: .protocolAdherence)) != nil {  // MARK: try? justified - gated by the button; only throws noFreezesAvailable, logged inside the service.
            LogFeedbackCenter.shared.confirm(IdentityCopy.streakProtected)
        }
    }

    private func streakChip(label: String, days: Int, systemImage: String) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.caption2)
                if days > 0 {
                    Image(systemName: "flame.fill")
                        .font(.caption2)
                        .foregroundStyle(Theme.kin)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(days)")
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                Text("d")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Theme.inkSunken)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1)
        )
        .accessibilityLabel("\(label) \(days) day streak")
    }
}
