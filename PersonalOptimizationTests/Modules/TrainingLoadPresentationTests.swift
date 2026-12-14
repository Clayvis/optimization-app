import XCTest
@testable import PersonalOptimization

/// TrainingLoadPresentation: the plain-words load line, session effort and
/// heart-rate text, zone bar math, weekly trend buckets, matching a session to
/// its record, and the strength-without-sets check. Pure, fixed calendar.
final class TrainingLoadPresentationTests: XCTestCase {

    private let locale = Locale(identifier: "en_US")

    /// Tokyo, weeks starting Monday, so the week math is the same on any machine.
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .gmt
        cal.firstWeekday = 2
        return cal
    }

    private func date(_ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour)) ?? .distantPast
    }

    /// Monday 2026-12-14, noon.
    private var now: Date { date(12, 14, hour: 12) }

    private func summary(ratio: Double?, flags: Set<TrainingLoad.Flag>,
                         acute: Double = 1240, sessions28: Int = 10) -> TrainingLoad.Summary {
        let day = calendar.startOfDay(for: now)
        return TrainingLoad.Summary(day: day, windowEnd: day, todayLoad: 0, yesterdayLoad: 0,
                                    acuteLoad: acute, chronicWeeklyLoad: 800, ratio: ratio,
                                    averageTrainingDayLoad: nil, sessionsLast7Days: 3,
                                    sessionsLast28Days: sessions28, flags: flags)
    }

    // MARK: - Week line

    func test_weekLine_putsTheRatioFlagInPlainWords() {
        XCTAssertEqual(TrainingLoadPresentation.weekLine(summary(ratio: 1.6, flags: [.spike]), locale: locale),
                       "Load 1,240 in the last 7 days, higher than usual")
        XCTAssertEqual(TrainingLoadPresentation.weekLine(summary(ratio: 0.5, flags: [.detraining]), locale: locale),
                       "Load 1,240 in the last 7 days, lower than usual")
        XCTAssertEqual(TrainingLoadPresentation.weekLine(summary(ratio: 1.1, flags: []), locale: locale),
                       "Load 1,240 in the last 7 days, about usual")
    }

    /// Train's line counts today's workout, but its comparison comes from the
    /// window Today's recovery verdict uses, so the two screens agree.
    func test_weekLine_comparesWithTheReadinessWindow() {
        let total = summary(ratio: 1.06, flags: [], acute: 1300)
        let readiness = summary(ratio: 1.69, flags: [.spike], acute: 1200)
        XCTAssertEqual(TrainingLoadPresentation.weekLine(total, readiness: readiness, locale: locale),
                       "Load 1,300 in the last 7 days, higher than usual")
        XCTAssertEqual(TrainingLoadPresentation.weekLine(total, readiness: summary(ratio: nil, flags: []), locale: locale),
                       "Load 1,300 in the last 7 days", "No comparison while the verdict has no ratio")
        XCTAssertEqual(TrainingLoadPresentation.weekLine(total, locale: locale),
                       "Load 1,300 in the last 7 days, about usual")
    }

    func test_weekLine_withoutRatioOrHistory() {
        XCTAssertEqual(TrainingLoadPresentation.weekLine(summary(ratio: nil, flags: [], acute: 300), locale: locale),
                       "Load 300 in the last 7 days", "No comparison until there is enough history")
        XCTAssertNil(TrainingLoadPresentation.weekLine(summary(ratio: nil, flags: [], acute: 0, sessions28: 0),
                                                       locale: locale), "No records hides the line")
    }

    func test_weekLine_fromTheEngine() {
        let sessions = (1...4).map { offset in
            TrainingLoad.SessionLoad(start: calendar.date(byAdding: .day, value: -offset * 6, to: now) ?? now, load: 300)
        }
        let engine = TrainingLoad.summary(sessions: sessions, asOf: now, calendar: calendar)
        XCTAssertEqual(TrainingLoadPresentation.weekLine(engine, locale: locale), "Load 300 in the last 7 days, about usual")
    }

    func test_wholeNumber_roundsAndGroups() {
        XCTAssertEqual(TrainingLoadPresentation.wholeNumber(1239.6, locale: locale), "1,240")
        XCTAssertEqual(TrainingLoadPresentation.wholeNumber(.nan, locale: locale), "0")
    }

    // MARK: - Session rows

    func test_effortText_namesTheSource() {
        XCTAssertEqual(TrainingLoadPresentation.effortText(effort: 7, basis: .userEffort), "Effort 7 of 10")
        XCTAssertEqual(TrainingLoadPresentation.effortText(effort: 6.6, basis: .appleEffort),
                       "Effort 7 of 10 (Apple estimate)")
        XCTAssertEqual(TrainingLoadPresentation.effortText(effort: 5.4, basis: .heartRate),
                       "Effort 5 of 10 (from heart rate)")
        XCTAssertEqual(TrainingLoadPresentation.effortText(effort: 6, basis: .activityDefault), "Effort not rated",
                       "A typical-for-the-activity guess is not shown as a rating")
        XCTAssertEqual(TrainingLoadPresentation.effortText(effort: nil, basis: .userEffort), "Effort not rated")
    }

    func test_heartRateText() {
        XCTAssertEqual(TrainingLoadPresentation.heartRateText(average: 141.6, max: 171.2), "Avg 142, max 171 bpm")
        XCTAssertEqual(TrainingLoadPresentation.heartRateText(average: 140, max: nil), "Avg 140 bpm")
        XCTAssertEqual(TrainingLoadPresentation.heartRateText(average: nil, max: 180), "Max 180 bpm")
        XCTAssertNil(TrainingLoadPresentation.heartRateText(average: nil, max: nil))
        XCTAssertNil(TrainingLoadPresentation.heartRateText(average: 400, max: .nan), "Implausible readings are hidden")
    }

    func test_sessionEffortLine() {
        XCTAssertEqual(TrainingLoadPresentation.sessionEffortLine(effort: 7, basis: .userEffort, averageHR: 142, maxHR: 171),
                       "Effort 7 of 10 · Avg 142, max 171 bpm")
        XCTAssertEqual(TrainingLoadPresentation.sessionEffortLine(effort: 6, basis: .activityDefault,
                                                                  averageHR: nil, maxHR: nil),
                       "Effort not rated")
    }

    // MARK: - Zones

    func test_zoneFractions() {
        XCTAssertEqual(TrainingLoadPresentation.zoneFractions([0, 600, 1200, 1200, 0]), [0, 0.2, 0.4, 0.4, 0])
        XCTAssertEqual(TrainingLoadPresentation.zoneFractions([]), [0, 0, 0, 0, 0])
        XCTAssertEqual(TrainingLoadPresentation.zoneFractions([-5, .nan, 60]), [0, 0, 1, 0, 0])
        XCTAssertEqual(TrainingLoadPresentation.zoneFractions([1, 1, 1, 1, 1, 100]).count, 5)
        XCTAssertTrue(TrainingLoadPresentation.hasZoneTime([0, 30]))
        XCTAssertFalse(TrainingLoadPresentation.hasZoneTime([0, 29]))
    }

    func test_zoneMinutes_forBasketballSessions() {
        XCTAssertEqual(TrainingLoadPresentation.zoneMinutes([20, 90, 600, 0, 29]), ["zone2": 2, "zone3": 10])
        XCTAssertEqual(TrainingLoadPresentation.zoneMinutes([30]), ["zone1": 1])
        XCTAssertEqual(TrainingLoadPresentation.zoneMinutes([]), [:])
    }

    // MARK: - Weekly trend

    func test_weeklyWindow_coversEightCalendarWeeks() {
        let window = TrainingLoadPresentation.weeklyWindow(weeks: 8, asOf: now, calendar: calendar)
        XCTAssertEqual(window.start, date(10, 26))
        XCTAssertEqual(window.end, date(12, 21))
    }

    func test_weeklyLoads_bucketsByWeekOldestFirst() {
        let daily: [Date: Double] = [date(12, 14): 100, date(12, 13): 200, date(12, 8): 50,
                                     date(10, 26): 10, date(10, 25): 999, date(12, 1): .nan]
        let weeks = TrainingLoadPresentation.weeklyLoads(daily: daily, weeks: 8, asOf: now, calendar: calendar)
        XCTAssertEqual(weeks.count, 8)
        XCTAssertEqual(weeks.first, TrainingLoadPresentation.WeekLoad(weekStart: date(10, 26), load: 10),
                       "The day before the window is left out")
        XCTAssertEqual(weeks[6].load, 250, "Last week: Monday and Sunday")
        XCTAssertEqual(weeks[5].load, 0, "Not-a-number load is ignored")
        XCTAssertEqual(weeks.last, TrainingLoadPresentation.WeekLoad(weekStart: date(12, 14), load: 100))
        XCTAssertEqual(TrainingLoadPresentation.weeklyLoads(daily: [:], weeks: 0, asOf: now, calendar: calendar).count, 1)
    }

    // MARK: - Matching

    func test_matchRecord_prefersSessionReferenceThenNearestStart() {
        let keys = [
            TrainingLoadPresentation.RecordKey(activity: .swim, start: now.addingTimeInterval(60), sessionRef: nil),
            TrainingLoadPresentation.RecordKey(activity: .lift, start: now.addingTimeInterval(100), sessionRef: "A"),
            TrainingLoadPresentation.RecordKey(activity: .swim, start: now.addingTimeInterval(-30), sessionRef: "B"),
            TrainingLoadPresentation.RecordKey(activity: .lift, start: now.addingTimeInterval(5000), sessionRef: "C")
        ]
        XCTAssertEqual(TrainingLoadPresentation.matchRecord(sessionRef: "C", activity: .lift, start: now, in: keys), 3)
        XCTAssertEqual(TrainingLoadPresentation.matchRecord(sessionRef: nil, activity: .swim, start: now, in: keys), 2)
        XCTAssertEqual(TrainingLoadPresentation.matchRecord(sessionRef: "Z", activity: .lift, start: now, in: keys), 1)
        XCTAssertNil(TrainingLoadPresentation.matchRecord(sessionRef: nil, activity: .basketball, start: now, in: keys))
        XCTAssertNil(TrainingLoadPresentation.matchRecord(sessionRef: nil, activity: .lift,
                                                          start: now.addingTimeInterval(-200), in: keys),
                     "More than 2 minutes apart is another workout")
    }

    /// A custom session merges with the same workout imported from Health as
    /// cardio or other, and the Health copy wins when it carries the user's
    /// rating. The custom session's row still finds that record.
    func test_matchRecord_customSessionFindsTheHealthRecordItMergedInto() {
        let cardio = [TrainingLoadPresentation.RecordKey(activity: .cardio, start: now.addingTimeInterval(20), sessionRef: "X")]
        XCTAssertEqual(TrainingLoadPresentation.matchRecord(sessionRef: nil, activity: .custom, start: now, in: cardio), 0)
        let other = [TrainingLoadPresentation.RecordKey(activity: .other, start: now.addingTimeInterval(-90), sessionRef: nil)]
        XCTAssertEqual(TrainingLoadPresentation.matchRecord(sessionRef: nil, activity: .custom, start: now, in: other), 0)
        XCTAssertNil(TrainingLoadPresentation.matchRecord(sessionRef: nil, activity: .lift, start: now, in: cardio),
                     "Only a custom session matches across kinds")
        XCTAssertNil(TrainingLoadPresentation.matchRecord(sessionRef: nil, activity: .custom,
                                                          start: now.addingTimeInterval(-200), in: cardio))

        let both = [
            TrainingLoadPresentation.RecordKey(activity: .cardio, start: now, sessionRef: nil),
            TrainingLoadPresentation.RecordKey(activity: .custom, start: now.addingTimeInterval(60), sessionRef: nil)
        ]
        XCTAssertEqual(TrainingLoadPresentation.matchRecord(sessionRef: nil, activity: .custom, start: now, in: both), 1,
                       "The session's own kind comes first")
    }

    /// The Train card's path end to end: the phone's custom record (no
    /// rating) and the Health cardio record (the user's rating 7) collapse
    /// to the Health record, and the custom row matches it.
    func test_matchRecord_customRowAfterTheHealthCopyWinsTheDedupe() {
        let phone = TrainingLoad.DedupeCandidate(key: 0, activity: .custom, start: now, hkWorkoutUUID: nil,
                                                 origin: .phone, hasUserEffort: false, hasHeartRate: true,
                                                 createdAt: now.addingTimeInterval(1800), tieBreaker: "a")
        let health = TrainingLoad.DedupeCandidate(key: 1, activity: .cardio, start: now.addingTimeInterval(30),
                                                  hkWorkoutUUID: "HK-1", origin: .healthImport, hasUserEffort: true,
                                                  hasHeartRate: true, createdAt: now.addingTimeInterval(2400),
                                                  tieBreaker: "b")
        let groups = TrainingLoad.duplicateGroups([phone, health])
        XCTAssertEqual(groups, [TrainingLoad.DuplicateGroup(winner: 1, losers: [0])])
        let kept = [TrainingLoadPresentation.RecordKey(activity: health.activity, start: health.start, sessionRef: "custom-1")]
        XCTAssertEqual(TrainingLoadPresentation.matchRecord(sessionRef: nil, activity: .custom, start: now, in: kept), 0)
    }

    // MARK: - Strength workouts without sets

    func test_unloggedStrength_countsWatchAndImportedWorkoutsWithoutSets() {
        let recordStart = calendar.date(byAdding: .day, value: -2, to: now) ?? now
        let oldStart = calendar.date(byAdding: .day, value: -20, to: now) ?? now
        let records = [
            TrainingLoadPresentation.StrengthRecord(start: recordStart, end: recordStart.addingTimeInterval(3600),
                                                    origin: .watch, sessionRef: "W1"),
            TrainingLoadPresentation.StrengthRecord(start: recordStart.addingTimeInterval(86_400),
                                                    end: recordStart.addingTimeInterval(90_000),
                                                    origin: .healthImport, sessionRef: nil),
            TrainingLoadPresentation.StrengthRecord(start: recordStart, end: recordStart.addingTimeInterval(3600),
                                                    origin: .phone, sessionRef: "P1"),
            TrainingLoadPresentation.StrengthRecord(start: oldStart, end: oldStart.addingTimeInterval(600),
                                                    origin: .watch, sessionRef: nil)
        ]
        func count(_ lifts: [TrainingLoadPresentation.LoggedLift]) -> Int {
            TrainingLoadPresentation.unloggedStrengthCount(records: records, lifts: lifts, asOf: now, calendar: calendar)
        }
        XCTAssertEqual(count([]), 2, "Phone records and records older than 14 days are not counted")
        XCTAssertEqual(count([.init(sessionRef: "W1", date: date(1, 1), setCount: 3)]), 1, "Same session")
        XCTAssertEqual(count([.init(sessionRef: nil, date: recordStart.addingTimeInterval(86_400 - 1500), setCount: 2)]), 1,
                       "Sets logged within 30 minutes of the window")
        XCTAssertEqual(count([.init(sessionRef: "W1", date: recordStart, setCount: 0)]), 2, "A lift without sets")
        XCTAssertEqual(count([.init(sessionRef: nil, date: recordStart.addingTimeInterval(3600 + 1801), setCount: 2)]), 2)
    }

    func test_unloggedStrengthLine() {
        XCTAssertNil(TrainingLoadPresentation.unloggedStrengthLine(count: 0))
        XCTAssertEqual(TrainingLoadPresentation.unloggedStrengthLine(count: 1),
                       "Strength workout recorded on your watch. Log sets to track growth.")
        XCTAssertEqual(TrainingLoadPresentation.unloggedStrengthLine(count: 3),
                       "3 strength workouts recorded on your watch. Log sets to track growth.")
    }
}
