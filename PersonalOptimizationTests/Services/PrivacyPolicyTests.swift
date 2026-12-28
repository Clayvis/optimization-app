import XCTest
@testable import PersonalOptimization

/// The in-app privacy policy (Settings > Data and about > About) and the links it depends on.
final class PrivacyPolicyTests: XCTestCase {

    func test_policyIsBundledWithTheApp() throws {
        let text = try XCTUnwrap(PrivacyPolicyView.bundledText(), "docs/PRIVACY_POLICY.md must ship in the app bundle")
        XCTAssertTrue(text.contains("Anthropic"))
        XCTAssertTrue(text.contains("Open Food Facts"))
        XCTAssertTrue(text.contains("Apple Health"))
    }

    /// The policy describes local-only storage (no iCloud copy since the
    /// switch to the direct iPhone and Watch sync) and how to delete the copy
    /// earlier versions left in iCloud.
    func test_policySaysDataStaysOnTheDevices() throws {
        let text = try XCTUnwrap(PrivacyPolicyView.bundledText())
        XCTAssertTrue(text.contains("stored only on your iPhone and Apple Watch"))
        XCTAssertTrue(text.contains("does not store your data on a server or in iCloud"))
        XCTAssertTrue(text.contains("## Earlier versions and iCloud"))
        XCTAssertFalse(text.contains("stay in sync"), "The policy must not say iCloud keeps the devices in sync")
    }

    func test_policyExplainsTrainingPartnerConsentAndRetention() throws {
        let text = try XCTUnwrap(PrivacyPolicyView.bundledText())
        XCTAssertTrue(text.contains("## Training partners (optional)"))
        XCTAssertTrue(text.contains("only after you confirm"))
        XCTAssertTrue(text.contains("Both people keep a local copy"))
        XCTAssertTrue(text.contains("pause, change permissions, or disconnect"))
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
