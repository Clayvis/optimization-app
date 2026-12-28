import SwiftUI
import SwiftData

/// The live companion in the Dojo. Motion is owned by the rendering view so
/// every surface uses the same reactions and accessibility policy.
struct CharacterView: View {
    let service: CharacterStateService
    @Query private var profiles: [UserProfile]
    var size: CGFloat = 200
    var showsReason: Bool = true
    @State private var interactionCount = 0

    init(service: CharacterStateService = .shared, size: CGFloat = 200, showsReason: Bool = true) {
        self.service = service
        self.size = size
        self.showsReason = showsReason
    }

    var body: some View {
        VStack(spacing: 12) {
            Button {
                interactionCount += 1
            } label: {
                if GrandLineSkin.isActive {
                    HStack(alignment: .bottom, spacing: -6) {
                        DeckSprite(slot: .crew(.swordsman), size: size * 0.76)
                        companion
                        DeckSprite(slot: .crew(.navigator), size: size * 0.76)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 16)
                    .padding(.bottom, 10)
                    .background { PortBackdrop(scenery: .sunset) }
                    .contentShape(Rectangle())
                } else {
                    companion
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .background { DojoLandscape() }
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(GrandLineCaptain.displayName(for: service.currentState))
            .accessibilityValue(displayReason)
            .accessibilityHint("Tap to greet your companion")
            .accessibilityIdentifier("mascot.companion")

            if showsReason {
                Text(heading)
                    .font(GrandLineSkin.isActive ? .subheadline.weight(.semibold) : .system(.title3, design: .serif, weight: .bold))
                    .accessibilityIdentifier("mascot.state")
                Text(displayReason)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .accessibilityHidden(true)
            }
        }
        .appHaptic(.impact(weight: .light), trigger: interactionCount)
    }

    private var heading: String {
        if GrandLineSkin.isActive { return GrandLineCaptain.displayName(for: service.currentState) }
        return service.currentState == .neutral ? companionName : "\(companionName) · \(service.currentState.displayName)"
    }

    private var companionName: String {
        MascotVariant(rawValue: profiles.first?.dojoCompanion ?? "kohaku")?.displayName ?? "Companion"
    }

    private var companion: some View {
        AnimatedMascotView(state: service.currentState,
                           variant: profiles.first?.dojoCompanion ?? "kohaku",
                           size: size, interactionCount: interactionCount)
    }

    private var displayReason: String {
        let reason = service.triggerReason.trimmingCharacters(in: .whitespacesAndNewlines)
        if reason.isEmpty || reason == "default" { return SkinWord.companionDefaultReason.text }
        if reason == "travel mode" { return SkinWord.companionTravelReason.text }
        return reason
    }
}

#Preview {
    CharacterView(size: 200)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
}
