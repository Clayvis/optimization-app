import XCTest
@testable import PersonalOptimization

/// Records every request the client sends and answers with a canned Messages
/// API reply. nonisolated(unsafe) because the URL loading system creates the
/// protocol; tests reset the log before each case.
private final class ConsentStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        let body = #"{"content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":3,"output_tokens":1}}"#
        // swiftlint:disable:next force_unwrapping
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["content-type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// The consent gate in ClaudeAPIClient (App Review 5.1.2(i)): nothing goes to
/// Anthropic until the user allows it, and withdrawing stops it again.
final class AIConsentGateTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "ai-consent-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        ConsentStubURLProtocol.requests = []
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        ConsentStubURLProtocol.requests = []
        super.tearDown()
    }

    /// A client whose consent reads this test's defaults and whose network
    /// is the stub, so nothing real is sent.
    private func client() -> ClaudeAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConsentStubURLProtocol.self]
        let name = suiteName
        return ClaudeAPIClient(
            session: URLSession(configuration: configuration),
            // swiftlint:disable:next force_unwrapping
            consentGranted: { AIConsent.isGranted(UserDefaults(suiteName: name)!) },
            apiKeyProvider: { "test-key" }
        )
    }

    private func send(_ client: ClaudeAPIClient) async throws -> ClaudeAPIClient.Response {
        try await client.complete(model: .haiku45, systemPrompt: "system",
                                  userPrompt: "Sleep last night: 7.2h. Resting HR: 52 bpm.",
                                  maxTokens: 16, allowFallback: false, budget: nil)
    }

    private func assertBlocked(_ client: ClaudeAPIClient, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await send(client)
            XCTFail("A request without consent must not succeed", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? ClaudeAPIError, .consentRequired, file: file, line: line)
        }
    }

    // MARK: - Gate

    func test_withoutConsent_noRequestLeaves() async {
        XCTAssertFalse(AIConsent.isGranted(defaults), "Consent starts off")
        await assertBlocked(client())
        XCTAssertTrue(ConsentStubURLProtocol.requests.isEmpty, "Nothing reached the network")
    }

    func test_afterConsent_theRequestGoesToAnthropic() async throws {
        AIConsent.grant(defaults)
        let response = try await send(client())
        XCTAssertEqual(response.text, "ok")
        XCTAssertEqual(ConsentStubURLProtocol.requests.count, 1)
        let request = try XCTUnwrap(ConsentStubURLProtocol.requests.first)
        XCTAssertEqual(request.url?.host, "api.anthropic.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "test-key")
    }

    func test_withdrawingConsent_blocksTheNextRequest() async throws {
        let client = client()
        AIConsent.grant(defaults)
        _ = try await send(client)
        XCTAssertEqual(ConsentStubURLProtocol.requests.count, 1)

        AIConsent.withdraw(defaults)
        XCTAssertFalse(AIConsent.isGranted(defaults))
        XCTAssertNil(AIConsent.grantedAt(defaults))
        await assertBlocked(client)
        XCTAssertEqual(ConsentStubURLProtocol.requests.count, 1, "No second request after withdrawal")
    }

    func test_consentIsCheckedBeforeTheKey() async {
        // Without consent the key is never read, so a missing key cannot
        // trigger a request either.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConsentStubURLProtocol.self]
        let client = ClaudeAPIClient(session: URLSession(configuration: configuration),
                                     consentGranted: { false },
                                     apiKeyProvider: { throw ClaudeAPIError.missingAPIKey })
        await assertBlocked(client)
        XCTAssertTrue(ConsentStubURLProtocol.requests.isEmpty)
    }

    // MARK: - Store

    func test_grantRecordsTheVersionAndDate() {
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        AIConsent.grant(defaults, now: when)
        XCTAssertTrue(AIConsent.isGranted(defaults))
        XCTAssertEqual(defaults.integer(forKey: AIConsent.grantedVersionKey), AIConsent.currentVersion)
        XCTAssertEqual(AIConsent.grantedAt(defaults), when)
    }

    func test_consentToAnOlderDisclosure_asksAgain() {
        defaults.set(AIConsent.currentVersion - 1, forKey: AIConsent.grantedVersionKey)
        XCTAssertFalse(AIConsent.isGranted(defaults))
    }

    func test_consentRequired_isNeitherRetriedNorFallenBack() {
        XCTAssertFalse(ClaudeAPIClient.isRetryable(error: .consentRequired))
        XCTAssertFalse(ClaudeAPIClient.shouldFallback(error: .consentRequired))
    }

    @MainActor
    func test_appReset_clearsConsent() {
        AIConsent.grant(defaults)
        DataResetService.clearSettings(in: defaults)
        XCTAssertFalse(AIConsent.isGranted(defaults), "A reset asks again before the next AI request")
    }
}
