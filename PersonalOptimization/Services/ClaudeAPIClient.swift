import Foundation
import os

enum ClaudeAPIError: LocalizedError, Equatable {
    case missingAPIKey
    /// The user has not allowed sending data to Anthropic (AIConsent).
    case consentRequired
    case invalidResponse
    case http(Int, String)
    case decoding(Error)
    case transport(Error)
    case budgetExceeded(spentToday: Int, dailyBudget: Int, estimated: Int)
    case allRetriesFailed(last: String)
    /// A 2xx reply with no answer text: the model declined (`refusal`), or
    /// the reply stopped before any text (for example `max_tokens`).
    case noAnswer(stopReason: String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Anthropic API key is not set in Keychain"
        case .consentRequired:
            return "AI features are off. Allow sharing with Anthropic in Settings > Coach and AI to use them."
        case .invalidResponse:
            return "Anthropic API returned an unexpected response"
        case .http(let code, let body):
            return "Anthropic API HTTP \(code): \(body)"
        case .decoding(let underlying):
            return "Failed to decode response: \(underlying.localizedDescription)"
        case .transport(let underlying):
            return "Network error: \(underlying.localizedDescription)"
        case .budgetExceeded(_, let budget, _):
            return budget <= 0
                ? "Daily AI use is set to Off. Change it in Settings > Coach and AI to use the AI features."
                : "Today's AI allowance is used up. It starts again tomorrow, or raise Daily AI use in Settings > Coach and AI."
        case .allRetriesFailed(let last):
            return "All retries exhausted: \(last)"
        case .noAnswer(let stopReason):
            return stopReason == "refusal"
                ? "Claude declined this request."
                : "Claude returned no text (stop reason: \(stopReason))."
        }
    }

    static func == (lhs: ClaudeAPIError, rhs: ClaudeAPIError) -> Bool {
        lhs.localizedDescription == rhs.localizedDescription
    }
}

/// Anthropic Messages API client. Resilient single-shot prompts:
/// - exponential backoff with jitter for 5xx / 429 / 529 (overloaded)
/// - daily token budget enforcement via TokenBudgetService
/// - model fallback (Opus -> Sonnet -> Haiku) on retry exhaustion, on a
///   declined request and on a reply with no text
/// - configurable model strings (no hardcoded strings inside the client)
/// - for the current models, which always think before they answer: an
///   explicit effort level, room for thinking in `max_tokens`, and a longer
///   wait (see `requestPlan`)
///
/// Public surface keeps a String-based `complete(model:...)` overload so older
/// call sites compile unchanged; the canonical entry point is the
/// `ClaudeModel`-typed overload below.
struct ClaudeAPIClient: Sendable {
    struct Response: Sendable {
        let text: String
        let inputTokens: Int
        let outputTokens: Int
        let modelUsed: ClaudeModel
        var totalTokens: Int { inputTokens + outputTokens }
    }

    static let shared = ClaudeAPIClient()

    private let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    private let anthropicVersion = "2023-06-01"
    private let session: URLSession
    private let logger = Logger.api
    /// The consent gate. Every request passes through it (see `AIConsent`).
    private let consentGranted: @Sendable () -> Bool
    private let apiKeyProvider: @Sendable () throws -> String

    /// Retry policy: max 3 attempts, base 500ms, cap 8s, jitter 0.2.
    private let maxAttempts = 3
    private let baseDelayMs: UInt64 = 500
    private let capDelayMs: UInt64 = 8_000

    /// - Parameters:
    ///   - consentGranted: Whether the user allowed sharing with Anthropic.
    ///     Tests pass their own; the app reads `AIConsent`.
    ///   - apiKeyProvider: The user's Anthropic key. Tests pass their own; the
    ///     app reads the Keychain.
    init(session: URLSession = .shared,
         consentGranted: @escaping @Sendable () -> Bool = { AIConsent.isGranted() },
         apiKeyProvider: @escaping @Sendable () throws -> String = { try KeychainService.shared.getApiKey() }) {
        self.session = session
        self.consentGranted = consentGranted
        self.apiKeyProvider = apiKeyProvider
    }

