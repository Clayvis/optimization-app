import XCTest
@testable import PersonalOptimization

/// The in-app privacy policy (Settings > About) and the links it depends on.
final class PrivacyPolicyTests: XCTestCase {

    func test_policyIsBundledWithTheApp() throws {
        let text = try XCTUnwrap(PrivacyPolicyView.bundledText(), "docs/PRIVACY_POLICY.md must ship in the app bundle")
        XCTAssertTrue(text.contains("Anthropic"))
        XCTAssertTrue(text.contains("Open Food Facts"))
        XCTAssertTrue(text.contains("Apple Health"))
    }

    func test_parse_readsTitleHeadingsBulletsAndParagraphs() {
        let blocks = PrivacyPolicyView.parse("""
        # Policy

        First line
        continues here.

        ## Apple Health

        - Reads sleep.
        - Writes water.
        """)
        XCTAssertEqual(blocks, [
            .title("Policy"),
            .paragraph("First line continues here."),
            .heading("Apple Health"),
            .bullet("Reads sleep."),
            .bullet("Writes water.")
        ])
    }

    func test_parse_emptyTextHasNoBlocks() {
        XCTAssertTrue(PrivacyPolicyView.parse("").isEmpty)
    }

    func test_policyURL_acceptsOnlyAbsoluteHTTPS() {
        XCTAssertNil(AppLinks.url(from: ""))
        XCTAssertNil(AppLinks.url(from: "   "))
        XCTAssertNil(AppLinks.url(from: "http://example.com/privacy"))
        XCTAssertNil(AppLinks.url(from: "example.com/privacy"))
        XCTAssertEqual(AppLinks.url(from: " https://example.com/privacy ")?.absoluteString, "https://example.com/privacy")
    }

    func test_supportEmailIsSet() {
        XCTAssertTrue(AppLinks.supportEmail.contains("@"))
    }
}
