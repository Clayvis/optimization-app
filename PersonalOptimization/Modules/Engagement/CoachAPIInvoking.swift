import Foundation

// MARK: - API protocol for tests

protocol CoachAPIInvoking: Sendable {
    func complete(model: String,
                  systemPrompt: String,
                  userPrompt: String,
                  maxTokens: Int) async throws -> ClaudeAPIClient.Response
}

struct LiveCoachAPI: CoachAPIInvoking {
    func complete(model: String,
                  systemPrompt: String,
                  userPrompt: String,
                  maxTokens: Int) async throws -> ClaudeAPIClient.Response {
        try await ClaudeAPIClient.shared.complete(
            model: model,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            maxTokens: maxTokens
        )
    }
}
