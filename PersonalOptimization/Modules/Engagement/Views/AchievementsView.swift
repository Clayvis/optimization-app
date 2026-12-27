import SwiftUI
import SwiftData

/// Settings → Achievements. Lists every achievement grouped by category;
/// unlocked rows show the unlock date, locked rows show the description with
/// a muted glyph. No score, no points, no extrinsic reward gimmicks — just
/// the named-win record.
@MainActor
struct AchievementsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: [SortDescriptor(\Achievement.unlockedAt, order: .reverse)])
    private var unlocked: [Achievement]

    private var unlockedByID: [String: Date] {
        AchievementRegistry.unlockDates(unlocked)
    }

    /// Measured values behind the progress line on locked goal-based rows.
    @State private var metricValues = AchievementMetricValues()

    private var pirate: Bool { GrandLineSkin.isActive }

    private var unlockedCount: Int { AchievementRegistry.earnedCount(unlocked) }
    private var totalCount: Int { AchievementRegistry.allAchievements.count }

    var body: some View {
        List {
            Section {
                HStack {
                    Image(systemName: "trophy.fill").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pirate ? "\(unlockedCount) of \(totalCount) bounties claimed"
                                    : "\(unlockedCount) of \(totalCount) unlocked")
                            .font(.body.weight(.semibold))
                        Text(pirate ? "Every bounty earned at sea, none bought."
                                    : "Identity wins. No points, no leaderboard.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            ForEach(AchievementRegistry.groupedByCategory, id: \.category) { group in
                Section(group.category.title(pirate: pirate)) {
                    ForEach(group.items, id: \.id) { def in
                        achievementRow(def)
                    }
                }
            }
        }
        .navigationTitle(SkinWord.screenAchievements.text)
        .task {
            // Re-evaluate on appear so any deltas surface immediately.
            let service = AchievementService(modelContext: modelContext)
            _ = try? service.evaluate()  // MARK: try? justified - best-effort; failure logged inside the called function.
            metricValues = service.currentMetricValues()
        }
    }

    @ViewBuilder
    private func achievementRow(_ def: AchievementDefinition) -> some View {
        let unlockedAt = unlockedByID[def.id]
        let isUnlocked = unlockedAt != nil
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(isUnlocked ? Color.accentColor.opacity(0.18) : Color.gray.opacity(0.12))
                    .frame(width: 40, height: 40)
                Image(systemName: def.glyph)
                    .foregroundStyle(isUnlocked ? Color.accentColor : Color.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(def.displayName(pirate: pirate))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isUnlocked ? .primary : .secondary)
                Text(def.displayDescription(pirate: pirate))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !isUnlocked, let goal = def.goal {
                    progressLine(goal)
                }
                if let date = unlockedAt {
                    Text("Unlocked \(date.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            if isUnlocked {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            }
        }
        .padding(.vertical, 2)
    }

    /// How far along a locked achievement is, so the next win is visible.
    @ViewBuilder
    private func progressLine(_ goal: AchievementGoal) -> some View {
        let fraction = goal.progress(metricValues)
        VStack(alignment: .leading, spacing: 2) {
            ProgressView(value: fraction)
                .tint(.accentColor)
            if let text = goal.progressText(metricValues) {
                Text(text)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.top, 2)
        .accessibilityLabel("Progress \(Int((fraction * 100).rounded())) percent")
    }
}
