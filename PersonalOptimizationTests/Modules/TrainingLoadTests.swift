import XCTest
@testable import PersonalOptimization

/// Pure effort and training-load rules (TrainingLoad). Deterministic: fixed
/// dates on an explicit calendar, no SwiftData, no HealthKit.
final class TrainingLoadTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .gmt
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    private func daysBefore(_ count: Int, _ reference: Date) -> Date {
        calendar.date(byAdding: .day, value: -count, to: reference) ?? reference
    }

    private let profile = TrainingLoad.HeartRateProfile(maxHR: 190, restingHR: 60,
                                                        maxSource: .observed, restingSource: .dailyLogs)

    // MARK: - Heart-rate profile

    func test_ageAndTanakaMaxHR() {
        let asOf = date(2026, 12, 14)
        XCTAssertEqual(TrainingLoad.ageYears(dateOfBirth: date(1995, 3, 1), asOf: asOf, calendar: calendar), 31)
        XCTAssertEqual(TrainingLoad.ageYears(dateOfBirth: date(1995, 12, 20), asOf: asOf, calendar: calendar), 30)
        XCTAssertNil(TrainingLoad.ageYears(dateOfBirth: nil, asOf: asOf, calendar: calendar))
        XCTAssertNil(TrainingLoad.ageYears(dateOfBirth: .distantPast, asOf: asOf, calendar: calendar))
        XCTAssertNil(TrainingLoad.ageYears(dateOfBirth: date(2030, 1, 1), asOf: asOf, calendar: calendar))
        XCTAssertEqual(TrainingLoad.agePredictedMaxHR(ageYears: 31), 186.3, accuracy: 1e-9)
    }

    func test_maxHR_observedWinsOnlyAbovePrediction() {
        var resolved = TrainingLoad.resolveMaxHR(observedMax: nil, ageYears: nil)
        XCTAssertEqual(resolved.value, 185)
        XCTAssertEqual(resolved.source, .defaultValue)

        resolved = TrainingLoad.resolveMaxHR(observedMax: 180, ageYears: 31)
        XCTAssertEqual(resolved.value, 186.3, accuracy: 1e-9)
        XCTAssertEqual(resolved.source, .agePredicted)

        resolved = TrainingLoad.resolveMaxHR(observedMax: 192, ageYears: 31)
        XCTAssertEqual(resolved.value, 192)
        XCTAssertEqual(resolved.source, .observed)

        resolved = TrainingLoad.resolveMaxHR(observedMax: 250, ageYears: 31)
        XCTAssertEqual(resolved.source, .agePredicted, "A sensor spike above 230 is ignored")

        resolved = TrainingLoad.resolveMaxHR(observedMax: 190, ageYears: nil)
        XCTAssertEqual(resolved.value, 190, "Observed beats the 185 default")
    }

    func test_restingHR_isMedianOfSevenMostRecent() {
        var resolved = TrainingLoad.resolveRestingHR(recentValues: [])
        XCTAssertEqual(resolved.value, 60)
        XCTAssertEqual(resolved.source, .defaultValue)

        resolved = TrainingLoad.resolveRestingHR(recentValues: [50, 52, 54, 70, 51, 53, 55, 40])
        XCTAssertEqual(resolved.value, 53, "Eighth value is outside the 7-value window")
        XCTAssertEqual(resolved.source, .dailyLogs)

        XCTAssertEqual(TrainingLoad.resolveRestingHR(recentValues: [50, 54]).value, 52)
        XCTAssertEqual(TrainingLoad.resolveRestingHR(recentValues: [0, 200, 55]).value, 55)
    }

    // MARK: - Zones

    func test_zoneBoundariesByHeartRateReserve() {
        // Reserve 130: Z2 from 138, Z3 from 151, Z4 from 164, Z5 from 177.
        XCTAssertEqual(TrainingLoad.zone(forBPM: 137.9, profile: profile), 1)
        XCTAssertEqual(TrainingLoad.zone(forBPM: 138, profile: profile), 2)
        XCTAssertEqual(TrainingLoad.zone(forBPM: 151, profile: profile), 3)
        XCTAssertEqual(TrainingLoad.zone(forBPM: 164, profile: profile), 4)
        XCTAssertEqual(TrainingLoad.zone(forBPM: 177, profile: profile), 5)
        XCTAssertEqual(TrainingLoad.zone(forBPM: 220, profile: profile), 5)

        let flat = TrainingLoad.HeartRateProfile(maxHR: 65, restingHR: 60,
                                                 maxSource: .defaultValue, restingSource: .defaultValue)
        XCTAssertNil(TrainingLoad.heartRateReserveFraction(bpm: 150, profile: flat))
        XCTAssertEqual(TrainingLoad.zone(forBPM: 150, profile: flat), 1)
    }

    func test_zoneSeconds_sortsCapsGapsAndDropsNoise() {
        let start = date(2026, 12, 14, 9)
        let samples: [TrainingLoad.HeartRateSample] = [
            .init(date: start.addingTimeInterval(60), bpm: 140),
            .init(date: start, bpm: 120),
            .init(date: start.addingTimeInterval(120), bpm: 170),
            .init(date: start.addingTimeInterval(720), bpm: 180),
            .init(date: start.addingTimeInterval(720), bpm: 999),
            .init(date: start.addingTimeInterval(-30), bpm: 150),
            .init(date: start.addingTimeInterval(900), bpm: 150)
        ]
        let zones = TrainingLoad.zoneSeconds(samples: samples, start: start,
                                             end: start.addingTimeInterval(780), profile: profile)
        // Z1 60 s, Z2 60 s, Z4 capped at 120 s of a 600 s gap, Z5 60 s to the end.
        XCTAssertEqual(zones, [60, 60, 0, 120, 60])
        XCTAssertEqual(TrainingLoad.zoneSeconds(samples: samples, start: start, end: start, profile: profile),
                       [0, 0, 0, 0, 0])
        XCTAssertEqual(TrainingLoad.zoneSeconds(samples: [], start: start, end: start.addingTimeInterval(60),
                                                profile: profile), [0, 0, 0, 0, 0])
    }

    func test_averageAndMaxFromSamples() {
        let start = date(2026, 12, 14, 9)
        let samples: [TrainingLoad.HeartRateSample] = [
            .init(date: start, bpm: 120), .init(date: start.addingTimeInterval(10), bpm: 160),
            .init(date: start.addingTimeInterval(20), bpm: 10)
        ]
        let result = TrainingLoad.averageAndMax(samples: samples, start: start, end: start.addingTimeInterval(60))
        XCTAssertEqual(result.average, 140)
        XCTAssertEqual(result.max, 160)
        let none = TrainingLoad.averageAndMax(samples: [], start: start, end: start.addingTimeInterval(60))
        XCTAssertNil(none.average)
        XCTAssertNil(none.max)
    }

    // MARK: - Effort and load

    func test_effortResolutionOrder() {
        XCTAssertEqual(TrainingLoad.resolveEffort(userEffort: 8, estimatedEffort: 5, averageHR: 150,
                                                  activity: .lift, profile: profile),
                       .init(effort: 8, basis: .userEffort))
        XCTAssertEqual(TrainingLoad.resolveEffort(userEffort: nil, estimatedEffort: 5, averageHR: 150,
                                                  activity: .lift, profile: profile),
                       .init(effort: 5, basis: .appleEffort))
        let fromHR = TrainingLoad.resolveEffort(userEffort: 0, estimatedEffort: 11, averageHR: 144.5,
                                                activity: .lift, profile: profile)
        XCTAssertEqual(fromHR.basis, .heartRate, "Out-of-range ratings are ignored")
        XCTAssertEqual(fromHR.effort, 5.5, accuracy: 1e-9)
        XCTAssertEqual(TrainingLoad.resolveEffort(userEffort: nil, estimatedEffort: nil, averageHR: nil,
                                                  activity: .basketball, profile: profile),
                       .init(effort: 7, basis: .activityDefault))
    }

    func test_heartRateEffortScale() throws {
        XCTAssertEqual(try XCTUnwrap(TrainingLoad.effortFromHeartRate(averageHR: 112, profile: profile)), 1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(TrainingLoad.effortFromHeartRate(averageHR: 90, profile: profile)), 1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(TrainingLoad.effortFromHeartRate(averageHR: 177, profile: profile)), 10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(TrainingLoad.effortFromHeartRate(averageHR: 200, profile: profile)), 10, accuracy: 1e-9)
        XCTAssertNil(TrainingLoad.effortFromHeartRate(averageHR: 10, profile: profile))
    }

    func test_activityDefaultsAndLoad() {
        XCTAssertEqual(TrainingLoad.defaultEffort(for: .lift), 6)
        XCTAssertEqual(TrainingLoad.defaultEffort(for: .basketball), 7)
        XCTAssertEqual(TrainingLoad.defaultEffort(for: .swim), 6)
        XCTAssertEqual(TrainingLoad.defaultEffort(for: .custom), 5)
        XCTAssertEqual(TrainingLoad.defaultEffort(for: .cardio), 5)
        XCTAssertEqual(TrainingLoad.load(effort: 6, durationSeconds: 3600), 360)
        XCTAssertEqual(TrainingLoad.load(effort: 6, durationSeconds: -10), 0)
        XCTAssertEqual(TrainingLoad.load(effort: .nan, durationSeconds: 60), 0)
    }

    // MARK: - Summary

    private func everyOtherDay(before today: Date, load: Double = 300) -> [TrainingLoad.SessionLoad] {
        stride(from: 2, through: 26, by: 2).map { .init(start: daysBefore($0, today), load: load) }
    }

    func test_summary_acuteChronicAndRatio() throws {
        let today = date(2026, 12, 14, 8)
        let summary = TrainingLoad.summary(sessions: everyOtherDay(before: today), asOf: today, calendar: calendar)
        XCTAssertEqual(summary.acuteLoad, 900)
        XCTAssertEqual(summary.chronicWeeklyLoad, 13 * 300 / 4)
        XCTAssertEqual(try XCTUnwrap(summary.ratio), 900 / (13 * 300 / 4), accuracy: 1e-9)
        XCTAssertEqual(summary.sessionsLast7Days, 3)
        XCTAssertEqual(summary.sessionsLast28Days, 13)
        XCTAssertEqual(summary.averageTrainingDayLoad, 300)
        XCTAssertTrue(summary.flags.isEmpty)
    }

    func test_summary_heavyYesterdayNeedsMoreThanOneAndAHalfTimesAverage() {
        let today = date(2026, 12, 14, 8)
        let heavy = everyOtherDay(before: today) + [.init(start: daysBefore(1, today), load: 500)]
        XCTAssertTrue(TrainingLoad.summary(sessions: heavy, asOf: today, calendar: calendar).heavyYesterday)
        let even = everyOtherDay(before: today) + [.init(start: daysBefore(1, today), load: 450)]
        XCTAssertFalse(TrainingLoad.summary(sessions: even, asOf: today, calendar: calendar).heavyYesterday)
    }

    func test_summary_spikeAndDetraining() {
        let today = date(2026, 12, 14, 8)
        let spike = everyOtherDay(before: today) + (0...3).map { .init(start: daysBefore($0, today), load: 600) }
        XCTAssertTrue(TrainingLoad.summary(sessions: spike, asOf: today, calendar: calendar).isSpike)

        let old = (15...27).map { TrainingLoad.SessionLoad(start: daysBefore($0, today), load: 300) }
        let detraining = TrainingLoad.summary(sessions: old, asOf: today, calendar: calendar)
        XCTAssertEqual(detraining.ratio, 0)
        XCTAssertTrue(detraining.isDetraining)
    }

    func test_summary_ratioNeedsOneSessionPerWeek() {
        let today = date(2026, 12, 14, 8)
        let three = [3, 10, 20].map { TrainingLoad.SessionLoad(start: daysBefore($0, today), load: 300) }
        let sparse = TrainingLoad.summary(sessions: three, asOf: today, calendar: calendar)
        XCTAssertNil(sparse.ratio)
        XCTAssertTrue(sparse.flags.isEmpty)
        let four = [3, 10, 20, 25].map { TrainingLoad.SessionLoad(start: daysBefore($0, today), load: 300) }
        XCTAssertNotNil(TrainingLoad.summary(sessions: four, asOf: today, calendar: calendar).ratio)
        let empty = TrainingLoad.summary(sessions: [], asOf: today, calendar: calendar)
        XCTAssertNil(empty.ratio)
        XCTAssertFalse(empty.hasHistory)
    }

    /// Cold start: effort records begin at install (or the upgrade) and Health
    /// imports reach back one week, so the 4-week window starts mostly empty.
    /// A steady 4 sessions a week must never read as a spike while history
    /// grows; the ratio appears once tracking covers the whole window.
    func test_summary_coldStartWaitsForTrackedHistoryAcrossTheChronicWindow() throws {
        let first = date(2026, 11, 2, 8)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: first) ?? first }
        let sessions = (0..<70).filter { [0, 2, 4, 5].contains($0 % 7) }
            .map { TrainingLoad.SessionLoad(start: day($0), load: 300) }
        for offset in 0..<60 {
            let asOf = day(offset).addingTimeInterval(3_600)
            let known = sessions.filter { $0.start < asOf }
            let summary = TrainingLoad.summary(sessions: known, asOf: asOf, calendar: calendar,
                                               includeToday: false, historyStart: first)
            XCTAssertFalse(summary.isSpike, "day \(offset)")
            XCTAssertFalse(summary.isDetraining, "day \(offset)")
            if offset < TrainingLoad.chronicDays {
                XCTAssertNil(summary.ratio, "day \(offset): history does not cover the 4-week window")
            } else {
                XCTAssertEqual(try XCTUnwrap(summary.ratio, "day \(offset)"), 1, accuracy: 1e-9)
            }
        }
        // The same week judged without the coverage check is the false 4x spike.
        let asOf = day(7).addingTimeInterval(3_600)
        let unchecked = TrainingLoad.summary(sessions: sessions.filter { $0.start < asOf }, asOf: asOf,
                                             calendar: calendar, includeToday: false)
        XCTAssertEqual(try XCTUnwrap(unchecked.ratio), 4, accuracy: 1e-9)
        XCTAssertTrue(unchecked.isSpike)
    }

    func test_summary_historyStartBeforeTheWindowKeepsTheRatio() {
        let today = date(2026, 12, 14, 8)
        let sessions = everyOtherDay(before: today)
        let covered = TrainingLoad.summary(sessions: sessions, asOf: today, calendar: calendar,
                                           historyStart: daysBefore(27, today))
        XCTAssertNotNil(covered.ratio, "Tracking began on the window's first day")
        let short = TrainingLoad.summary(sessions: sessions, asOf: today, calendar: calendar,
                                         historyStart: daysBefore(26, today))
        XCTAssertNil(short.ratio)
        XCTAssertEqual(short.acuteLoad, covered.acuteLoad, "Only the comparison waits; the load still counts")
        XCTAssertEqual(short.heavyYesterday, covered.heavyYesterday)
    }

    /// Tracking begins when records began to be written. A Health import
    /// counts from when it was written, a session logged in the app or on the
    /// watch from its start; a missing creation time falls back to the
    /// oldest workout.
    func test_trackingStart_countsHealthImportsFromWhenTheyWereWritten() {
        let upgrade = date(2026, 11, 10, 10)
        let walk = TrainingLoad.TrackedWorkout(start: daysBefore(7, upgrade), createdAt: upgrade, imported: true)
        let lift = TrainingLoad.TrackedWorkout(start: date(2026, 11, 11, 18), createdAt: date(2026, 11, 11, 19),
                                               imported: false)
        XCTAssertNil(TrainingLoad.trackingStart([]))
        XCTAssertEqual(TrainingLoad.trackingStart([walk]), upgrade)
        XCTAssertEqual(TrainingLoad.trackingStart([walk, lift]), upgrade)
        XCTAssertEqual(TrainingLoad.trackingStart([lift]), lift.start)
        let earlier = TrainingLoad.TrackedWorkout(start: date(2026, 11, 9, 18), createdAt: date(2026, 11, 9, 19),
                                                  imported: false)
        XCTAssertEqual(TrainingLoad.trackingStart([walk, earlier, lift]), earlier.start)
        let unknown = TrainingLoad.TrackedWorkout(start: daysBefore(7, upgrade), createdAt: .distantPast, imported: true)
        XCTAssertEqual(TrainingLoad.trackingStart([unknown, lift]), unknown.start)
    }

    /// A steady phone lifter (4 x 300 a week from the upgrade) whose first
    /// launch imported one Health walk from a week before. Dated from the
    /// walk, the ratio came back on day 21 against a window missing that
    /// week's lifts (1.30 for steady training, a spike after one extra
    /// session). Dated from the upgrade, it waits for 4 tracked weeks.
    func test_summary_healthBackfillDoesNotStartTrackingEarly() throws {
        let upgrade = date(2026, 11, 2, 10)
        func day(_ offset: Int, hour: Int) -> Date {
            let shifted = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: upgrade)) ?? upgrade
            return shifted.addingTimeInterval(TimeInterval(hour) * 3_600)
        }
        let walk = TrainingLoad.SessionLoad(start: day(-7, hour: 8), load: 90)
        let lifts = (0..<42).filter { [0, 2, 4, 5].contains($0 % 7) }
            .map { TrainingLoad.SessionLoad(start: day($0, hour: 18), load: 300) }
        let tracked = [TrainingLoad.TrackedWorkout(start: walk.start, createdAt: upgrade, imported: true)]
            + lifts.map { TrainingLoad.TrackedWorkout(start: $0.start, createdAt: $0.start.addingTimeInterval(3_600),
                                                      imported: false) }
        let historyStart = try XCTUnwrap(TrainingLoad.trackingStart(tracked))
        XCTAssertEqual(historyStart, upgrade)

        for offset in 1...41 {
            let asOf = day(offset, hour: 6)
            let summary = TrainingLoad.summary(sessions: ([walk] + lifts).filter { $0.start < asOf }, asOf: asOf,
                                               calendar: calendar, includeToday: false, historyStart: historyStart)
            XCTAssertFalse(summary.isSpike, "day \(offset)")
            if offset < TrainingLoad.chronicDays {
                XCTAssertNil(summary.ratio, "day \(offset): tracking does not cover the 4-week window")
            } else {
                XCTAssertEqual(try XCTUnwrap(summary.ratio, "day \(offset)"), 1, accuracy: 1e-9)
            }
        }
        let asOf = day(21, hour: 6)
        let fromTheWalk = TrainingLoad.summary(sessions: ([walk] + lifts).filter { $0.start < asOf }, asOf: asOf,
                                               calendar: calendar, includeToday: false, historyStart: walk.start)
        XCTAssertEqual(try XCTUnwrap(fromTheWalk.ratio), 1_200 / 922.5, accuracy: 1e-9)
    }

    func test_summary_excludingTodayEndsWindowsYesterday() {
        let today = date(2026, 12, 14, 8)
        let sessions = everyOtherDay(before: today) + [.init(start: today, load: 1000)]
        let included = TrainingLoad.summary(sessions: sessions, asOf: today, calendar: calendar, includeToday: true)
        let excluded = TrainingLoad.summary(sessions: sessions, asOf: today, calendar: calendar, includeToday: false)
        XCTAssertEqual(included.acuteLoad, 1900)
        XCTAssertEqual(excluded.acuteLoad, 900)
        XCTAssertEqual(excluded.todayLoad, 1000)
        XCTAssertEqual(excluded.windowEnd, calendar.startOfDay(for: daysBefore(1, today)))
    }

    func test_dailyLoads_useCalendarDayAndSkipEmptyLoads() {
        let late = date(2026, 12, 13, 23, 30)
        let daily = TrainingLoad.dailyLoads([.init(start: late, load: 100), .init(start: late, load: 0),
                                             .init(start: late, load: .nan)], calendar: calendar)
        XCTAssertEqual(daily, [calendar.startOfDay(for: late): 100])
    }

    // MARK: - Duplicates

    private func candidate(_ key: Int, _ activity: WorkoutEffortActivity = .lift, offset: TimeInterval = 0,
                           uuid: String? = nil, origin: WorkoutEffortOrigin = .healthImport,
                           user: Bool = false, heartRate: Bool = false,
                           created: TimeInterval = 0) -> TrainingLoad.DedupeCandidate {
        let base = date(2026, 12, 14, 7)
        return TrainingLoad.DedupeCandidate(key: key, activity: activity, start: base.addingTimeInterval(offset),
                                            hkWorkoutUUID: uuid, origin: origin, hasUserEffort: user,
                                            hasHeartRate: heartRate, createdAt: base.addingTimeInterval(created),
                                            tieBreaker: "id\(key)")
    }

    func test_duplicates_sameUUIDPrefersUserEffortThenWatch() {
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, uuid: "A", heartRate: true),
                                                     candidate(1, uuid: "a", origin: .watch)]),
                       [.init(winner: 1, losers: [0])])
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, uuid: "A", origin: .watch),
                                                     candidate(1, uuid: "A", user: true)]),
                       [.init(winner: 1, losers: [0])])
    }

    func test_duplicates_timeWindowAndActivity() {
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, uuid: "A", heartRate: true),
                                                     candidate(1, offset: 100, origin: .phone)]),
                       [.init(winner: 1, losers: [0])])
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, uuid: "A"),
                                                     candidate(1, offset: 121, origin: .phone)]).count, 2)
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, .lift, uuid: "A"),
                                                     candidate(1, .basketball, offset: 10, origin: .phone)]).count, 2)
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, uuid: "A"),
                                                     candidate(1, offset: 30, uuid: "B")]).count, 2,
                       "Two different Health workouts never merge")
    }

    /// A custom "Running" session logged on the phone and Apple's Outdoor
    /// Run (imported as cardio) started 20 s apart are one workout.
    func test_duplicates_customActivityMatchesAHealthCardioOrOtherWorkout() {
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, .cardio, uuid: "A", heartRate: true),
                                                     candidate(1, .custom, offset: 20, origin: .phone)]),
                       [.init(winner: 1, losers: [0])])
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, .other, uuid: "A"),
                                                     candidate(1, .custom, offset: 60, origin: .phone)]).count, 1)
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, .cardio, uuid: "A"),
                                                     candidate(1, .custom, offset: 20, uuid: "B", origin: .watch)]).count,
                       2, "Two Health workouts never merge")
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, .cardio, uuid: "A"),
                                                     candidate(1, .lift, offset: 20, origin: .phone)]).count, 2)
        XCTAssertTrue(TrainingLoad.activitiesMatch(.custom, .other))
        XCTAssertFalse(TrainingLoad.activitiesMatch(.cardio, .other), "Only a custom activity bridges kinds")
    }

    func test_duplicates_everyCandidateInExactlyOneGroup() {
        let groups = TrainingLoad.duplicateGroups([candidate(0, uuid: "A", origin: .watch),
                                                   candidate(1, offset: 30, uuid: "B", origin: .watch),
                                                   candidate(2, offset: 15, origin: .phone)])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.flatMap { [$0.winner] + $0.losers }.sorted(), [0, 1, 2])
        XCTAssertTrue(TrainingLoad.duplicateGroups([]).isEmpty)
    }

    func test_duplicates_tieBreakers() {
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, origin: .phone, created: 10),
                                                     candidate(1, offset: 5, origin: .phone, created: 0)]),
                       [.init(winner: 1, losers: [0])], "Oldest record wins a tie")
        XCTAssertEqual(TrainingLoad.duplicateGroups([candidate(0, origin: .phone),
                                                     candidate(1, offset: 5, origin: .phone, heartRate: true)]),
                       [.init(winner: 1, losers: [0])], "Heart-rate data wins among equals")
    }

    // MARK: - Text

    func test_textHelpers() {
        XCTAssertEqual(TrainingLoad.effortLabel(3), "Easy")
        XCTAssertEqual(TrainingLoad.effortLabel(5), "Moderate")
        XCTAssertEqual(TrainingLoad.effortLabel(8), "Hard")
        XCTAssertEqual(TrainingLoad.effortLabel(9.6), "All out")
        XCTAssertEqual(TrainingLoad.effortText(6), "6")
        XCTAssertEqual(TrainingLoad.effortText(5.55), "5.6")
        XCTAssertEqual(TrainingLoad.zoneSummary([600, 0, 1200, 20, 0]), "Z1 10 min, Z3 20 min")
        XCTAssertEqual(TrainingLoad.zoneSummary([0, 0, 0, 0, 0]), "No heart-rate zones")
        XCTAssertEqual(TrainingLoad.basisDescription(.appleEffort), "Apple estimate")

        let today = date(2026, 12, 14, 8)
        let empty = TrainingLoad.summary(sessions: [], asOf: today, calendar: calendar)
        XCTAssertEqual(TrainingLoad.ratioDescription(empty), "Not enough history yet")
        let heavy = TrainingLoad.summary(sessions: everyOtherDay(before: today) + [.init(start: daysBefore(1, today), load: 500)],
                                         asOf: today, calendar: calendar)
        let line = TrainingLoad.coachSummary(heavy)
        XCTAssertTrue(line.contains("last 7 days 1400 over 4 sessions"), line)
        XCTAssertTrue(line.contains("heavier than usual"), line)
        XCTAssertFalse(line.contains("\u{2014}"), "No em dashes in copy")
    }
}
