import SwiftUI

/// The three Haki with their level, tier and progress to the next level.
struct HakiTrainingView: View {
    let levels: [HakiLevel]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ForEach(levels, id: \.kind) { level in
                HakiRow(level: level)
            }
        }
    }
}

/// One Haki: sprite, name, level and a bar to the next level.
struct HakiRow: View {
    let level: HakiLevel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return HStack(spacing: Theme.Space.m) {
            SpriteAnimationView(slot: level.kind.slot)
                .frame(width: 52, height: 52)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                layout {
                    Text(level.kind.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 2) }
                    Text("Lv \(level.level) · \(level.tier)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                        .monospacedDigit()
                }
                ProgressView(value: level.progressToNext)
                    .tint(tint)
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("grandLine.haki.\(level.kind.rawValue)")
    }

    private var tint: Color {
        switch level.kind {
        case .armament: return Theme.kurenai
        case .observation: return Theme.ai
        case .conqueror: return Theme.kin
        }
    }

    private var caption: String {
        if level.toNext == 0 {
            return String(localized: "\(level.kind.trainedBy). Top level reached.")
        }
        return String(localized: "\(level.kind.trainedBy). \(level.toNext) more \(level.kind.unit) to level \(level.level + 1).")
    }
}
