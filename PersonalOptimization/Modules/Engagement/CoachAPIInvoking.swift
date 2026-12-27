import Foundation

// MARK: - API protocol for tests

protocol CoachAPIInvoking: Sendable {
    func complete(model: String,
                  systemPrompt: String,
                  userPrompt: String,
                  maxTokens: Int) async throws -> ClaudeAPIClient.Response
}

struct LiveCoachAPI: CoachAPIInvoking {
    /// The daily allowance these calls are checked against and counted in
    /// (Settings > Coach and AI > Daily AI use). nil skips both, for a caller
    /// with no store to read.
    let budget: TokenBudgetService?

    init(budget: TokenBudgetService? = nil) {
        self.budget = budget
    }

    func complete(model: String,
                  systemPrompt: String,
                  userPrompt: String,
                  maxTokens: Int) async throws -> ClaudeAPIClient.Response {
        try await ClaudeAPIClient.shared.complete(
            model: model,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            maxTokens: maxTokens,
            budget: budget
        )
    }
}
