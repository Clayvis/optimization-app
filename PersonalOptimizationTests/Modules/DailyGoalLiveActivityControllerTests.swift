import XCTest
import ActivityKit
@testable import PersonalOptimization

@MainActor
final class DailyGoalLiveActivityControllerTests: XCTestCase {

    private func jstCal() -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        return c
    }

    func test_refresh_startsWhenStartIfNeededTrue() async {
        var startCalls = 0
        var capturedState: DailyGoalActivityAttributes.State?
        let controller = DailyGoalLiveActivityController(
            start: { _, state, _ in startCalls += 1; capturedState = state; return "id-1" },
            update: { _, _, _ in },
            end: { _ in },
            endAll: { },
            existing: { [] }
        )
        await controller.refreshInstance(completedDomains: 2, totalDomains: 4, streak: 5, startIfNeeded: true)
        XCTAssertEqual(startCalls, 1)
        XCTAssertEqual(capturedState?.completedDomains, 2)
        XCTAssertEqual(capturedState?.totalDomains, 4)
        XCTAssertEqual(capturedState?.streak, 5)
        XCTAssertTrue(controller.isRunning)
    }

    func test_refresh_doesNotStartWhenStartIfNeededFalse() async {
        var startCalls = 0
        let controller = DailyGoalLiveActivityController(
            start: { _, _, _ in startCalls += 1; return "x" },
            update: { _, _, _ in },
            end: { _ in },
            endAll: { },
            existing: { [] }
        )
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 0, startIfNeeded: false)
        XCTAssertEqual(startCalls, 0)
        XCTAssertFalse(controller.isRunning)
    }

    func test_refresh_updatesExistingActivity() async {
        var startCalls = 0
        var updateCalls = 0
        var registry: [(id: String, dayStart: Date)] = []
        let controller = DailyGoalLiveActivityController(
            start: { attrs, _, _ in startCalls += 1; registry = [("id-1", attrs.dayStart)]; return "id-1" },
            update: { _, _, _ in updateCalls += 1 },
            end: { _ in },
            endAll: { },
            existing: { registry }
        )
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 0, startIfNeeded: true)
        await controller.refreshInstance(completedDomains: 2, totalDomains: 4, streak: 0, startIfNeeded: true)
        XCTAssertEqual(startCalls, 1)
        XCTAssertEqual(updateCalls, 1)
    }

    func test_refresh_noopWhenNothingScheduled() async {
        var startCalls = 0
        let controller = DailyGoalLiveActivityController(
            start: { _, _, _ in startCalls += 1; return "x" },
            update: { _, _, _ in },
            end: { _ in },
            endAll: { },
            existing: { [] }
        )
        await controller.refreshInstance(completedDomains: 0, totalDomains: 0, streak: 0, startIfNeeded: true)
        XCTAssertEqual(startCalls, 0)
    }

    func test_newDay_endsPriorAndRestarts() async {
        var startCalls = 0
        var endAllCalls = 0
        let controller = DailyGoalLiveActivityController(
            start: { _, _, _ in startCalls += 1; return "id-\(startCalls)" },
            update: { _, _, _ in },
            end: { _ in },
            endAll: { endAllCalls += 1 },
            existing: { [] }
        )
        let cal = jstCal()
        let day1 = cal.date(from: DateComponents(year: 2026, month: 5, day: 6, hour: 10))!
        let day2 = cal.date(from: DateComponents(year: 2026, month: 5, day: 7, hour: 10))!
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 1, startIfNeeded: true, asOf: day1, calendar: cal)
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 2, startIfNeeded: true, asOf: day2, calendar: cal)
        XCTAssertEqual(startCalls, 2, "A new day starts a fresh activity.")
        XCTAssertEqual(endAllCalls, 1, "The prior day's activity is ended first.")
    }

    func test_endAll_clearsRunningState() async {
        let controller = DailyGoalLiveActivityController(
            start: { _, _, _ in "id" },
            update: { _, _, _ in },
            end: { _ in },
            endAll: { },
            existing: { [] }
        )
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 0, startIfNeeded: true)
        XCTAssertTrue(controller.isRunning)
        await controller.endAllInstance()
        XCTAssertFalse(controller.isRunning)
    }

    // MARK: - Registry reconciliation (post-restart safety)

    func test_reconcile_adoptsExistingTodayActivity_insteadOfStartingDuplicate() async {
        var startCalls = 0
        let cal = jstCal()
        let today = cal.date(from: DateComponents(year: 2026, month: 5, day: 6, hour: 10))!
        let day = cal.startOfDay(for: today)
        // Fresh controller (no in-memory handle) but iOS still has today's activity.
        let controller = DailyGoalLiveActivityController(
            start: { _, _, _ in startCalls += 1; return "new" },
            update: { _, _, _ in },
            end: { _ in },
            endAll: { },
            existing: { [(id: "existing-today", dayStart: day)] }
        )
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 1, startIfNeeded: true, asOf: today, calendar: cal)
        XCTAssertEqual(startCalls, 0, "Adopts the existing activity rather than starting a duplicate.")
        XCTAssertTrue(controller.isRunning)
    }

    func test_reconcile_endsPriorDayStray_onPassivePath() async {
        var ended: [String] = []
        let cal = jstCal()
        let today = cal.date(from: DateComponents(year: 2026, month: 5, day: 7, hour: 10))!
        let yesterday = cal.startOfDay(for: cal.date(byAdding: .day, value: -1, to: today)!)
        let controller = DailyGoalLiveActivityController(
            start: { _, _, _ in "new" },
            update: { _, _, _ in },
            end: { id in ended.append(id) },
            endAll: { },
            existing: { [(id: "stray-yesterday", dayStart: yesterday)] }
        )
        // Passive app-open (startIfNeeded false) must still clean up the stray.
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 1, startIfNeeded: false, asOf: today, calendar: cal)
        XCTAssertEqual(ended, ["stray-yesterday"])
        XCTAssertFalse(controller.isRunning)
    }

    func test_update_threadsStaleDate() async {
        var capturedStale: Date?
        var registry: [(id: String, dayStart: Date)] = []
        let controller = DailyGoalLiveActivityController(
            start: { attrs, _, _ in registry = [("id", attrs.dayStart)]; return "id" },
            update: { _, _, stale in capturedStale = stale },
            end: { _ in },
            endAll: { },
            existing: { registry }
        )
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 0, startIfNeeded: true)
        await controller.refreshInstance(completedDomains: 2, totalDomains: 4, streak: 0, startIfNeeded: true)
        XCTAssertNotNil(capturedStale, "Updates preserve the freshness deadline.")
    }

    func test_expiredActivityIsNotUpdatedAndRestartsOnlyInForeground() async {
        var starts = 0
        var updates = 0
        let controller = DailyGoalLiveActivityController(
            start: { _, _, _ in starts += 1; return "id-\(starts)" },
            update: { _, _, _ in updates += 1 }, end: { _ in }, endAll: {}, existing: { [] })
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 0, startIfNeeded: true)
        // The OS registry is now empty, simulating dismissal or expiration.
        await controller.refreshInstance(completedDomains: 2, totalDomains: 4, streak: 0, startIfNeeded: false)
        XCTAssertFalse(controller.isRunning)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(updates, 0)
        await controller.refreshInstance(completedDomains: 2, totalDomains: 4, streak: 0, startIfNeeded: true)
        XCTAssertTrue(controller.isRunning)
        XCTAssertEqual(starts, 2)
    }

    func test_state_progressAndComplete() {
        let partial = DailyGoalActivityAttributes.State(completedDomains: 1, totalDomains: 4, streak: 0)
        XCTAssertEqual(partial.progress, 0.25, accuracy: 0.0001)
        XCTAssertFalse(partial.isComplete)
        let done = DailyGoalActivityAttributes.State(completedDomains: 4, totalDomains: 4, streak: 9)
        XCTAssertTrue(done.isComplete)
    }
    func test_overlappingRefreshesStartOnlyOneActivity() async {
        var starts = 0
        var updates = 0
        var registry: [(id: String, dayStart: Date)] = []
        let controller = DailyGoalLiveActivityController(
            start: { attrs, _, _ in
                // Suspend like a real ActivityKit round trip. Without the serial
                // queue a second refresh would also see "no activity" and start one.
                await Task.yield()
                starts += 1
                registry = [("id-\(starts)", attrs.dayStart)]
                return "id-\(starts)"
            },
            update: { _, _, _ in updates += 1 }, end: { _ in }, endAll: {}, existing: { registry })
        await withTaskGroup(of: Void.self) { group in
            for done in 1...3 {
                group.addTask {
                    await controller.refreshInstance(completedDomains: done, totalDomains: 4, streak: 0, startIfNeeded: true)
                }
            }
        }
        XCTAssertEqual(starts, 1, "Launch, foreground and log refreshes arriving together start one activity.")
        XCTAssertEqual(updates, 2)
    }

    func test_freshnessDeadlineIsEarliestOfHourTransitionAndMidnight() {
        let cal = jstCal()
        let at = cal.date(from: DateComponents(year: 2026, month: 9, day: 26, hour: 15, minute: 40))!
        let transition = cal.date(from: DateComponents(year: 2026, month: 9, day: 26, hour: 16))!
        let hourLater = cal.date(from: DateComponents(year: 2026, month: 9, day: 26, hour: 16, minute: 40))!
        XCTAssertEqual(DailyGoalLiveActivityController.freshnessDeadline(asOf: at, freshUntil: transition, calendar: cal), transition)
        XCTAssertEqual(DailyGoalLiveActivityController.freshnessDeadline(asOf: at, freshUntil: nil, calendar: cal), hourLater)
        XCTAssertEqual(DailyGoalLiveActivityController.freshnessDeadline(asOf: at, freshUntil: at.addingTimeInterval(-60), calendar: cal),
                       hourLater, "A transition already past never makes content stale on arrival.")
        let late = cal.date(from: DateComponents(year: 2026, month: 9, day: 26, hour: 23, minute: 30))!
        XCTAssertEqual(DailyGoalLiveActivityController.freshnessDeadline(asOf: late, freshUntil: nil, calendar: cal),
                       cal.date(from: DateComponents(year: 2026, month: 9, day: 27))!)
    }

    func test_endedAndDismissedActivitiesReleaseTodaysSlot() {
        XCTAssertTrue(DailyGoalLiveActivityController.holdsSlot(.active))
        XCTAssertTrue(DailyGoalLiveActivityController.holdsSlot(.stale))
        XCTAssertFalse(DailyGoalLiveActivityController.holdsSlot(.ended))
        XCTAssertFalse(DailyGoalLiveActivityController.holdsSlot(.dismissed))
    }

    func test_scheduleTransitionShortensTheStaleDate() async {
        let cal = jstCal()
        let at = cal.date(from: DateComponents(year: 2026, month: 9, day: 26, hour: 15, minute: 40))!
        let transition = cal.date(from: DateComponents(year: 2026, month: 9, day: 26, hour: 16))!
        var stale: Date?
        let controller = DailyGoalLiveActivityController(
            start: { _, _, deadline in stale = deadline; return "status" },
            update: { _, _, _ in }, end: { _ in }, endAll: {}, existing: { [] })
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 0, startIfNeeded: true,
                                         statusMessage: "Next: Guitar at 16:00", freshUntil: transition,
                                         asOf: at, calendar: cal)
        XCTAssertEqual(stale, transition)
    }

    func test_liveStatusCarriesMessageAndFreshnessDeadline() async throws {
        let now = Date()
        var state: DailyGoalActivityAttributes.State?
        var stale: Date?
        let controller = DailyGoalLiveActivityController(
            start: { _, value, deadline in state = value; stale = deadline; return "status" },
            update: { _, _, _ in }, end: { _ in }, endAll: {}, existing: { [] })
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 2,
                                         startIfNeeded: true, statusMessage: "Japanese 10/30 min",
                                         asOf: now, calendar: jstCal())
        XCTAssertEqual(state?.statusMessage, "Japanese 10/30 min")
        XCTAssertEqual(state?.updatedAt, now)
        XCTAssertLessThanOrEqual(try XCTUnwrap(stale).timeIntervalSince(now), 3600)
    }

    func test_liveStatusCarriesWhatIsLeftAndTheNextBlock() async {
        let now = Date()
        let start = now.addingTimeInterval(600)
        var state: DailyGoalActivityAttributes.State?
        let controller = DailyGoalLiveActivityController(
            start: { _, value, _ in state = value; return "status" },
            update: { _, _, _ in }, end: { _ in }, endAll: {}, existing: { [] })
        await controller.refreshInstance(completedDomains: 3, totalDomains: 4, streak: 5, startIfNeeded: true,
                                         openTracks: ["Train"], focusTitle: "My Workout",
                                         focusStart: start, focusEnd: start.addingTimeInterval(3600),
                                         asOf: now, calendar: jstCal())
        XCTAssertEqual(state?.openTracks, ["Train"])
        XCTAssertEqual(state?.focusTitle, "My Workout")
        XCTAssertEqual(state?.focusStart, start)
    }

    func test_islandNudgeSaysWhatIsLeft() {
        typealias State = DailyGoalActivityAttributes.State
        XCTAssertEqual(State(completedDomains: 0, totalDomains: 4, streak: 0).nudge,
                       "Close one track to get rolling")
        XCTAssertEqual(State(completedDomains: 2, totalDomains: 4, streak: 0).nudge, "2 down, 2 to go")
        XCTAssertEqual(State(completedDomains: 1, totalDomains: 4, streak: 6).nudge,
                       "3 to go to keep your 6-day streak")
        XCTAssertEqual(State(completedDomains: 3, totalDomains: 4, streak: 6, openTracks: ["Water"]).nudge,
                       "Just Water left to keep your 6-day streak")
        XCTAssertEqual(State(completedDomains: 3, totalDomains: 4, streak: 0, openTracks: ["Train"]).nudge,
                       "Just Train left to close the day")
        XCTAssertEqual(State(completedDomains: 4, totalDomains: 4, streak: 7).nudge, "All closed. 7-day streak")
        XCTAssertEqual(State(completedDomains: 4, totalDomains: 4, streak: 0).nudge, "All closed today. Nice work")
    }

    func test_islandCompactLabelNamesTheLastTrack() {
        typealias State = DailyGoalActivityAttributes.State
        XCTAssertEqual(State(completedDomains: 0, totalDomains: 4, streak: 0).compactLabel, "4 left")
        XCTAssertEqual(State(completedDomains: 3, totalDomains: 4, streak: 0, openTracks: ["Water"]).compactLabel,
                       "Water")
        XCTAssertEqual(State(completedDomains: 4, totalDomains: 4, streak: 2).compactLabel, "Done")
    }

    func test_islandCountsDownOnlyToABlockThatIsOnOrWithinTheHour() {
        typealias State = DailyGoalActivityAttributes.State
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func state(startIn minutes: Double, length: Double = 60) -> State {
            let start = now.addingTimeInterval(minutes * 60)
            return State(completedDomains: 0, totalDomains: 4, streak: 0, focusTitle: "My Workout",
                         focusStart: start, focusEnd: start.addingTimeInterval(length * 60))
        }
        let soon = state(startIn: 13).countdown(asOf: now)
        XCTAssertEqual(soon?.target, now.addingTimeInterval(13 * 60))
        XCTAssertEqual(soon?.isNow, false)
        let underWay = state(startIn: -10).countdown(asOf: now)
        XCTAssertEqual(underWay?.target, now.addingTimeInterval(50 * 60))
        XCTAssertEqual(underWay?.isNow, true)
        XCTAssertNil(state(startIn: 90).countdown(asOf: now))
        // The Lock Screen has room for a longer countdown.
        XCTAssertEqual(state(startIn: 90).countdown(asOf: now, window: 12 * 3600)?.target,
                       now.addingTimeInterval(90 * 60))
        XCTAssertNil(State(completedDomains: 0, totalDomains: 4, streak: 0).countdown(asOf: now))
    }

    func test_lockScreenTimerNamesTheBlockItCounts() {
        typealias State = DailyGoalActivityAttributes.State
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let start = now.addingTimeInterval(-10 * 60)
        let underWay = State(completedDomains: 0, totalDomains: 4, streak: 0, focusTitle: "Deep work",
                             focusStart: start, focusEnd: start.addingTimeInterval(3600))
            .countdown(asOf: now, window: 12 * 3600)
        XCTAssertEqual(underWay.map { State.countdownLabel(title: $0.title, isNow: $0.isNow) }, "Deep work ends in")

        let later = State(completedDomains: 0, totalDomains: 4, streak: 0, focusTitle: "Lift",
                          focusStart: now.addingTimeInterval(80 * 60), focusEnd: now.addingTimeInterval(140 * 60))
            .countdown(asOf: now, window: 12 * 3600)
        XCTAssertEqual(later.map { State.countdownLabel(title: $0.title, isNow: $0.isNow) }, "Lift starts in")
        XCTAssertGreaterThan(later?.target ?? .distantPast, now,
                             "The timer's range starts at the same now the countdown was read with")
    }

    func test_stateFromAnOlderBuildStillDecodes() throws {
        let old = #"{"completedDomains":1,"totalDomains":4,"streak":2}"#
        let state = try JSONDecoder().decode(DailyGoalActivityAttributes.State.self, from: Data(old.utf8))
        XCTAssertNil(state.openTracks)
        XCTAssertNil(state.spriteFile, "A status from before the One Piece skin reached the Lock Screen has no frame")
        XCTAssertEqual(state.compactLabel, "3 left")
    }

    /// The One Piece skin's frame name travels in the content state, so a
    /// change of pose is a change of content and the Lock Screen redraws.
    func test_spriteFileRoundTripsAndChangesTheState() throws {
        typealias State = DailyGoalActivityAttributes.State
        let plain = State(completedDomains: 1, totalDomains: 4, streak: 2)
        let skinned = State(completedDomains: 1, totalDomains: 4, streak: 2, spriteFile: "captain_idle.png")
        let decoded = try JSONDecoder().decode(State.self, from: JSONEncoder().encode(skinned))
        XCTAssertEqual(decoded.spriteFile, "captain_idle.png")
        XCTAssertEqual(decoded, skinned)
        XCTAssertNotEqual(decoded, plain)
    }

    func test_refreshPassesTheSpriteFileToTheActivity() async {
        var started: [DailyGoalActivityAttributes.State] = []
        let controller = DailyGoalLiveActivityController(
            start: { _, state, _ in started.append(state); return "id-1" },
            update: { _, _, _ in },
            end: { _ in },
            endAll: { },
            existing: { [] }
        )
        await controller.refreshInstance(completedDomains: 1, totalDomains: 4, streak: 0, startIfNeeded: true,
                                         spriteFile: "captain_idle.png")
        XCTAssertEqual(started.first?.spriteFile, "captain_idle.png")
    }
}
