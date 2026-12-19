import XCTest
import SwiftData
@testable import PersonalOptimization

/// Pure helpers behind Today's cards: which schedule blocks keep a clock
/// time, and how a weekly program's JSON reads as day rows.
@MainActor
final class TodayCardLogicTests: XCTestCase {
    private var container: ModelContainer!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
    }

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    // MARK: - NextBlockCard

    func test_timedBlocks_leavesOutTrainingBlocks() {
        let study = ScheduleBlock(dayOfWeek: 1, startTime: "08:00", endTime: "09:00", activity: "Study", type: .study)
        let lift = ScheduleBlock(dayOfWeek: 1, startTime: "10:00", endTime: "11:00", activity: "Lift", type: .training, module: "lift_a")
        let family = ScheduleBlock(dayOfWeek: 1, startTime: "17:00", endTime: "18:00", activity: "Pickup", type: .family)

        let timed = NextBlockCard.timedBlocks([study, lift, family])

        XCTAssertEqual(timed.map(\.activity), ["Study", "Pickup"])
        XCTAssertFalse(timed.contains { $0.type == .training })
    }

    // MARK: - WeeklyProgramDayRow

    func test_rows_readDaysInWeekOrder() {
        let json = """
        {"wed": {"workoutType": "swim", "rationale": "Easy laps."},
         "Mon": {"workoutType": "lift_a", "rationale": "Strength base.", "template": {"x": 1}},
         "sun": {"workoutType": "rest"}}
        """
        let rows = WeeklyProgramDayRow.rows(fromProgramJSON: json)

        XCTAssertEqual(rows.map(\.day), ["Monday", "Wednesday", "Sunday"])
        XCTAssertEqual(rows.map(\.workout), ["Strength", "Swim", "Rest"])
        XCTAssertEqual(rows.first?.rationale, "Strength base.")
        XCTAssertEqual(rows.last?.rationale, "")
    }

    func test_rows_unknownWorkoutTypeIsReadable() {
        let rows = WeeklyProgramDayRow.rows(fromProgramJSON: #"{"tue": {"workoutType": "mobility_flow"}}"#)
        XCTAssertEqual(rows.first?.workout, "Mobility Flow")
    }

    func test_rows_emptyForUnreadableJSON() {
        XCTAssertTrue(WeeklyProgramDayRow.rows(fromProgramJSON: "{}").isEmpty)
        XCTAssertTrue(WeeklyProgramDayRow.rows(fromProgramJSON: "not json").isEmpty)
        XCTAssertTrue(WeeklyProgramDayRow.rows(fromProgramJSON: #"{"mon": "lift"}"#).isEmpty)
    }
}
