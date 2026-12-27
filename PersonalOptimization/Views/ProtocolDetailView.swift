import SwiftUI
import SwiftData

/// Both dashboards lead into the existing logging flows. The enclosing stack
/// owns Back, so logging never creates another tab or duplicates a session.
enum DailyGoalRoute {
    static func domain(for track: String) -> StreakDomain? {
        switch track {
        case "Train": return .workout
        case "Fast": return .fasting
        case "Water": return .hydration
        case "Learn": return .learning
        default: return nil
        }
    }

    @MainActor @ViewBuilder
    static func destination(_ domain: StreakDomain) -> some View {
        switch domain {
        case .workout: TrainingHubView(embedded: true)
        case .fasting: FastingView(embedded: true)
        case .hydration: HydrationView(embedded: true)
        case .learning: LearningHubView(embedded: true)
        case .protocolAdherence: EmptyView()
        }
    }
}

struct ProtocolDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var tally: ProtocolAdherenceTally

    init(tally: ProtocolAdherenceTally) {
        _tally = State(initialValue: tally)
    }

    private func reload() {
        // MARK: try? justified - the shared 64 oz floor applies without a config.
        let targets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz.followingSchedule(modelContext: modelContext)
        tally = DailySummaryService(modelContext: modelContext, hydrationTargets: targets).todayProtocol()
    }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(tally.displayText)
                        .font(.title3.weight(.semibold))
                }

                Section("Per-domain detail") {
                    ForEach(tally.domains) { domain in
                        NavigationLink {
                            DailyGoalRoute.destination(domain.domain)
                        } label: {
                            domainRow(domain)
                        }
                        .accessibilityIdentifier("protocol.open.\(domain.domain.rawValue)")
                    }
                }
            }
            .navigationTitle(SkinWord.todayProtocol.text)
            .onAppear { reload() }
            .onReceive(NotificationCenter.default.publisher(for: .dailyLogsRecomputed)) { _ in reload() }
            .onReceive(NotificationCenter.default.publisher(for: .userStateChanged)) { _ in reload() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func domainRow(_ domain: ProtocolDomainResult) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon(for: domain))
                .foregroundStyle(domain.scheduled && domain.completed ? Color.green : Color.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(domain.label)
                    .font(.body.weight(.medium))
                Text(domain.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !domain.scheduled {
                Text("Not scheduled")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else if domain.completed {
                Text("Done")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Text("Open")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func icon(for domain: ProtocolDomainResult) -> String {
        if !domain.scheduled { return "minus.circle" }
        if domain.completed { return "checkmark.circle.fill" }
        return "circle"
    }
}
