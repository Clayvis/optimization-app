import SwiftUI
import SwiftData

/// Cooperative spouse-dyad card (build sheet section 3): shared visibility, the
/// joint streak, and a one-tap nudge. Framed as "we both closed today," never a
/// competition. Hidden until a partner is paired and has published a snapshot.
///
/// The v1.0 reality is single-user: the live CloudKit shared zone is deferred to
/// a paid Apple Developer account (decision 007), so this card stays hidden in
/// production today. It is fully wired against the `PartnerSharedZone` seam, so
/// it lights up with one PR (the live zone) once the account lands.
///
/// Today's insights stack loads the card's content (`load(...)`) each time the
/// stack appears and passes it in. The card cannot load it itself: hidden, it
/// renders nothing, and SwiftUI never runs `.task` or `.onAppear` on a view
/// that renders nothing, so the card could never appear.
@MainActor
struct PartnerStatusCard: View {
    @Environment(\.modelContext) private var modelContext

    /// What the card shows: the joint streak and the partner's latest nudge.
    struct Content: Sendable, Equatable {
        let status: JointStreakStatus
        let incomingNudge: PartnerNudge?
    }

    let content: Content

    /// Overrides the zone for previews/tests. Production uses the default Noop
    /// zone (single-user), so the card renders nothing. Pass the same zone to
    /// `load(...)`.
    private let zoneOverride: PartnerSharedZone?

    @State private var nudgeSent = false

    init(content: Content, zoneOverride: PartnerSharedZone? = nil) {
        self.content = content
        self.zoneOverride = zoneOverride
    }

    var body: some View {
        if content.status.partnerPaired {
            card(content.status)
        }
    }

    private func service() -> PartnerService {
        PartnerService(modelContext: modelContext, zone: zoneOverride ?? NoopPartnerSharedZone())
    }

    /// Reads the partner's snapshot and pending nudge from `zone` and joins
    /// them with the user's own protocol streak.
    static func load(modelContext: ModelContext,
                     zone: PartnerSharedZone = NoopPartnerSharedZone()) async -> Content {
        let service = PartnerService(modelContext: modelContext, zone: zone)
        // MARK: - try? justified because a zone read failure means no partner
        // snapshot this pass: the card stays hidden and the next appearance retries.
        let partner = try? await service.partnerSnapshot()
        // MARK: - try? justified because a missing nudge only hides the nudge
        // line; the next appearance retries.
        let incomingNudge = try? await service.pendingNudge()
        let counters = modelContext.fetchOrEmpty(FetchDescriptor<StreakCounter>())
        let master = counters.first { $0.domain == StreakDomain.protocolAdherence.rawValue }
        let ownStreak = master?.currentStreak ?? 0
        let ownClosedToday = master?.lastCompletedDate.map { Calendar.current.isDateInToday($0) } ?? false
        let status = PartnerService.jointStatus(
            ownStreak: ownStreak,
            ownClosedToday: ownClosedToday,
            partner: partner,
            calendar: UserCalendar.current(modelContext: modelContext)
        )
        return Content(status: status, incomingNudge: incomingNudge)
    }

    private func card(_ s: JointStreakStatus) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("TOGETHER")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if s.bothClosedToday {
                    Label("You both closed today", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "link")
                    .foregroundStyle(s.jointStreak > 0 ? .orange : .secondary)
                    .accessibilityHidden(true)
                Text("\(s.jointStreak)")
                    .font(.title.weight(.bold))
                    .monospacedDigit()
                Text("day joint streak")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(s.jointStreak) day joint streak")

            HStack(spacing: 10) {
                streakPill(label: "You", days: s.ownStreak)
                streakPill(label: "Partner", days: s.partnerStreak ?? 0)
            }

            if let nudge = content.incomingNudge {
                HStack(spacing: 6) {
                    Image(systemName: "hand.wave.fill").foregroundStyle(.blue)
                    Text(nudge.message).font(.caption)
                }
            }

            Button {
                Task { await sendNudge() }
            } label: {
                Label(nudgeSent ? "Nudge sent" : "Nudge your partner", systemImage: "hand.wave.fill")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.blue.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(nudgeSent)
            .accessibilityHint("Sends a gentle prompt to your partner.")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    private func streakPill(label: String, days: Int) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("\(days)d")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .dojoCardSurface()
    }

    private func sendNudge() async {
        // try? justified because: best-effort nudge over the zone seam; a failure
        // is non-critical and the button state still confirms the tap.
        try? await service().sendNudge()
        nudgeSent = true
    }
}

#if DEBUG
#Preview {
    PartnerStatusPreview()
}

@MainActor
private struct PartnerStatusPreview: View {
    private let container: ModelContainer
    private let zone: MemoryPartnerSharedZone
    @State private var content: PartnerStatusCard.Content?

    init() {
        // swiftlint:disable force_try
        container = try! ModelContainer(
            for: AppSchema.schema(),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        // swiftlint:enable force_try
        let counter = StreakCounter(domain: .protocolAdherence)
        counter.currentStreak = 9
        counter.lastCompletedDate = Calendar.current.startOfDay(for: Date())
        container.mainContext.insert(counter)

        zone = MemoryPartnerSharedZone()
        zone.preloadPartner(PartnerSharedRecord(
            userID: "partner",
            currentStreak: 12,
            masterMetric: 1.0,
            mascotState: "proud",
            lastUpdate: Date()
        ))
    }

    var body: some View {
        // The List is always on screen, so its task runs and loads the card.
        List {
            if let content {
                PartnerStatusCard(content: content, zoneOverride: zone)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }
        }
        .task { content = await PartnerStatusCard.load(modelContext: container.mainContext, zone: zone) }
        .modelContainer(container)
    }
}
#endif
