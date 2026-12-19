import XCTest
@testable import PersonalOptimization

/// Save gate for Settings > Time anchors. Times compare as minutes after
/// midnight; a bedtime after midnight stays refused (the schedule planner
/// puts the evening between wake and bedtime on one day) and says why.
final class ScheduleAnchorDraftTests: XCTestCase {

    func test_sameDayBedtimeIsValid() {
        let draft = ScheduleAnchorDraft(wakeHHMM: "06:00", bedtimeHHMM: "23:30")
        XCTAssertTrue(draft.isValid)
        XCTAssertNil(draft.validationMessage)
    }

    func test_bedtimeAfterMidnightIsRefusedWithAReason() {
        let draft = ScheduleAnchorDraft(wakeHHMM: "06:00", bedtimeHHMM: "00:30")
        XCTAssertFalse(draft.isValid)
        XCTAssertTrue(draft.validationMessage?.contains("after midnight") ?? false,
                      draft.validationMessage ?? "no message")
    }

    func test_equalWakeAndBedtimeIsRefused() {
        let draft = ScheduleAnchorDraft(wakeHHMM: "07:00", bedtimeHHMM: "07:00")
        XCTAssertFalse(draft.isValid)
        XCTAssertEqual(draft.validationMessage, "Wake time and bedtime can't be the same.")
    }

    func test_comparesClockTimesWhateverTheDate() {
        var draft = ScheduleAnchorDraft(wakeHHMM: "06:00", bedtimeHHMM: "22:00")
        // A picker can hand back the bedtime on an earlier day; the clock
        // time is what counts.
        draft.bedtimeDate = Calendar.current.date(byAdding: .day, value: -2, to: draft.bedtimeDate) ?? draft.bedtimeDate
        XCTAssertTrue(draft.isValid)
    }

    func test_schoolRunNeedsDropOffBeforePickup() {
        var draft = ScheduleAnchorDraft(wakeHHMM: "06:00", bedtimeHHMM: "22:00",
                                        kidDropHHMM: "15:00", kidPickupHHMM: "08:30")
        XCTAssertTrue(draft.hasSchoolRun)
        XCTAssertEqual(draft.validationMessage, "Drop-off has to be before pickup.")
        draft.hasSchoolRun = false
        XCTAssertTrue(draft.isValid, "School-run times are ignored without a school run")
    }
}
