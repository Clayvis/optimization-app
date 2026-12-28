import SwiftUI
import SwiftData

/// Sprite sheet or individual portraits, selectable from setup and Settings.
enum MascotVariant: String, CaseIterable, Identifiable, Sendable {
    case kohaku
    case ninjaMale = "ninja_male"
    case ninjaFemale = "ninja_female"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .kohaku: return "Kohaku"
        case .ninjaMale: return "Ninja (male)"
        case .ninjaFemale: return "Ninja (female)"
        }
    }

    var assetPrefix: String {
        switch self {
        case .kohaku: return "Kohaku"
        case .ninjaMale: return "NinjaMale"
        case .ninjaFemale: return "NinjaFemale"
        }
    }

    /// Returns the list of state-suffix asset names that must exist for this variant.
    var requiredAssetNames: [String] {
        if self == .kohaku { return [KohakuPose.asset] }
        return Array(Set(CharacterState.allCases.map { "\(assetPrefix)_\($0.suffix)" })).sorted()
    }
}

@MainActor
struct MascotVariantPickerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserProfile]
    @AppStorage("mascot.articulated") private var articulated = true
    @State private var preflightError: String?

    var body: some View {
        Form {
            if profiles.first?.dojoCompanion != "kohaku" {
                Section("Ninja animation") {
                    Toggle("Articulated companion", isOn: $articulated)
                        .accessibilityIdentifier("mascot.articulated")
                    Text("Turn this off for the original illustrated ninjas. Reduce Motion shows a still pose.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(MascotVariant.allCases) { variant in
                Section {
                    variantRow(variant)
                }
            }
            Section {
                NavigationLink("Meet your companion") {
                    MascotReactionsGallery(variant: profiles.first?.dojoCompanion ?? "kohaku")
                }
                .accessibilityIdentifier("mascot.reactionsGallery")
                Text("Your companion reacts to training, recovery, returning, and earned wins. Motion follows your device's Reduce Motion setting.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let preflightError {
                Section {
                    Label(preflightError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .font(.footnote)
                }
            }
        }
        .navigationTitle("Mascot variant")
    }

    @ViewBuilder
    private func variantRow(_ variant: MascotVariant) -> some View {
        let isCurrent = profiles.first?.dojoCompanion == variant.rawValue
        HStack(spacing: 16) {
            Group {
                if variant == .kohaku {
                    KohakuSprite(pose: .neutral)
                } else if articulated {
                    MascotIllustration(stateName: "neutral", palette: .forVariant(variant.rawValue))
                } else {
                    MascotView(state: .neutral, variant: variant.rawValue)
                }
            }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(variant.displayName)
                    .font(.body.weight(.semibold))
                Text(variant == .kohaku ? "Pixel fox · 12 reactions" : articulated ? "Animated drawing · 12 reactions"
                     : MascotVariantPreflight.missingAssets(for: variant) == nil
                        ? "Custom art · 12 reactions" : "Built-in art · 12 reactions")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isCurrent {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Select") {
                    select(variant)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func select(_ variant: MascotVariant) {
        guard let profile = profiles.first else {
            preflightError = "No user profile loaded; cannot apply variant."
            return
        }
        if variant == .kohaku && MascotVariantPreflight.missingAssets(for: variant) != nil {
            preflightError = "Kohaku’s artwork could not be loaded."
            return
        }
        profile.dojoCompanion = variant.rawValue
        modelContext.saveOrLog()
        // PNG art is optional now that the vector fallback ships. Surface a
        // note (not a block) when the drop-in art isn't installed.
        if MascotVariantPreflight.missingAssets(for: variant) != nil {
            preflightError = "\(variant.displayName) is using the built-in drawn mascot. Drop PNG art into MascotAssets.xcassets to override (see References/gemini_workflow.md)."
        } else {
            preflightError = nil
        }
    }
}

/// A preview of the new reactions, available without fabricating any workout
/// or changing the live state, streaks, achievements, or history.
struct MascotReactionsGallery: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let variant: String
    @State private var selected: CharacterState = .training
    @State private var interactionCount = 0

    private var reactions: [CharacterState] {
        GrandLineSkin.isActive
            ? [.neutral, .training, .recovering, .comeback, .celebrating, .fasting, .thirsty, .urgent, .disappointed]
            : [.neutral, .training, .recovering, .comeback, .celebrating, .achievement,
               .fasting, .thirsty, .tired, .proud, .urgent, .disappointed]
    }

    @Environment(\.verticalSizeClass) private var verticalSize

    var body: some View {
        Group {
            if GrandLineSkin.isActive || dynamicTypeSize.isAccessibilitySize || verticalSize == .compact {
                ScrollView {
                    VStack(spacing: 16) { preview; choices }.padding()
                }
            } else {
                VStack(spacing: 0) {
                    preview.padding()
                    ScrollView { choices.padding(.horizontal).padding(.bottom) }
                }
            }
        }
        .navigationTitle(GrandLineSkin.isActive ? "Captain’s reactions" : variant == "kohaku" ? "Kohaku" : "Your companion")
        .navigationBarTitleDisplayMode(.inline)
        .background(DojoBackground())
    }

    private var preview: some View {
        VStack(spacing: 10) {
            Button { interactionCount += 1 } label: {
                AnimatedMascotView(state: selected, variant: variant,
                                   size: GrandLineSkin.isActive ? 180 : 138,
                                   interactionCount: interactionCount)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background { if !GrandLineSkin.isActive { DojoLandscape() } }
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Greet your companion")
            Text(GrandLineCaptain.displayName(for: selected)).font(.title2.bold())
            Text(explanation).font(.subheadline)
                .multilineTextAlignment(.center).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var choices: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()),
                                 count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 10) {
            ForEach(reactions, id: \.self) { state in
                Button { selected = state } label: {
                    HStack(spacing: 6) {
                        if GrandLineSkin.isActive {
                            Image(systemName: state.reactionSymbol ?? "sparkles")
                        } else {
                            MascotView(state: state, variant: variant)
                                .frame(width: 36, height: 36).accessibilityHidden(true)
                        }
                        Text(GrandLineCaptain.displayName(for: state))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if selected == state { Image(systemName: "checkmark").font(.caption.bold()) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .padding(8)
                    .foregroundStyle(Theme.textPrimary)
                    .dojoCardSurface(cornerRadius: 14)
                    .overlay {
                        if selected == state {
                            RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.kurenai, lineWidth: 2)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mascot.preview.\(state.rawValue)")
                .accessibilityAddTraits(selected == state ? .isSelected : [])
            }
        }
    }

    private var explanation: String {
        switch selected {
        case .fasting: return GrandLineSkin.isActive ? "The captain is waiting for the eating window." : "Your fasting window is active."
        case .tired: return "Time to slow down and get some rest."
        case .proud: return "A moment to enjoy a workout streak milestone."
        case .achievement: return "A trophy for a new lifting or swimming personal best."
        case .thirsty: return "Your water log is behind pace."
        case .urgent: return "A scheduled task is due."
        case .disappointed: return GrandLineSkin.isActive ? "A missed goal calls for a fresh start." : "An older pose kept here for the collection."
        case .training: return "A steady rhythm while your phone or Watch workout is in progress."
        case .recovering: return "A calm companion for rest and sick days. Your earned progress stays yours."
        case .comeback: return "A warm welcome after a break. A small session is enough to begin again."
        case .celebrating: return "A little celebration for a recorded workout. One daily win is enough."
        default: return "One small win at a time."
        }
    }
}

/// Asset preflight. Returns the missing asset filenames for a variant, or nil if
/// all are present in the bundle. Used by Settings + the auto-select onboarding
/// stub to fail cleanly when the user hasn't yet supplied PNGs.
enum MascotVariantPreflight {
    /// Returns nil if all assets exist; otherwise an array of missing asset names.
    static func missingAssets(for variant: MascotVariant, bundle: Bundle = .main) -> [String]? {
        let required = variant.requiredAssetNames
        let missing = required.filter { name in
            #if canImport(UIKit)
            UIImage(named: name, in: bundle, with: nil) == nil
            #else
            true
            #endif
        }
        return missing.isEmpty ? nil : missing
    }
}
