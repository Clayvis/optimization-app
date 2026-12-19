import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class ScheduleTemplateChooserTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
    }

    override func tearDown() async throws {
        context = nil
        container = nil
        try await super.tearDown()
    }

    func test_apply_blank_wipesNonCustomBlocks() throws {
        let seeded = ScheduleBlock(dayOfWeek: 1, startTime: "09:00", endTime: "10:00", activity: "Stand-up", type: .other)
        let custom = ScheduleBlock(dayOfWeek: 1, startTime: "10:00", endTime: "11:00", activity: "Coffee", type: .other)
        custom.isCustom = true
        context.insert(seeded)
        context.insert(custom)
        try context.save()

        try ScheduleTemplateApplier.apply(.blank, modelContext: context)

        let remaining = try context.fetch(FetchDescriptor<ScheduleBlock>())
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.activity, "Coffee")
        XCTAssertTrue(remaining.first?.isCustom ?? false)
    }

    func test_apply_balanced_reseeds_and_preserves_custom() throws {
        let custom = ScheduleBlock(dayOfWeek: 1, startTime: "21:00", endTime: "22:00", activity: "Dad time", type: .other)
        custom.isCustom = true
        context.insert(custom)
        try context.save()

        try ScheduleTemplateApplier.apply(.balanced,
                                          modelContext: context,
                                          bundle: ScheduleSeedTests.resourceBundle())

        let remaining = try context.fetch(FetchDescriptor<ScheduleBlock>())
        // The custom row survives; seeded rows are added in addition.
        XCTAssertTrue(remaining.contains { $0.activity == "Dad time" && $0.isCustom })
        XCTAssertGreaterThan(remaining.count, 1)
    }

    // MARK: - The template the schedule was built from

    func test_apply_recordsTheTemplate_andClearingForgetsIt() throws {
        let profile = UserProfile(name: "New")
        context.insert(profile)
        try context.save()
        XCTAssertNil(ScheduleTemplateApplier.lastApplied(profile: profile))

        try ScheduleTemplateApplier.apply(.gymFocused,
                                          modelContext: context,
                                          bundle: ScheduleSeedTests.resourceBundle())
        XCTAssertEqual(ScheduleTemplateApplier.lastApplied(profile: profile), .gymFocused)

        ScheduleTemplateApplier.record(nil, modelContext: context)
        XCTAssertNil(ScheduleTemplateApplier.lastApplied(profile: profile))
    }

    func test_anchorReapplyOffer_usesTheRecordedTemplate_neverGuessesBalanced() {
        XCTAssertEqual(ScheduleTemplateApplier.anchorReapplyOffer(recorded: .languageFocused, hasSeededBlocks: true),
                       .reapply(.languageFocused))
        XCTAssertEqual(ScheduleTemplateApplier.anchorReapplyOffer(recorded: nil, hasSeededBlocks: true),
                       .keepCurrent, "Nothing recorded: keep the blocks instead of applying Balanced")
        XCTAssertEqual(ScheduleTemplateApplier.anchorReapplyOffer(recorded: .blank, hasSeededBlocks: true), .nothing)
        XCTAssertEqual(ScheduleTemplateApplier.anchorReapplyOffer(recorded: .balanced, hasSeededBlocks: false), .nothing)
    }

    func test_blockEditor_minuteChoicesKeepTheBlocksOwnMinute() {
        XCTAssertEqual(ScheduleBlockEditSheet.minuteChoices(including: 20), [0, 15, 20, 30, 45])
        XCTAssertEqual(ScheduleBlockEditSheet.minuteChoices(including: 30), [0, 15, 30, 45])
    }

    func test_scheduleBuilder_readsTheHourOfAnAnchor() {
        XCTAssertEqual(ScheduleGenerationView.hour(ofHHMM: "22:30"), 22)
        XCTAssertEqual(ScheduleGenerationView.hour(ofHHMM: "06:00"), 6)
        XCTAssertNil(ScheduleGenerationView.hour(ofHHMM: ""))
        XCTAssertNil(ScheduleGenerationView.hour(ofHHMM: "25:00"))
    }

    func test_template_displayName_humanReadable() {
        XCTAssertEqual(ScheduleTemplate.balanced.displayName, "Balanced")
        XCTAssertEqual(ScheduleTemplate.gymFocused.displayName, "Gym focused")
        XCTAssertEqual(ScheduleTemplate.blank.displayName, "Blank slate")
    }

    // MARK: - Any-user setup

    func test_resetToBundledWeek_onlyForOwnerInstalls() {
        XCTAssertTrue(ScheduleSeedGate.resetsToBundledWeek(onboardingCompleted: true, quickProfileCompleted: false),
                      "Profiles from before quick setup keep their bundled week")
        XCTAssertFalse(ScheduleSeedGate.resetsToBundledWeek(onboardingCompleted: true, quickProfileCompleted: true),
                       "Quick-setup installs reset to a generic template")
        XCTAssertFalse(ScheduleSeedGate.resetsToBundledWeek(onboardingCompleted: false, quickProfileCompleted: false))
    }

    func test_apply_balanced_withNewProfileAnchors_noSchoolRun() throws {
        let profile = UserProfile(name: "New")
        XCTAssertFalse(profile.hasSchoolRun)
        try ScheduleTemplateApplier.apply(.balanced,
                                          modelContext: context,
                                          anchors: SchedulePlanner.AnchorSet.from(profile: profile),
                                          bundle: ScheduleSeedTests.resourceBundle())
        XCTAssertFalse(try context.fetch(FetchDescriptor<ScheduleBlock>()).isEmpty)
    }

    func test_anchorDraft_withoutSchoolRunSavesEmptyAnchors() {
        let profile = UserProfile(name: "New")
        profile.kidDropoffHHMM = "08:30"
        profile.kidPickupHHMM = "15:00"
        var draft = ScheduleAnchorDraft.from(profile: profile)
        XCTAssertTrue(draft.hasSchoolRun)
        draft.hasSchoolRun = false
        draft.kidPickupDate = draft.kidDropDate
        XCTAssertTrue(draft.isValid, "School-run times are ignored when there is no school run")
        draft.writeTo(profile: profile)
        XCTAssertEqual(profile.kidDropoffHHMM, "")
        XCTAssertEqual(profile.kidPickupHHMM, "")
        XCTAssertFalse(ScheduleAnchorDraft.from(profile: profile).hasSchoolRun)
    }

    func test_anchorDraft_defaultsToNoSchoolRun() {
        XCTAssertFalse(ScheduleAnchorDraft().hasSchoolRun)
        XCTAssertFalse(ScheduleAnchorDraft.from(profile: UserProfile(name: "New")).hasSchoolRun)
    }
}
