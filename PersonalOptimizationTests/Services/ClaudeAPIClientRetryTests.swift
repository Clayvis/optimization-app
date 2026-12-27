import XCTest
@testable import PersonalOptimization

/// Answers by the model named in the request: Sonnet 5.6 declines, any other
/// model replies with text. nonisolated(unsafe) because the URL loading
/// system creates the protocol; the test resets the log first.
private final class DeclineStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var models: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let model = Self.model(in: request)
        Self.models.append(model)
        let body = model == ClaudeModel.sonnet56.rawValue
            ? #"{"content":[],"stop_reason":"refusal","usage":{"input_tokens":12,"output_tokens":0}}"#
            : #"{"content":[{"type":"thinking","thinking":"","signature":"s"},{"type":"text","text":"ok"}],"stop_reason":"end_turn","usage":{"input_tokens":12,"output_tokens":30}}"#
        // swiftlint:disable:next force_unwrapping
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["content-type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    /// URLSession hands a protocol the body as a stream.
    private static func model(in request: URLRequest) -> String {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                data.append(buffer, count: count)
            }
        }
        // try? justified - an unreadable body reads as no model, which the
        // test's own assertions then fail on.
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return json?["model"] as? String ?? ""
    }
}

/// Coverage for retry classification, fallback laddering, and JSON
/// resilience. We test the pure decision functions
/// (`isRetryable`, `shouldFallback`, `estimateTokens`, `decodeJSON`) and
/// the ClaudeModel.fallback ladder without a live HTTP round-trip — that
/// keeps the tests deterministic and offline.
final class ClaudeAPIClientRetryTests: XCTestCase {

    // MARK: - Retry classification

    func test_isRetryable_trueOn429() {
        XCTAssertTrue(ClaudeAPIClient.isRetryable(error: .http(429, "")))
    }

    func test_isRetryable_trueOn529() {
        XCTAssertTrue(ClaudeAPIClient.isRetryable(error: .http(529, "overloaded")))
    }

    func test_isRetryable_trueOn500Series() {
        for code in [500, 502, 503, 504, 599] {
            XCTAssertTrue(ClaudeAPIClient.isRetryable(error: .http(code, "")), "\(code) should be retryable")
        }
    }

    func test_isRetryable_falseOn400() {
        XCTAssertFalse(ClaudeAPIClient.isRetryable(error: .http(400, "bad")))
    }

    func test_isRetryable_falseOn401() {
        XCTAssertFalse(ClaudeAPIClient.isRetryable(error: .http(401, "auth")))
    }

    func test_isRetryable_trueOnTransport() {
        let transport = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        XCTAssertTrue(ClaudeAPIClient.isRetryable(error: .transport(transport)))
    }

    func test_isRetryable_falseOnMissingKey() {
        XCTAssertFalse(ClaudeAPIClient.isRetryable(error: .missingAPIKey))
    }

    func test_isRetryable_falseOnDecoding() {
        let inner = NSError(domain: "JSON", code: 1)
        XCTAssertFalse(ClaudeAPIClient.isRetryable(error: .decoding(inner)))
    }

    // MARK: - Fallback ladder

    func test_shouldFallback_trueOn529() {
        XCTAssertTrue(ClaudeAPIClient.shouldFallback(error: .http(529, "")))
    }

    func test_shouldFallback_trueOn500Series() {
        XCTAssertTrue(ClaudeAPIClient.shouldFallback(error: .http(503, "")))
    }

    func test_shouldFallback_trueOnAllRetriesFailed() {
        XCTAssertTrue(ClaudeAPIClient.shouldFallback(error: .allRetriesFailed(last: "x")))
    }

    func test_shouldFallback_falseOn400() {
        XCTAssertFalse(ClaudeAPIClient.shouldFallback(error: .http(400, "")))
    }

    func test_modelFallback_opusToSonnetToHaiku() {
        XCTAssertEqual(ClaudeModel.opus47.fallback, .sonnet46)
        XCTAssertEqual(ClaudeModel.sonnet46.fallback, .haiku45)
        XCTAssertNil(ClaudeModel.haiku45.fallback, "Haiku is the floor; no further fallback.")
    }

