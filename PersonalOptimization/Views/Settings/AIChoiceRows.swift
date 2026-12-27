import SwiftUI

/// The model choice, shared by Settings and setup. It offers the current
/// models. A stored earlier model stays selected, marked "(older)", until
/// the person picks a current one: nothing is switched for them.
struct AIModelPicker: View {
    @Binding var modelID: String

    private var stored: ClaudeModel? { ClaudeModel(rawValue: modelID) }

    var body: some View {
        Picker("Model", selection: $modelID) {
            ForEach(ClaudeModel.offered, id: \.rawValue) { model in
                Text(model.displayName).tag(model.rawValue)
            }
            if stored?.isOffered != true {
                Text("\(stored?.displayName ?? modelID) (older)").tag(modelID)
            }
        }
        .accessibilityIdentifier("ai.model")
        Text(stored?.summary
             ?? String(localized: "This version of the app does not know this model, so requests use \(ClaudeModel.standard.displayName).")
        )
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// The daily AI allowance as plain choices, shared by Settings and setup,
/// with what the choice can cost on the chosen model. An amount from the
/// older stepper stays selected as its own row until another is picked.
struct AIBudgetPicker: View {
    @Binding var tokens: Int
    let modelID: String

    var body: some View {
        Picker("Daily AI use", selection: $tokens) {
            ForEach(AIBudgetChoice.allCases) { choice in
                Text(choice.title).tag(choice.tokens)
            }
            if AIBudgetChoice(tokens: tokens) == nil {
                Text("Custom (\(tokens.formatted()) tokens)").tag(tokens)
            }
        }
        .accessibilityIdentifier("ai.dailyUse")
        Text(caption)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var caption: String {
        let choice = AIBudgetChoice(tokens: tokens)
        guard tokens > 0 else { return AIBudgetChoice.off.detail }
        let model = ClaudeModel.from(string: modelID)
        let cost = AIBudgetChoice.dailyCostCeiling(tokens: tokens, model: model)
        let lead = choice?.detail ?? String(localized: "An amount set before these choices.")
        return String(localized: "\(lead) Up to about \(cost) a day on \(model.displayName) at Anthropic's list prices.")
    }
}

/// The Coach's voices, in the order Settings and setup list them. The id is
/// what `UserProfile.motivationStyle` stores.
enum CoachStyleOption {
    static let all: [(id: String, title: String)] = [
        ("balanced", String(localized: "Balanced")),
        ("stoic", String(localized: "Stoic")),
        ("holistic", String(localized: "Holistic")),
        ("warrior", String(localized: "Warrior")),
        ("spiritual", String(localized: "Spiritual")),
        ("scientific", String(localized: "Scientific")),
        ("custom", String(localized: "Custom"))
    ]
}
