import Foundation

/// Configurable model identifiers. The current models come first; the
/// earlier ones stay so a stored choice keeps working and old records keep
/// their names. Adding a model? Update `offered`, `fallback`,
/// `thinksBeforeAnswering` and `centsPerMillion` together.
enum ClaudeModel: String, CaseIterable, Codable, Sendable {
    case opus56 = "claude-opus-5-6"
    case sonnet56 = "claude-sonnet-5-6"
    case haiku55 = "claude-haiku-5-5"
    case opus47 = "claude-opus-4-7"
    case sonnet46 = "claude-sonnet-4-6"
    case haiku45 = "claude-haiku-4-5-20251001"

    /// The model a new profile starts on, and the one an unknown id reads as.
    static let standard: ClaudeModel = .sonnet56

    /// The models Settings and setup offer, in the order shown.
    static let offered: [ClaudeModel] = [.sonnet56, .opus56, .haiku55]

    var isOffered: Bool { Self.offered.contains(self) }

    /// "Sonnet 5.6" and so on, as Anthropic names them.
    var displayName: String {
        switch self {
        case .opus56: return "Opus 5.6"
        case .sonnet56: return "Sonnet 5.6"
        case .haiku55: return "Haiku 5.5"
        case .opus47: return "Opus 4.7"
        case .sonnet46: return "Sonnet 4.6"
        case .haiku45: return "Haiku 4.5"
        }
    }

    /// One line on what the model is for, shown under the model choice.
    var summary: String {
        switch self {
        case .sonnet56: return String(localized: "Balanced. The usual choice.")
        case .opus56: return String(localized: "Most capable. Twice the price of Sonnet 5.6. It needs 30-day data retention on your Anthropic account.")
        case .haiku55: return String(localized: "Fastest, and the lowest price by a wide margin.")
        case .opus47, .sonnet46, .haiku45:
            return String(localized: "An earlier model. It keeps working until you pick a current one.")
        }
    }

    /// Each generation falls back inside itself, so a request never changes
    /// shape on the way down.
    var fallback: ClaudeModel? {
        switch self {
        case .opus56: return .sonnet56
        case .sonnet56: return .haiku55
        case .haiku55: return nil
        case .opus47: return .sonnet46
        case .sonnet46: return .haiku45
        case .haiku45: return nil
        }
    }

    /// The current models always think before they answer, and it cannot be
    /// turned off. `ClaudeAPIClient.requestPlan` sizes their requests for it.
    var thinksBeforeAnswering: Bool {
        switch self {
        case .opus56, .sonnet56, .haiku55: return true
        case .opus47, .sonnet46, .haiku45: return false
        }
    }

    /// Anthropic's list prices in US cents per million tokens, as of
    /// December 2026. Haiku 5.5 is the rate for prompts up to 100,000 tokens,
    /// far above anything this app sends.
    var centsPerMillion: (input: Int, output: Int) {
        switch self {
        case .opus56: return (400, 2_000)
        case .sonnet56: return (200, 1_000)
        case .haiku55: return (10, 50)
        case .opus47: return (500, 2_500)
        case .sonnet46: return (300, 1_500)
        case .haiku45: return (100, 500)
        }
    }

    static func from(string: String) -> ClaudeModel {
        ClaudeModel(rawValue: string) ?? .standard
    }

    /// What a call cost in US cents at list prices, rounded to the nearest
    /// cent. An id this build does not know is priced as the standard model.
    static func costCents(modelID: String, inputTokens: Int, outputTokens: Int) -> Int {
        let prices = from(string: modelID).centsPerMillion
        let millionths = max(0, inputTokens) * prices.input + max(0, outputTokens) * prices.output
        return (millionths + 500_000) / 1_000_000
    }
}

/// How much the current models think before they answer, sent as
/// `output_config.effort`. Short replies run at `low`; plans run at `medium`,
/// those models' own default. The earlier models take no effort level.
enum ClaudeEffort: String, Sendable, Equatable {
    case low, medium

    /// The level for a reply capped at `maxTokens` when the caller names none.
    static func standard(forMaxTokens maxTokens: Int) -> ClaudeEffort {
        maxTokens >= 1_024 ? .medium : .low
    }

    /// Room added to `max_tokens` for thinking, which counts toward the cap.
    var thinkingAllowance: Int {
        switch self {
        case .low: return 1_024
        case .medium: return 4_096
        }
    }

    /// Seconds to wait for the reply.
    var timeout: TimeInterval {
        switch self {
        case .low: return 60
        case .medium: return 120
        }
    }
}

/// The daily AI allowance as plain choices. The profile stores a token count
/// (`UserProfile.dailyTokenBudget`); 0 turns the AI calls off. A count from
/// before these choices matches none of them and is shown as its own row.
enum AIBudgetChoice: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case light = 25_000
    case standard = 50_000
    case heavy = 150_000

    var id: Int { rawValue }
    var tokens: Int { rawValue }

    init?(tokens: Int) { self.init(rawValue: tokens) }

    var title: String {
        switch self {
        case .off: return String(localized: "Off")
        case .light: return String(localized: "Light")
        case .standard: return String(localized: "Standard")
        case .heavy: return String(localized: "Heavy")
        }
    }

    /// What the allowance is for, in a line.
    var detail: String {
        switch self {
        case .off: return String(localized: "No AI calls. Workouts and quotes come from the app's own library.")
        case .light: return String(localized: "A daily insight and a plan or two.")
        case .standard: return String(localized: "Insights, plans and a few refreshes each day.")
        case .heavy: return String(localized: "Many refreshes and schedule rebuilds in a day.")
        }
    }

    /// The most a day at `tokens` can cost on `model`, as "$0.50": every
    /// token counted at the output price, the higher of the two, and rounded
    /// up to a cent. One call can run past the allowance, so it is a guide.
    static func dailyCostCeiling(tokens: Int, model: ClaudeModel) -> String {
        let millionths = max(0, tokens) * model.centsPerMillion.output
        let cents = (millionths + 999_999) / 1_000_000
        return "$\(cents / 100).\(cents % 100 < 10 ? "0" : "")\(cents % 100)"
    }
}