    func test_modelFallback_currentModelsStayInTheirGeneration() {
        XCTAssertEqual(ClaudeModel.opus56.fallback, .sonnet56)
        XCTAssertEqual(ClaudeModel.sonnet56.fallback, .haiku55)
        XCTAssertNil(ClaudeModel.haiku55.fallback, "Haiku is the floor; no further fallback.")
    }

    func test_modelFromString_unknownDefaultsToTheStandardModel() {
        XCTAssertEqual(ClaudeModel.from(string: "unknown-model-id"), .sonnet56)
        XCTAssertEqual(ClaudeModel.standard, .sonnet56)
        XCTAssertEqual(ClaudeModel.from(string: "claude-opus-4-7"), .opus47)
    }

    /// A stored choice from before the current models still reads as itself.
    func test_modelFromString_keepsAnEarlierStoredChoice() {
        XCTAssertEqual(ClaudeModel.from(string: "claude-sonnet-4-6"), .sonnet46)
        XCTAssertEqual(ClaudeModel.from(string: "claude-haiku-4-5-20251001"), .haiku45)
        XCTAssertFalse(ClaudeModel.sonnet46.isOffered)
        XCTAssertFalse(ClaudeModel.sonnet46.thinksBeforeAnswering)
    }

    /// The ids are Anthropic's exact strings, with no date suffix.
    func test_offeredModels_areTheCurrentThreeWithExactIDs() {
        XCTAssertEqual(ClaudeModel.offered, [.sonnet56, .opus56, .haiku55])
        XCTAssertEqual(ClaudeModel.offered.map(\.rawValue),
                       ["claude-sonnet-5-6", "claude-opus-5-6", "claude-haiku-5-5"])
        XCTAssertEqual(ClaudeModel.offered.map(\.displayName), ["Sonnet 5.6", "Opus 5.6", "Haiku 5.5"])
        XCTAssertTrue(ClaudeModel.offered.allSatisfy(\.thinksBeforeAnswering))
    }

    // MARK: - Request shape

    /// The earlier models get the request this client has always sent.
    func test_requestPlan_earlierModelIsUnchanged() {
        let plan = ClaudeAPIClient.requestPlan(model: .sonnet46, maxTokens: 256, effort: .medium)
        XCTAssertEqual(plan, ClaudeAPIClient.RequestPlan(maxTokens: 256, effort: nil, timeout: 30))
    }

    /// The current models think first and thinking counts toward the cap, so
    /// the cap is the answer plus 30% plus room for thinking.
    func test_requestPlan_currentModelLeavesRoomForThinking() {
        let quote = ClaudeAPIClient.requestPlan(model: .haiku55, maxTokens: 64, effort: nil)
        XCTAssertEqual(quote, ClaudeAPIClient.RequestPlan(maxTokens: 64 + 20 + 1_024, effort: .low, timeout: 60))
        let workout = ClaudeAPIClient.requestPlan(model: .sonnet56, maxTokens: 2_000, effort: nil)
        XCTAssertEqual(workout, ClaudeAPIClient.RequestPlan(maxTokens: 2_000 + 600 + 4_096, effort: .medium, timeout: 120))
        let lab = ClaudeAPIClient.requestPlan(model: .opus56, maxTokens: 700, effort: .medium)
        XCTAssertEqual(lab.effort, .medium, "A caller's effort wins over the size rule")
        XCTAssertEqual(lab.maxTokens, 700 + 210 + 4_096)
    }

    func test_requestBody_currentModelSendsEffortAndEarlierModelDoesNot() throws {
        let current = ClaudeAPIClient.requestPlan(model: .sonnet56, maxTokens: 256, effort: nil)
        let body = try ClaudeAPIClient.requestBody(model: .sonnet56, systemPrompt: "s", userPrompt: "u", plan: current)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "claude-sonnet-5-6")
        XCTAssertEqual(json["max_tokens"] as? Int, current.maxTokens)
        XCTAssertEqual((json["output_config"] as? [String: Any])?["effort"] as? String, "low")
        XCTAssertNil(json["thinking"], "Thinking is left to the model's default")
        XCTAssertNil(json["temperature"])

