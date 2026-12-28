import XCTest
import UIKit
@testable import PersonalOptimization

@MainActor
final class MascotVariantTests: XCTestCase {

    func testFoxHasDistinctArtworkForEveryLiveReaction() throws {
        XCTAssertNil(MascotVariantPreflight.missingAssets(for: .kohaku))
        let poses = try CharacterState.allCases.map { state in
            XCTAssertEqual(state.assetName(for: MascotVariant.kohaku.rawValue), KohakuPose.asset)
            return try XCTUnwrap(KohakuPose(rawValue: state.rawValue))
        }
        XCTAssertEqual(Set(poses).count, CharacterState.allCases.count)
        XCTAssertEqual(Set(KohakuPose.allCases).subtracting(poses), [.blink, .hello, .wave])
    }

    func testFramesStayWithinTheShippedSheetAndDoNotOverlap() throws {
        let sheet = try XCTUnwrap(UIImage(named: KohakuPose.asset)?.cgImage)
        let extent = CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height)
        for pose in KohakuPose.allCases {
            let frame = try XCTUnwrap(pose.frame)
            XCTAssertTrue(extent.contains(pose.bounds), pose.rawValue)
            XCTAssertEqual(frame.width, Int(pose.bounds.width))
            XCTAssertEqual(frame.height, Int(pose.bounds.height))
            for other in KohakuPose.allCases where other != pose {
                XCTAssertFalse(pose.bounds.intersects(other.bounds), "\(pose) overlaps \(other)")
            }
        }
        XCTAssertEqual(KohakuPose.blink.bounds.size, KohakuPose.neutral.bounds.size)
    }

    func testStandardArtIsBundledWithoutImportingASkin() throws {
        let scene = try XCTUnwrap(UIImage(named: "DojoLandscape")?.cgImage)
        XCTAssertEqual(scene.width, 1536)
        XCTAssertEqual(scene.height, 1024)
        XCTAssertEqual(DojoItem.allCases.count, 16)
        for item in DojoItem.allCases {
            XCTAssertGreaterThan(try XCTUnwrap(item.frame).width, 285)
        }
    }

    func testCompanionDefaultDoesNotRewriteLegacyDataAndPicksStick() throws {
        let container = try InMemoryContainer.make()
        let profile = ProfileService.currentOrCreate(modelContext: container.mainContext)
        let original = profile.metadataBlob
        XCTAssertEqual(profile.dojoCompanion, "kohaku")
        XCTAssertEqual(QuickProfileDraft().mascotVariant, "kohaku")
        XCTAssertEqual(profile.mascotVariant, "ninja_male")
        XCTAssertEqual(profile.metadataBlob, original)
        profile.mascotVariant = "ninja_female"
        XCTAssertEqual(profile.dojoCompanion, "ninja_female")
        for variant in MascotVariant.allCases {
            XCTAssertTrue(QuickProfileDraft.mascotOptions.contains(variant.rawValue))
            profile.dojoCompanion = variant.rawValue
            try container.mainContext.save()
            XCTAssertEqual(QuickProfileDraft(profile: profile).mascotVariant, variant.rawValue)
        }
    }

    func test_assetName_ninja_male_returns_NinjaMale_prefix() {
        XCTAssertEqual(CharacterState.neutral.assetName(for: "ninja_male"), "NinjaMale_Neutral")
        XCTAssertEqual(CharacterState.urgent.assetName(for: "ninja_male"), "NinjaMale_Urgent")
    }

    func test_assetName_ninja_female_returns_NinjaFemale_prefix() {
        XCTAssertEqual(CharacterState.neutral.assetName(for: "ninja_female"), "NinjaFemale_Neutral")
        XCTAssertEqual(CharacterState.achievement.assetName(for: "ninja_female"), "NinjaFemale_Achievement")
    }

    func test_assetName_unknown_variant_falls_back_to_male() {
        XCTAssertEqual(CharacterState.neutral.assetName(for: "alien"), "NinjaMale_Neutral")
    }

    func test_legacy_assetName_uses_male_default() {
        XCTAssertEqual(CharacterState.neutral.assetName, "NinjaMale_Neutral")
    }

    func test_requiredAssetNames_count_is_eight() {
        XCTAssertEqual(MascotVariant.ninjaMale.requiredAssetNames.count, 8)
        XCTAssertEqual(MascotVariant.ninjaFemale.requiredAssetNames.count, 8)
    }

    func test_newReactionsReuseInstalledArtForBothVariants() {
        for variant in MascotVariant.allCases {
            for state in [CharacterState.training, .recovering, .comeback, .celebrating] {
                XCTAssertTrue(MascotView.assetExists(named: state.assetName(for: variant.rawValue)))
                XCTAssertNotNil(state.reactionSymbol)
            }
        }
        XCTAssertEqual(CharacterState.recovering.artworkState, .fasting)
        XCTAssertEqual(CharacterState.celebrating.artworkState, .proud)
        XCTAssertEqual(CharacterState(rawValue: "disappointed"), .disappointed, "Retained history still decodes")
    }

    func test_preflight_male_assets_present_in_bundle() {
        // The shipped app catalog has all 8 NinjaMale_* imagesets. Preflight returns nil.
        let missing = MascotVariantPreflight.missingAssets(for: .ninjaMale)
        XCTAssertNil(missing, "All NinjaMale_* assets must be present after Block 3 rename")
    }

    func test_preflight_female_assets_present_in_bundle() {
        let missing = MascotVariantPreflight.missingAssets(for: .ninjaFemale)
        XCTAssertNil(missing, "All NinjaFemale_* assets must be present in the bundle")
    }
}
