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
        return [GridItem(.adaptive(minimum: 170), spacing: Theme.Space.m)]
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: Theme.Space.m) {
            ForEach(CrewRole.allCases, id: \.self) { role in
                crewCard(role)
            }
        }
    }

    private func crewCard(_ role: CrewRole) -> some View {
        HStack(spacing: Theme.Space.s) {
            SpriteAnimationView(slot: .crew(role))
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(role.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(role.duty)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let status = status(for: role) {
                    Label(status.text, systemImage: status.done ? "checkmark.circle.fill" : "circle")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(status.done ? Theme.matcha : Theme.kin)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface(cornerRadius: Theme.Radius.chip)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("grandLine.crew.\(role.rawValue)")
    }

    /// Today's status for the roles tied to a track.
    private func status(for role: CrewRole) -> (text: String, done: Bool)? {
        let track: String
        switch role {
        case .swordsman: track = "Train"
        case .navigator: track = "Learn"
        case .sniper: track = "Water"
        case .helmsman: track = "Fast"
        default: return nil
        }
        guard scheduledTracks.contains(track) else { return nil }
        let done = !openTracks.contains(track)
        return (done ? String(localized: "Done today") : String(localized: "Still to do today"), done)
    }
}
