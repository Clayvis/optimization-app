import XCTest
@testable import PersonalOptimization

/// The watch's Train page order, its set-entry rules, the workout start/end
/// payloads sent to the phone, and the schedule seed gate.
final class WatchTrainMenuTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    private func plan(_ id: String, day: Int, type: PrescribedWorkoutType, status: PrescribedWorkoutStatus,
                      generated: Int) -> WatchTrainMenu.Plan {
        WatchTrainMenu.Plan(id: id, forDate: calendar.startOfDay(for: date(day, 12)),
                            generatedAt: date(day, 0, generated), workoutTypeRaw: type.rawValue,
                            statusRaw: status.rawValue, title: id)
    }

    // MARK: - Train page

    func test_todaysPlan_isTheNewestOpenLiftForToday() {
        let plans = [plan("yesterday", day: 13, type: .liftA, status: .suggested, generated: 0),
                     plan("rest", day: 14, type: .rest, status: .suggested, generated: 5),
                     plan("skipped", day: 14, type: .liftB, status: .skipped, generated: 6),
                     plan("a", day: 14, type: .liftA, status: .suggested, generated: 1),
                     plan("b", day: 14, type: .liftB, status: .accepted, generated: 2),
                     plan("done", day: 14, type: .liftA, status: .completed, generated: 9)]
        XCTAssertEqual(WatchTrainMenu.todaysLiftPlan(plans, now: date(14, 9), calendar: calendar)?.id, "b")
        XCTAssertEqual(WatchTrainMenu.todaysLiftPlan(plans, now: date(14, 23, 59), calendar: calendar)?.id, "b")
        XCTAssertNil(WatchTrainMenu.todaysLiftPlan(Array(plans.prefix(2)), now: date(14, 9), calendar: calendar))
        XCTAssertEqual(WatchTrainMenu.todaysLiftPlan([plan("m", day: 14, type: .liftA, status: .modified, generated: 0)],
                                                     now: date(14, 9), calendar: calendar)?.id, "m")
    }

    func test_menuRawValues_matchThePersistedEnums() {
        XCTAssertEqual(WatchTrainMenu.liftTypeRawValues,
                       Set([PrescribedWorkoutType.liftA.rawValue, PrescribedWorkoutType.liftB.rawValue]))
        XCTAssertEqual(WatchTrainMenu.openStatusRawValues,
                       Set([PrescribedWorkoutStatus.suggested, .modified, .accepted].map(\.rawValue)))
    }

    func test_rows_planFirstThenNewThenThreeRepeatsThenSportsThenActivities() {
        let recent = (1...5).map { WatchTrainMenu.RecentLift(id: "r\($0)", title: "W\($0)", exerciseCount: $0 == 2 ? 0 : 3) }
        let activities = [WatchTrainMenu.Activity(id: "x", name: "Running", systemImageName: "figure.run", archived: false),
                          WatchTrainMenu.Activity(id: "y", name: "Old", systemImageName: "figure.walk", archived: true),
                          WatchTrainMenu.Activity(id: "z", name: "Yoga", systemImageName: "figure.yoga", archived: false)]
        let today = plan("b", day: 14, type: .liftB, status: .accepted, generated: 2)

        let rows = WatchTrainMenu.rows(todaysPlan: today, recent: recent, activities: activities)

        XCTAssertEqual(rows.map(\.id), ["plan-b", "new", "repeat-r1", "repeat-r3", "repeat-r4",
                                        "basketball", "swim", "activity-x", "activity-z"])
        XCTAssertEqual(WatchTrainMenu.rows(todaysPlan: nil, recent: [], activities: []).map(\.id),
                       ["new", "basketball", "swim"], "No fixed Lift A or My Workout rows")
    }

    // MARK: - Set entry

    func test_setEntry_clampsSuggestionsIntoTheEntryRanges() {
        let values = WatchSetEntry.initialValues(weightLbs: 136.2, reps: 0, repsInReserve: 7, restSeconds: nil)
        XCTAssertEqual(values, WatchSetEntry.Values(weightLbs: 135, reps: 1, repsInReserve: 5, restSeconds: 90))

        let extremes = WatchSetEntry.initialValues(weightLbs: -10, reps: 500, repsInReserve: -2, restSeconds: 4_000)
        XCTAssertEqual(extremes, WatchSetEntry.Values(weightLbs: 0, reps: 100, repsInReserve: 0, restSeconds: 600))

        XCTAssertEqual(WatchSetEntry.initialValues(weightLbs: .nan, reps: 5, repsInReserve: nil, restSeconds: 0).weightLbs, 0)
        XCTAssertEqual(WatchSetEntry.initialValues(weightLbs: 2_000, reps: 5, repsInReserve: nil, restSeconds: 120).weightLbs, 1_000)
        XCTAssertNil(WatchSetEntry.initialValues(weightLbs: 137.5, reps: 5, repsInReserve: nil, restSeconds: 120).repsInReserve,
                     "No reps in reserve is never turned into a number")
        XCTAssertEqual(WatchSetEntry.snapWeight(138.74), 137.5)
        XCTAssertEqual(WatchSetEntry.snapWeight(138.76), 140)
    }

    func test_setEntry_restCountdownAndSetLine() {
        let now = date(14, 9)
        XCTAssertEqual(WatchSetEntry.restRemaining(endsAt: now.addingTimeInterval(90), now: now.addingTimeInterval(0.5)), 90)
        XCTAssertEqual(WatchSetEntry.restRemaining(endsAt: now, now: now.addingTimeInterval(5)), 0)
        XCTAssertEqual(WatchSetEntry.setLine(weightLbs: 135, reps: 5, repsInReserve: 2), "135 lb × 5, 2 RIR")
        XCTAssertEqual(WatchSetEntry.setLine(weightLbs: 137.5, reps: 8, repsInReserve: nil), "137.5 lb × 8")
    }

    // MARK: - Sync payloads

    func test_syncPayload_startAndEndCarrySessionAndNumbers() {
        let session = UUID()
        let workout = UUID()
        XCTAssertEqual(WorkoutSyncPayload.started(type: "lift", template: "Push", sessionID: session),
                       ["type": "lift", "template": "Push", "sessionID": session.uuidString])
        XCTAssertNil(WorkoutSyncPayload.started(type: "swim", template: "", sessionID: session)["template"])

        let summary = LiveSessionSummary(start: date(14, 9), end: date(14, 10), activeSeconds: 2_700,
                                         averageHR: 142.6, maxHR: 171, activeKcal: 300.4, distanceMeters: 1_000.6,
                                         hkWorkoutUUID: workout)
        let ended = WorkoutSyncPayload.ended(type: "lift", template: "Push", sessionID: session, summary: summary)
        XCTAssertEqual(ended["minutes"], "45")
        XCTAssertEqual(ended["avgHR"], "143")
        XCTAssertEqual(ended["maxHR"], "171")
        XCTAssertEqual(ended["kcal"], "300")
        XCTAssertEqual(ended["meters"], "1001")
        XCTAssertEqual(ended["hkWorkoutUUID"], workout.uuidString)
        XCTAssertEqual(WorkoutSyncPayload.sessionID(in: ended), session.uuidString)

        let discarded = WorkoutSyncPayload.ended(type: "lift", template: nil, sessionID: session, summary: summary, discarded: true)
        XCTAssertEqual(discarded, ["type": "lift", "sessionID": session.uuidString, "discarded": "true"])
        XCTAssertNil(WorkoutSyncPayload.sessionID(in: ["sessionID": "  "]))
        XCTAssertNil(WorkoutSyncPayload.sessionID(in: [:]))
    }

    // MARK: - Schedule seed gate

    func test_seedGate_watchWaitsForOnboardingAndACloudImport() {
        func gate(durable: Bool = true, onboarded: Bool = true, quick: Bool = false,
                  requiresImport: Bool, imported: Bool) -> Bool {
            ScheduleSeedGate.shouldSeed(storeIsDurable: durable, onboardingCompleted: onboarded,
                                        quickProfileCompleted: quick, requiresCloudImport: requiresImport,
                                        cloudImportCompleted: imported)
        }
        XCTAssertTrue(gate(requiresImport: false, imported: false), "The phone seeds after onboarding")
        XCTAssertFalse(gate(onboarded: false, requiresImport: false, imported: true))
        XCTAssertFalse(gate(quick: true, requiresImport: false, imported: true))
        XCTAssertFalse(gate(requiresImport: true, imported: false), "A fresh watch waits for the phone's schedule")
        XCTAssertTrue(gate(requiresImport: true, imported: true))
        XCTAssertFalse(gate(durable: false, requiresImport: false, imported: true), "Never into a throwaway store")
    }
}