        let earlier = ClaudeAPIClient.requestPlan(model: .haiku45, maxTokens: 256, effort: nil)
        let earlierBody = try ClaudeAPIClient.requestBody(model: .haiku45, systemPrompt: "s", userPrompt: "u",
                                                          plan: earlier)
        let earlierJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: earlierBody) as? [String: Any])
        XCTAssertEqual(earlierJSON["max_tokens"] as? Int, 256)
        XCTAssertNil(earlierJSON["output_config"], "Haiku 4.5 rejects an effort level")
    }

    // MARK: - Reading a reply

    func test_parseResponse_skipsThinkingBlocksAndKeepsTheText() throws {
        let raw = #"{"content":[{"type":"thinking","thinking":"","signature":"abc"},{"type":"text","text":"Drink water."}],"stop_reason":"end_turn","usage":{"input_tokens":40,"output_tokens":90}}"#
        let reply = try ClaudeAPIClient.parseResponse(Data(raw.utf8), model: .sonnet56)
        XCTAssertEqual(reply.text, "Drink water.")
        XCTAssertEqual(reply.inputTokens, 40)
        XCTAssertEqual(reply.outputTokens, 90)
        XCTAssertEqual(reply.modelUsed, .sonnet56)
    }

    func test_parseResponse_declinedRequestThrowsNoAnswer() {
        for raw in [
            #"{"content":[],"stop_reason":"refusal","stop_details":{"category":"cyber"},"usage":{"input_tokens":40,"output_tokens":0}}"#,
            #"{"stop_reason":"refusal","usage":{"input_tokens":40,"output_tokens":0}}"#
        ] {
            XCTAssertThrowsError(try ClaudeAPIClient.parseResponse(Data(raw.utf8), model: .opus56)) { error in
                XCTAssertEqual(error as? ClaudeAPIError, .noAnswer(stopReason: "refusal"))
            }
        }
    }

    /// Thinking can use the whole cap; a reply with no text is not an answer.
    func test_parseResponse_replyWithNoTextThrowsNoAnswer() {
        let raw = #"{"content":[{"type":"thinking","thinking":"","signature":"abc"}],"stop_reason":"max_tokens","usage":{"input_tokens":40,"output_tokens":1100}}"#
        XCTAssertThrowsError(try ClaudeAPIClient.parseResponse(Data(raw.utf8), model: .haiku55)) { error in
            XCTAssertEqual(error as? ClaudeAPIError, .noAnswer(stopReason: "max_tokens"))
        }
    }

    func test_noAnswer_fallsBackButIsNotRetriedOnTheSameModel() {
        XCTAssertTrue(ClaudeAPIClient.shouldFallback(error: .noAnswer(stopReason: "refusal")))
        XCTAssertFalse(ClaudeAPIClient.isRetryable(error: .noAnswer(stopReason: "refusal")))
    }

    /// End to end through the client: Sonnet 5.6 declines, so the same
    /// request goes to Haiku 5.5 and its text comes back.
    func test_declinedRequest_fallsBackToTheNextModel() async throws {
        DeclineStubURLProtocol.models = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeclineStubURLProtocol.self]
        let client = ClaudeAPIClient(session: URLSession(configuration: configuration),
                                     consentGranted: { true }, apiKeyProvider: { "test-key" })
        let reply = try await client.complete(model: .sonnet56, systemPrompt: "system", userPrompt: "user",
                                              maxTokens: 64, allowFallback: true, budget: nil)
        XCTAssertEqual(reply.text, "ok")
        XCTAssertEqual(reply.modelUsed, .haiku55)
        XCTAssertEqual(DeclineStubURLProtocol.models, ["claude-sonnet-5-6", "claude-haiku-5-5"],
                       "A declined request is not retried on the same model")
    }

    /// With fallback off, the declined request is reported as it is.
    func test_declinedRequest_withoutFallbackThrowsNoAnswer() async {
        DeclineStubURLProtocol.models = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeclineStubURLProtocol.self]
        let client = ClaudeAPIClient(session: URLSession(configuration: configuration),
                                     consentGranted: { true }, apiKeyProvider: { "test-key" })
        do {
            _ = try await client.complete(model: .sonnet56, systemPrompt: "system", userPrompt: "user",
                                          maxTokens: 64, allowFallback: false, budget: nil)
            XCTFail("A declined request is not an answer")
        } catch {
            XCTAssertEqual(error as? ClaudeAPIError, .noAnswer(stopReason: "refusal"))
        }
        XCTAssertEqual(DeclineStubURLProtocol.models, ["claude-sonnet-5-6"])
    }

    // MARK: - Prices

    func test_costCents_usesEachModelsListPrices() {
        // 1,000,000 in and 1,000,000 out: $2 + $10 on Sonnet 5.6.
        XCTAssertEqual(ClaudeModel.costCents(modelID: "claude-sonnet-5-6", inputTokens: 1_000_000,
                                             outputTokens: 1_000_000), 1_200)
        XCTAssertEqual(ClaudeModel.costCents(modelID: "claude-opus-5-6", inputTokens: 1_000_000,
                                             outputTokens: 1_000_000), 2_400)
        XCTAssertEqual(ClaudeModel.costCents(modelID: "claude-haiku-5-5", inputTokens: 1_000_000,
                                             outputTokens: 1_000_000), 60)
        // A schedule call: 3,000 in at $3 and 1,500 out at $15 per million is 3.15 cents.
        XCTAssertEqual(ClaudeModel.costCents(modelID: "claude-sonnet-4-6", inputTokens: 3_000,
                                             outputTokens: 1_500), 3)
        XCTAssertEqual(ClaudeModel.costCents(modelID: "claude-sonnet-5-6", inputTokens: 0, outputTokens: 0), 0)
    }

    // MARK: - Daily AI use choices

    func test_budgetChoices_mapToTokenCountsAndBack() {
        XCTAssertEqual(AIBudgetChoice.allCases.map(\.tokens), [0, 25_000, 50_000, 150_000])
        XCTAssertEqual(AIBudgetChoice(tokens: 50_000), .standard, "The profile's default is the Standard choice")
        XCTAssertEqual(AIBudgetChoice(tokens: 0), .off)
        XCTAssertNil(AIBudgetChoice(tokens: 35_000), "A count from the old stepper is shown as its own row")
    }

    func test_budgetCostCeiling_countsEveryTokenAtTheOutputPrice() {
        XCTAssertEqual(AIBudgetChoice.dailyCostCeiling(tokens: 50_000, model: .sonnet56), "$0.50")
        XCTAssertEqual(AIBudgetChoice.dailyCostCeiling(tokens: 50_000, model: .opus56), "$1.00")
        XCTAssertEqual(AIBudgetChoice.dailyCostCeiling(tokens: 50_000, model: .haiku55), "$0.03",
                       "2.5 cents rounds up")
        XCTAssertEqual(AIBudgetChoice.dailyCostCeiling(tokens: 150_000, model: .opus47), "$3.75")
        XCTAssertEqual(AIBudgetChoice.dailyCostCeiling(tokens: 0, model: .sonnet56), "$0.00")
    }

    // MARK: - Token estimation

    func test_estimateTokens_roughly4CharsPerToken() {
        let system = String(repeating: "x", count: 400)
        let user = String(repeating: "y", count: 800)
        // 400+800 chars → 1200 / 4 = 300 + maxTokens(256) = 556.
        XCTAssertEqual(ClaudeAPIClient.estimateTokens(systemPrompt: system, userPrompt: user, maxTokens: 256), 556)
    }

    func test_estimateTokens_zeroPromptsReturnsMaxTokensOnly() {
        XCTAssertEqual(ClaudeAPIClient.estimateTokens(systemPrompt: "", userPrompt: "", maxTokens: 512), 512)
    }

    // MARK: - JSON decode

    struct SamplePayload: Codable, Equatable {
        let name: String
        let count: Int
    }

    func test_decodeJSON_plainJSON() throws {
        let raw = #"{"name":"clay","count":42}"#
        let out = try ClaudeAPIClient.decodeJSON(raw, as: SamplePayload.self)
        XCTAssertEqual(out, SamplePayload(name: "clay", count: 42))
    }

    func test_decodeJSON_stripsTripleBacktickFence() throws {
        let raw = """
        ```json
        {"name":"clay","count":42}
        ```
        """
        let out = try ClaudeAPIClient.decodeJSON(raw, as: SamplePayload.self)
        XCTAssertEqual(out, SamplePayload(name: "clay", count: 42))
    }

    func test_decodeJSON_throwsOnMalformed() {
        XCTAssertThrowsError(try ClaudeAPIClient.decodeJSON("not json", as: SamplePayload.self)) { error in
            guard case ClaudeAPIError.decoding = error else {
                XCTFail("Expected ClaudeAPIError.decoding, got \(error)")
                return
            }
        }
    }
}
