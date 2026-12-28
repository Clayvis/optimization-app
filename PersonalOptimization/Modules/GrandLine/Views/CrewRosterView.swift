import SwiftUI

/// The crew, one card per role, each with its sprite and what it looks after.
/// Four roles mirror today's tracks: done shows a check, still open shows
/// what's left.
struct CrewRosterView: View {
    /// Today's tracks still open, as `ProtocolGoalSnapshot.openTracks` names them.
    let openTracks: [String]
    /// Today's tracks that are scheduled at all.
    let scheduledTracks: Set<String>

    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: [GridItem] {
        if typeSize.isAccessibilitySize { return [GridItem(.flexible())] }
        return [GridItem(.adaptive(minimum: 136), spacing: Theme.Space.m)]
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: Theme.Space.m) {
            ForEach(CrewRole.allCases, id: \.self) { role in
                crewCard(role)
            }
        }
    }

    private func crewCard(_ role: CrewRole) -> some View {
        let duty = scheduledTracks.first { CrewRole.assigned(to: $0) == role }
        let covered = duty.map { !openTracks.contains($0) } ?? false
        return VStack(spacing: 0) {
            DeckSprite(slot: .crew(role), size: 88)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background {
                    RadialGradient(colors: [SeaPalette.parchment, role.pigment],
                                   center: .bottom, startRadius: 12, endRadius: 120)
                }
                .overlay(alignment: .topLeading) {
                    Image(systemName: role.symbol)
                        .font(.caption.bold())
                        .foregroundStyle(SeaPalette.navy)
                        .padding(8)
                        .accessibilityHidden(true)
                }
            VStack(spacing: 4) {
                Text(role.title)
                    .font(.system(.headline, design: .serif, weight: .bold))
                Text(role.duty)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(minHeight: typeSize.isAccessibilitySize ? 0 : 32, alignment: .top)
                if let duty {
                    Label(covered ? "\(duty) covered" : "\(duty) open",
                          systemImage: covered ? "checkmark.circle.fill" : "circle")
                        .font(.caption.bold())
                        .foregroundStyle(covered ? Theme.matcha : Theme.kin)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(Theme.Space.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Theme.inkRaised)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.chip)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("grandLine.crew.\(role.rawValue)")
    }
}

extension CrewRole {
    fileprivate var pigment: Color {
        switch self {
        case .swordsman, .archaeologist: Theme.hex(0x64AC99)
        case .navigator, .shipwright, .doctor: Theme.hex(0xE48760)
        case .cook, .sniper: Theme.hex(0xE6AE4B)
        case .musician, .helmsman: Theme.hex(0x739FCA)
        }
    }

    /// One source for the roster, goal shortcuts and daily cue.
    static func assigned(to track: String) -> CrewRole? {
        switch DailyGoalRoute.domain(for: track) {
        case .workout: .swordsman
        case .learning: .navigator
        case .hydration: .sniper
        case .fasting: .helmsman
        case .protocolAdherence, nil: nil
        }
    }
}