    /// Legacy entry point: accepts the model as a String for compatibility with
    /// CoachService and DiagnosticsView which read `profile.anthropicModel`.
    /// Internally wraps the typed `ClaudeModel` overload.
    func complete(model: String,
                  systemPrompt: String,
                  userPrompt: String,
                  maxTokens: Int = 256,
                  budget: TokenBudgetService? = nil) async throws -> Response {
        try await complete(
            model: ClaudeModel.from(string: model),
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            maxTokens: maxTokens,
            allowFallback: true,
            budget: budget
        )
    }

    /// Canonical entry point. Single-shot completion with retries and optional
    /// model fallback. `budget` may be nil for callers that opt out of daily
    /// cap enforcement (mainly background tasks that already track usage
    /// elsewhere).
    /// `maxTokens` is the room the answer needs. `effort` applies to the
    /// current models only; nil picks a level from `maxTokens`
    /// (`ClaudeEffort.standard`).
    /// - Throws: `ClaudeAPIError.consentRequired` before anything is sent when
    ///   the user has not allowed sharing with Anthropic; other
    ///   `ClaudeAPIError` cases for key, budget, HTTP and decoding failures.
    func complete(model: ClaudeModel,
                  systemPrompt: String,
                  userPrompt: String,
                  maxTokens: Int = 256,
                  effort: ClaudeEffort? = nil,
                  allowFallback: Bool = true,
                  budget: TokenBudgetService? = nil) async throws -> Response {
        try requireConsent()
        if let budget {
            let estimate = Self.estimateTokens(systemPrompt: systemPrompt, userPrompt: userPrompt, maxTokens: maxTokens)
            // TokenBudgetService is MainActor-isolated; hop to read.
            let exceedInfo: (exceeded: Bool, spent: Int, cap: Int) = await MainActor.run {
                (budget.wouldExceed(estimatedTokens: estimate), budget.spentToday(), budget.dailyBudget)
            }
            if exceedInfo.exceeded {
                throw ClaudeAPIError.budgetExceeded(
                    spentToday: exceedInfo.spent,
                    dailyBudget: exceedInfo.cap,
                    estimated: estimate
                )
            }
        }

        var currentModel = model
        while true {
            do {
                let response = try await callWithRetry(
                    model: currentModel,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    maxTokens: maxTokens,
                    effort: effort
                )
                if let budget {
                    await MainActor.run {
                        budget.record(inputTokens: response.inputTokens, outputTokens: response.outputTokens)
                    }
                }
                return response
            } catch let error as ClaudeAPIError {
                guard allowFallback, let fallback = currentModel.fallback, Self.shouldFallback(error: error) else {
                    throw error
                }
                logger.warning("Falling back from \(currentModel.rawValue, privacy: .public) to \(fallback.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
                currentModel = fallback
            }
        }
    }

    private func callWithRetry(model: ClaudeModel,
                               systemPrompt: String,
                               userPrompt: String,
                               maxTokens: Int,
                               effort: ClaudeEffort?) async throws -> Response {
        var lastErrorDescription = "unknown"
        for attempt in 1...maxAttempts {
            do {
                return try await singleCall(
                    model: model,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    maxTokens: maxTokens,
                    effort: effort
                )
            } catch let error as ClaudeAPIError {
                lastErrorDescription = error.localizedDescription
                guard Self.isRetryable(error: error), attempt < maxAttempts else {
                    throw error
                }
                let delay = computeBackoff(attempt: attempt)
                logger.warning("Retry \(attempt, privacy: .public)/\(self.maxAttempts, privacy: .public) for \(model.rawValue, privacy: .public) after \(delay, privacy: .public)ms: \(error.localizedDescription, privacy: .public)")
                try? await Task.sleep(nanoseconds: delay * 1_000_000)  // MARK: try? justified - best-effort; failure logged inside the called function.
            }
        }
        throw ClaudeAPIError.allRetriesFailed(last: lastErrorDescription)
    }

    private func singleCall(model: ClaudeModel,
                            systemPrompt: String,
                            userPrompt: String,
                            maxTokens: Int,
                            effort: ClaudeEffort?) async throws -> Response {
        // Checked again here because this is the only place a request is
        // built: nothing leaves the device without consent, even on a retry
        // or fallback that runs after the user withdrew it.
        try requireConsent()
        let apiKey: String
        do {
            apiKey = try apiKeyProvider()
        } catch {
            throw ClaudeAPIError.missingAPIKey
        }
        guard !apiKey.isEmpty else { throw ClaudeAPIError.missingAPIKey }

        let plan = Self.requestPlan(model: model, maxTokens: maxTokens, effort: effort)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = plan.timeout
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(anthropicVersion, forHTTPHeaderField: "anthropic-version")
        request.httpBody = try Self.requestBody(model: model, systemPrompt: systemPrompt,
                                                userPrompt: userPrompt, plan: plan)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ClaudeAPIError.invalidResponse
            }
            guard (200...299).contains(http.statusCode) else {
                let bodyText = String(data: data, encoding: .utf8) ?? ""
                throw ClaudeAPIError.http(http.statusCode, bodyText)
            }
            let parsed = try Self.parseResponse(data, model: model)
            logger.info("Claude \(model.rawValue, privacy: .public) tokens in=\(parsed.inputTokens, privacy: .public) out=\(parsed.outputTokens, privacy: .public)")
            return parsed
        } catch let apiError as ClaudeAPIError {
            throw apiError
        } catch {
            throw ClaudeAPIError.transport(error)
        }
    }

    /// What one request sends for a model: the `max_tokens` cap, the effort
    /// level (nil leaves `output_config` out) and how long to wait.
    struct RequestPlan: Equatable, Sendable {
        let maxTokens: Int
        let effort: ClaudeEffort?
        let timeout: TimeInterval
    }

    /// The earlier models get the request this client has always sent. The
    /// current models always think before they answer, thinking counts toward
    /// `max_tokens`, and their tokenizer counts the same text as about 30%
    /// more tokens. So they get an explicit effort level, an answer cap raised
    /// by 30% plus room for thinking, and a longer wait: nothing arrives
    /// until the whole reply is written.
    static func requestPlan(model: ClaudeModel, maxTokens: Int, effort: ClaudeEffort?) -> RequestPlan {
        guard model.thinksBeforeAnswering else {
            return RequestPlan(maxTokens: maxTokens, effort: nil, timeout: 30)
        }
        let level = effort ?? ClaudeEffort.standard(forMaxTokens: maxTokens)
        let answerCap = maxTokens + (maxTokens * 3 + 9) / 10
        return RequestPlan(maxTokens: answerCap + level.thinkingAllowance, effort: level, timeout: level.timeout)
    }

    /// The JSON body of one request.
    static func requestBody(model: ClaudeModel, systemPrompt: String, userPrompt: String,
                            plan: RequestPlan) throws -> Data {
        let body = MessagesRequest(
            model: model.rawValue,
            maxTokens: plan.maxTokens,
            system: systemPrompt,
            messages: [.init(role: "user", content: userPrompt)],
            outputConfig: plan.effort.map { MessagesRequest.OutputConfig(effort: $0.rawValue) }
        )
        return try JSONEncoder().encode(body)
    }

    /// Reads a 2xx reply. Blocks are read by type: a reply from a model that
    /// thinks starts with `thinking` blocks, which carry no answer text. A
    /// declined request (`stop_reason` "refusal") and a reply with no text
    /// throw `noAnswer`, so no caller mistakes them for an answer.
    static func parseResponse(_ data: Data, model: ClaudeModel) throws -> Response {
        let decoded: MessagesResponse
        do {
            decoded = try JSONDecoder().decode(MessagesResponse.self, from: data)
        } catch {
            throw ClaudeAPIError.decoding(error)
        }
        if decoded.stopReason == "refusal" {
            throw ClaudeAPIError.noAnswer(stopReason: "refusal")
        }
        let text = decoded.content.filter { $0.type == "text" }.compactMap(\.text).joined(separator: "\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ClaudeAPIError.noAnswer(stopReason: decoded.stopReason ?? "none")
        }
        return Response(text: text, inputTokens: decoded.usage.inputTokens,
                        outputTokens: decoded.usage.outputTokens, modelUsed: model)
    }

    private func requireConsent() throws {
        guard consentGranted() else {
            logger.info("AI request blocked: the user has not allowed sharing with Anthropic")
            throw ClaudeAPIError.consentRequired
        }
    }

    /// Exponential backoff with bounded jitter.
    /// delay = min(cap, base * 2^(attempt-1)) * (1 + rand[-jitter, +jitter])
    private func computeBackoff(attempt: Int) -> UInt64 {
        let exp = baseDelayMs << (attempt - 1)
        let bounded = min(exp, capDelayMs)
        let jitterPct = Double.random(in: -0.2...0.2)
        let jittered = Double(bounded) * (1.0 + jitterPct)
        return UInt64(max(50, jittered))
    }

    /// Identify retryable conditions: 429 (rate limit), 5xx (server), 529 (overloaded), transport.
    static func isRetryable(error: ClaudeAPIError) -> Bool {
        switch error {
        case .http(let code, _):
            return code == 429 || code == 529 || (500...599).contains(code)
        case .transport:
            return true
        default:
            return false
        }
    }

    /// Worth falling back to the smaller model: persistent overload or
    /// quota, a declined request, or a reply that ended before any text.
    static func shouldFallback(error: ClaudeAPIError) -> Bool {
        switch error {
        case .http(let code, _):
            return code == 429 || code == 529 || (500...599).contains(code)
        case .allRetriesFailed, .noAnswer:
            return true
        default:
            return false
        }
    }

    /// Crude pre-call token estimate. ~4 chars/token rule + max_tokens for output.
    static func estimateTokens(systemPrompt: String, userPrompt: String, maxTokens: Int) -> Int {
        let inputChars = systemPrompt.count + userPrompt.count
        return (inputChars / 4) + maxTokens
    }

    /// Decodes a model's text output as JSON. Tolerates the common Claude
    /// quirk of wrapping JSON in a ```json ... ``` fence by stripping the
    /// fence before decoding. Throws ClaudeAPIError.decoding on syntax error.
    static func decodeJSON<T: Decodable>(_ text: String, as type: T.Type) throws -> T {
        let cleaned = stripCodeFence(from: text)
        guard let data = cleaned.data(using: .utf8) else {
            throw ClaudeAPIError.decoding(NSError(domain: "ClaudeAPIClient", code: -1,
                                                  userInfo: [NSLocalizedDescriptionKey: "Empty UTF-8 conversion"]))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw ClaudeAPIError.decoding(error)
        }
    }

    private static func stripCodeFence(from text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let firstNewline = s.firstIndex(of: "\n") {
                s = String(s[s.index(after: firstNewline)...])
            }
        }
        if s.hasSuffix("```") {
            s = String(s.dropLast(3))
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct MessagesRequest: Encodable {
    let model: String
    let maxTokens: Int
    let system: String
    let messages: [Message]
    /// Left out of the JSON when nil (the earlier models).
    let outputConfig: OutputConfig?

    enum CodingKeys: String, CodingKey {
        case model
        case maxTokens = "max_tokens"
        case system
        case messages
        case outputConfig = "output_config"
    }

    struct Message: Encodable {
        let role: String
        let content: String
    }

    struct OutputConfig: Encodable {
        let effort: String
    }
}

private struct MessagesResponse: Decodable {
    let content: [ContentBlock]
    let usage: Usage
    let stopReason: String?

    enum CodingKeys: String, CodingKey {
        case content
        case usage
        case stopReason = "stop_reason"
    }

    /// A declined request can come back with no `content` at all.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        content = try container.decodeIfPresent([ContentBlock].self, forKey: .content) ?? []
        usage = try container.decode(Usage.self, forKey: .usage)
        stopReason = try container.decodeIfPresent(String.self, forKey: .stopReason)
    }

    struct ContentBlock: Decodable {
        let type: String
        let text: String?
    }

    struct Usage: Decodable {
        let inputTokens: Int
        let outputTokens: Int

        enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
        }
    }
}
