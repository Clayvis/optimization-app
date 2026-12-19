import XCTest
import SwiftData
@testable import PersonalOptimization

/// Covers the direct iPhone <-> Watch sync core: wire format, matching,
/// applying Watch changes on the phone, and the Watch replica staying in step
/// with the phone without losing or double-counting what the Watch logged.
/// Two in-memory stores stand in for the two devices.
@MainActor
final class SyncCoreTests: XCTestCase {

    private var phoneContainer: ModelContainer!
    private var watchContainer: ModelContainer!
    private var phone: ModelContext!
    private var watch: ModelContext!
    private var stateDir: URL!

    override func setUp() async throws {
        try await super.setUp()
        phoneContainer = try InMemoryContainer.make()
        watchContainer = try InMemoryContainer.make()
        phone = phoneContainer.mainContext
        watch = watchContainer.mainContext
        stateDir = FileManager.default.temporaryDirectory.appendingPathComponent("SyncCoreTests-\(UUID().uuidString)")
        let profile = UserProfile(name: "Test")
        profile.timezone = "Asia/Tokyo"
        phone.insert(profile)
        try phone.save()
    }

    override func tearDown() async throws {
        if let stateDir { try? FileManager.default.removeItem(at: stateDir) } // Best-effort cleanup of a temp folder; a leftover is harmless.
        phoneContainer = nil
        watchContainer = nil
        phone = nil
        watch = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return c
    }

    /// Noon JST on a fixed day, so day windows are easy to reason about.
    private var now: Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12))!
    }

    private func hours(_ h: Double, from date: Date? = nil) -> Date {
        (date ?? now).addingTimeInterval(h * 3600)
    }

    private func drink(_ oz: Double, at date: Date, _ type: BeverageType = .water) -> HydrationEntryDTO {
        HydrationEntryDTO(date: date, amountOz: oz, beverageTypeRaw: type.rawValue, note: nil)
    }

    private func outbox() -> WatchOutbox {
        WatchOutbox(url: stateDir.appendingPathComponent("outbox.json"))
    }

    private func todayLog(_ context: ModelContext) -> DailyLog {
        DailyLogStore(modelContext: context, calendar: cal).upsert(for: now)
    }

    private func envelope(_ changes: [WatchChange], firstSeq: Int = 1, epoch: UUID?, install: String = "w1") -> WatchEnvelope {
        let ops = changes.enumerated().map { i, c in
            WatchOp(seq: firstSeq + i, opID: UUID(), createdAt: now, change: c)
        }
        return WatchEnvelope(installID: install, epoch: epoch, ops: ops)
    }

    // MARK: - Wire format

    func test_codec_roundTripsEveryChangeKind() throws {
        let lift = LiftSession(date: now, template: "Lift A")
        let changes: [WatchChange] = [
            .hydrationAdded(drink(16, at: now)),
            .hydrationDeleted(drink(16, at: now)),
            .minutesAdded(field: .guitar, minutes: 20, at: now),
            .fast(day: now, start: hours(-14), end: nil, brokeEarly: false, reason: nil),
            .completion(CompletionHistoryDTO(domain: StreakDomain.hydration.rawValue, timestamp: now)),
            .workoutEvent(WorkoutEventDTO(date: cal.startOfDay(for: now), completed: true, source: "lift", sourceID: UUID(), hkWorkoutUUID: nil)),
            .effortRecord(WorkoutEffortRecordDTO(WorkoutEffortRecord(activity: .lift, origin: .watch, startDate: hours(-1), endDate: now))),
            .liftSession(LiftSessionDTO(lift)),
            .prescriptionStatus(forDate: now, statusRaw: PrescribedWorkoutStatus.completed.rawValue, sessionUUIDString: nil),
        ]
        let sent = envelope(changes, epoch: UUID())
        let received = try SyncCodec.decode(WatchEnvelope.self, from: SyncCodec.encode(sent))
        XCTAssertEqual(received.ops.count, changes.count)
        XCTAssertEqual(received.ops.map(\.seq), sent.ops.map(\.seq))
        XCTAssertEqual(received.epoch, sent.epoch)
        guard case .minutesAdded(let field, let minutes, _) = received.ops[2].change else {
            return XCTFail("minutesAdded lost its shape")
        }
        XCTAssertEqual(field, .guitar)
        XCTAssertEqual(minutes, 20)
    }

    // MARK: - Matching

    func test_keys_matchHydrationWithinOneSecondOnly() throws {
        phone.insert(HydrationEntry(date: now, amountOz: 16))
        try phone.save()
        XCTAssertNotNil(try SyncKeys.hydrationEntry(matching: drink(16, at: now.addingTimeInterval(0.6)), in: phone))
        XCTAssertNil(try SyncKeys.hydrationEntry(matching: drink(16, at: now.addingTimeInterval(2)), in: phone))
        XCTAssertNil(try SyncKeys.hydrationEntry(matching: drink(12, at: now), in: phone))
        XCTAssertNil(try SyncKeys.hydrationEntry(matching: drink(16, at: now, .coffee), in: phone))
    }

    func test_keys_workoutEventPrefersSourceID() throws {
        let day = cal.startOfDay(for: now)
        let id = UUID()
        phone.insert(WorkoutEvent(date: day, completed: true, source: .lift, sourceID: id))
        phone.insert(WorkoutEvent(date: day, completed: true, source: .lift))
        try phone.save()
        let byID = try SyncKeys.workoutEvent(matching: WorkoutEventDTO(date: day, completed: true, source: "lift", sourceID: id, hkWorkoutUUID: nil), in: phone)
        XCTAssertEqual(byID?.sourceID, id)
        let other = try SyncKeys.workoutEvent(matching: WorkoutEventDTO(date: day, completed: true, source: "lift", sourceID: UUID(), hkWorkoutUUID: nil), in: phone)
        XCTAssertNil(other, "A different sourceID is a different event, even on the same day")
        let legacy = try SyncKeys.workoutEvent(matching: WorkoutEventDTO(date: day, completed: true, source: "lift", sourceID: nil, hkWorkoutUUID: nil), in: phone)
        XCTAssertNotNil(legacy)
        XCTAssertNil(legacy?.sourceID)
    }

    // MARK: - Phone applies Watch changes

    func test_phone_appliesDrinkOnce_evenWhenResent() throws {
        var ledger = SyncLedger.fresh()
        let env = envelope([.hydrationAdded(drink(16, at: now)), .hydrationAdded(drink(8, at: hours(1), .electrolyte))], epoch: ledger.epoch)

        let first = try WatchChangeApplier.apply(env, ledger: &ledger, context: phone, calendar: cal)
        XCTAssertEqual(first.applied, 2)
        XCTAssertTrue(first.touchedHydration)
        XCTAssertEqual(ledger.appliedSeq["w1"], 2)
        XCTAssertEqual(todayLog(phone).electrolyteSessions, 1)
        let afterFirst = todayLog(phone).waterOz

        // Same envelope again (transferUserInfo can deliver twice): watermark skips it.
        let again = try WatchChangeApplier.apply(env, ledger: &ledger, context: phone, calendar: cal)
        XCTAssertEqual(again.applied + again.skipped, 0)

        // Same drinks under new numbers (phone ledger lost): the key skips them.
        var lost = SyncLedger(epoch: ledger.epoch, generation: 0, appliedSeq: [:])
        let renumbered = try WatchChangeApplier.apply(env, ledger: &lost, context: phone, calendar: cal)
        XCTAssertEqual(renumbered.skipped, 2)
        XCTAssertEqual(todayLog(phone).waterOz, afterFirst, accuracy: 0.001)
        XCTAssertEqual(try phone.fetchCount(FetchDescriptor<HydrationEntry>()), 2)
    }

    func test_phone_deleteReversesTheDrink() throws {
        var ledger = SyncLedger.fresh()
        _ = try WatchChangeApplier.apply(envelope([.hydrationAdded(drink(16, at: now))], epoch: ledger.epoch),
                                         ledger: &ledger, context: phone, calendar: cal)
        XCTAssertEqual(todayLog(phone).waterOz, 16, accuracy: 0.001)
        _ = try WatchChangeApplier.apply(envelope([.hydrationDeleted(drink(16, at: now))], firstSeq: 2, epoch: ledger.epoch),
                                         ledger: &ledger, context: phone, calendar: cal)
        XCTAssertEqual(todayLog(phone).waterOz, 0, accuracy: 0.001)
        XCTAssertEqual(try phone.fetchCount(FetchDescriptor<HydrationEntry>()), 0)
    }

    func test_phone_addsMinutesOncePerChangeNumber() throws {
        var ledger = SyncLedger.fresh()
        let env = envelope([.minutesAdded(field: .japanese, minutes: 15, at: now)], epoch: ledger.epoch)
        _ = try WatchChangeApplier.apply(env, ledger: &ledger, context: phone, calendar: cal)
        _ = try WatchChangeApplier.apply(env, ledger: &ledger, context: phone, calendar: cal)
        XCTAssertEqual(todayLog(phone).japaneseMinutes, 15)
    }

    func test_phone_refusesChangesFromBeforeAReset() throws {
        var ledger = SyncLedger.fresh()
        let outcome = try WatchChangeApplier.apply(envelope([.hydrationAdded(drink(16, at: now))], epoch: UUID()),
                                                   ledger: &ledger, context: phone, calendar: cal)
        XCTAssertTrue(outcome.rejected)
        XCTAssertNil(ledger.appliedSeq["w1"])
        XCTAssertEqual(try phone.fetchCount(FetchDescriptor<HydrationEntry>()), 0)
    }

    func test_phone_refusesNewerProtocol() throws {
        var ledger = SyncLedger.fresh()
        var env = envelope([.hydrationAdded(drink(16, at: now))], epoch: ledger.epoch)
        env.protocolVersion = SyncProtocol.version + 1
        let outcome = try WatchChangeApplier.apply(env, ledger: &ledger, context: phone, calendar: cal)
        XCTAssertTrue(outcome.rejected)
        XCTAssertEqual(try phone.fetchCount(FetchDescriptor<HydrationEntry>()), 0)
    }

    func test_phone_acceptsChangesLoggedBeforeTheWatchsFirstSync() throws {
        var ledger = SyncLedger.fresh()
        let outcome = try WatchChangeApplier.apply(envelope([.hydrationAdded(drink(16, at: now))], epoch: nil),
                                                   ledger: &ledger, context: phone, calendar: cal)
        XCTAssertEqual(outcome.applied, 1)
    }

    func test_phone_workoutRowsAndRatings() throws {
        var ledger = SyncLedger.fresh()
        let day = cal.startOfDay(for: now)
        phone.insert(PrescribedWorkout(generatedAt: hours(-6), forDate: day, workoutType: .rest))
        try phone.save()

        let lift = LiftSession(date: hours(-1), template: "Lift A")
        let exercise = LiftExercise(name: "Squat", orderIndex: 0)
        exercise.sets = [LiftSet(weightLbs: 185, reps: 8, orderIndex: 0)]
        lift.exercises = [exercise]
        let record = WorkoutEffortRecord(activity: .lift, origin: .watch, startDate: hours(-1), endDate: now, title: "Lift A")
        let unrated = WorkoutEffortRecordDTO(record)
        let eventID = UUID()

        let first: [WatchChange] = [
            .liftSession(LiftSessionDTO(lift)),
            .workoutEvent(WorkoutEventDTO(date: day, completed: false, source: "lift", sourceID: eventID, hkWorkoutUUID: nil)),
            .effortRecord(unrated),
            .prescriptionStatus(forDate: now, statusRaw: PrescribedWorkoutStatus.completed.rawValue, sessionUUIDString: lift.sessionID?.uuidString),
        ]
        _ = try WatchChangeApplier.apply(envelope(first, epoch: ledger.epoch), ledger: &ledger, context: phone, calendar: cal)

        let ratedRecord = JSONImportService.makeWorkoutEffortRecord(from: unrated)
        ratedRecord.userEffort = 7
        let second: [WatchChange] = [
            .liftSession(LiftSessionDTO(lift)),
            .workoutEvent(WorkoutEventDTO(date: day, completed: true, source: "lift", sourceID: eventID, hkWorkoutUUID: nil)),
            .effortRecord(WorkoutEffortRecordDTO(ratedRecord)),
        ]
        _ = try WatchChangeApplier.apply(envelope(second, firstSeq: 5, epoch: ledger.epoch), ledger: &ledger, context: phone, calendar: cal)

        let lifts = try phone.fetch(FetchDescriptor<LiftSession>())
        XCTAssertEqual(lifts.count, 1, "The resent lift is the same session")
        XCTAssertEqual(lifts.first?.exercises?.first?.sets?.first?.weightLbs, 185)
        let events = try phone.fetch(FetchDescriptor<WorkoutEvent>())
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.completed, true, "Planned moves to done")
        let efforts = try phone.fetch(FetchDescriptor<WorkoutEffortRecord>())
        XCTAssertEqual(efforts.count, 1)
        XCTAssertEqual(efforts.first?.userEffort, 7, "The rating made after the workout reaches the phone")
        XCTAssertEqual(try phone.fetch(FetchDescriptor<PrescribedWorkout>()).first?.statusRaw, PrescribedWorkoutStatus.completed.rawValue)
    }

    // MARK: - Snapshot

    func test_snapshot_coversItsWindowsOnly() throws {
        let store = DailyLogStore(modelContext: phone, calendar: cal)
        store.upsert(for: now).waterOz = 40
        store.upsert(for: hours(-24 * 7)).waterOz = 30      // oldest day in the window
        store.upsert(for: hours(-24 * 8)).waterOz = 20      // just outside
        phone.insert(HydrationEntry(date: now, amountOz: 16))
        phone.insert(HydrationEntry(date: hours(-24), amountOz: 12))
        phone.insert(HydrationEntry(date: hours(-48), amountOz: 8))  // outside the 2-day window
        try phone.save()

        var ledger = SyncLedger.fresh()
        ledger.generation = 4
        ledger.appliedSeq = ["w1": 9]
        let snap = try SnapshotBuilder.snapshot(ledger: ledger, context: phone, calendar: cal, now: now)

        XCTAssertEqual(snap.generation, 5)
        XCTAssertEqual(snap.ackedWatchSeq["w1"], 9)
        XCTAssertEqual(snap.epoch, ledger.epoch)
        XCTAssertEqual(snap.dailyLogs.count, 2)
        XCTAssertEqual(Set(snap.hydrationEntries.map(\.amountOz)), [16, 12])
        XCTAssertEqual(snap.profile?.timezone, "Asia/Tokyo")
        XCTAssertLessThan(try SyncCodec.encode(snap).count, SyncProtocol.snapshotByteBudget)
    }

    func test_snapshot_ofABusyWeekFitsTheBudget() throws {
        let store = DailyLogStore(modelContext: phone, calendar: cal)
        for d in 0..<8 {
            let day = hours(Double(-24 * d))
            store.upsert(for: day).waterOz = 90
            phone.insert(WorkoutEvent(date: cal.startOfDay(for: day), completed: true, source: .lift, sourceID: UUID()))
            phone.insert(WorkoutEffortRecord(activity: .lift, origin: .phone, startDate: day, endDate: day.addingTimeInterval(3600), title: "Lift"))
            for k in 0..<6 { phone.insert(CompletionHistory(domain: .hydration, timestamp: day.addingTimeInterval(Double(k) * 600))) }
        }
        for k in 0..<30 { phone.insert(HydrationEntry(date: hours(Double(-k)), amountOz: 12)) }
        for dow in 1...7 {
            for b in 0..<12 {
                phone.insert(ScheduleBlock(dayOfWeek: dow, startTime: String(format: "%02d:00", 6 + b), endTime: String(format: "%02d:45", 6 + b),
                                           activity: "Block \(b)", type: .other, module: nil))
            }
        }
        try phone.save()
        let size = try SyncCodec.encode(SnapshotBuilder.snapshot(ledger: .fresh(), context: phone, calendar: cal, now: now)).count
        XCTAssertLessThan(size, SyncProtocol.snapshotByteBudget, "A full week came to \(size) bytes")
    }

    // MARK: - Watch replica

    func test_watch_keepsItsUnsentDrinkThroughASnapshot_andNeverDoublesIt() throws {
        let box = outbox()
        let ledgerStore = SyncLedgerStore(url: stateDir.appendingPathComponent("ledger.json"))
        todayLog(phone).waterOz = 32
        phone.insert(HydrationEntry(date: hours(-3), amountOz: 32))
        try phone.save()

        // First sync: the Watch gets the phone's 32 oz.
        let s1 = try SnapshotBuilder.snapshot(ledger: ledgerStore.ledger, context: phone, calendar: cal, now: now)
        XCTAssertEqual(try WatchSnapshotApplier.apply(s1, outbox: box, context: watch, calendar: cal), .applied)
        try ledgerStore.save(SyncLedger(epoch: s1.epoch, generation: s1.generation, appliedSeq: s1.ackedWatchSeq))
        XCTAssertEqual(todayLog(watch).waterOz, 32, accuracy: 0.001)

        // The Watch logs 16 oz and keeps it in its outbox.
        let wristDrink = drink(16, at: now)
        try WatchChangeApplier.apply(.hydrationAdded(wristDrink), context: watch, calendar: cal)
        try watch.save()
        try box.enqueue(.hydrationAdded(wristDrink), at: now)
        XCTAssertEqual(todayLog(watch).waterOz, 48, accuracy: 0.001)

        // A snapshot built before the phone saw it must not erase it.
        var l = ledgerStore.ledger
        let s2 = try SnapshotBuilder.snapshot(ledger: l, context: phone, calendar: cal, now: now)
        try WatchSnapshotApplier.apply(s2, outbox: box, context: watch, calendar: cal)
        XCTAssertEqual(todayLog(watch).waterOz, 48, accuracy: 0.001)
        XCTAssertEqual(box.pending.count, 1)
        l.generation = s2.generation

        // The phone applies it and confirms; the Watch drops it and doesn't add it twice.
        _ = try WatchChangeApplier.apply(box.envelope(), ledger: &l, context: phone, calendar: cal)
        try ledgerStore.save(l)
        XCTAssertEqual(todayLog(phone).waterOz, 48, accuracy: 0.001)
        let s3 = try SnapshotBuilder.snapshot(ledger: l, context: phone, calendar: cal, now: now)
        try WatchSnapshotApplier.apply(s3, outbox: box, context: watch, calendar: cal)
        XCTAssertTrue(box.pending.isEmpty)
        XCTAssertEqual(todayLog(watch).waterOz, 48, accuracy: 0.001)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<HydrationEntry>()), 2)
    }

    func test_watch_ignoresAnOlderSnapshot() throws {
        let box = outbox()
        var ledger = SyncLedger.fresh()
        todayLog(phone).waterOz = 10
        try phone.save()
        let old = try SnapshotBuilder.snapshot(ledger: ledger, context: phone, calendar: cal, now: now)
        ledger.generation = old.generation
        todayLog(phone).waterOz = 20
        try phone.save()
        let new = try SnapshotBuilder.snapshot(ledger: ledger, context: phone, calendar: cal, now: now)

        try WatchSnapshotApplier.apply(new, outbox: box, context: watch, calendar: cal)
        XCTAssertEqual(try WatchSnapshotApplier.apply(old, outbox: box, context: watch, calendar: cal), .ignoredStale)
        XCTAssertEqual(todayLog(watch).waterOz, 20, accuracy: 0.001)
    }

    func test_watch_dropsEverythingAfterThePhoneIsReset() throws {
        let box = outbox()
        let oldLedger = SyncLedger.fresh()
        let store = DailyLogStore(modelContext: phone, calendar: cal)
        store.upsert(for: hours(-24 * 30)).waterOz = 50   // older than any window
        let oldLift = LiftSession(date: hours(-24 * 30), template: "Lift A")
        oldLift.durationMinutes = 50   // finished: an unfinished one is never copied or wiped
        phone.insert(oldLift)
        try phone.save()
        try WatchSnapshotApplier.apply(try SnapshotBuilder.snapshot(ledger: oldLedger, context: phone, calendar: cal, now: now),
                                       outbox: box, context: watch, calendar: cal)
        try WatchSnapshotApplier.apply(try SnapshotBuilder.history(ledger: oldLedger, context: phone, calendar: cal, now: now),
                                       outbox: box, context: watch)
        // An old-window row the Watch held from before (as after cutover).
        watch.insert(DailyLog(date: hours(-24 * 30), calendar: cal))
        try watch.save()
        try box.enqueue(.minutesAdded(field: .guitar, minutes: 10, at: now), at: now)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<LiftSession>()), 1)

        // The phone erases its data and starts a new epoch.
        for row in try phone.fetch(FetchDescriptor<DailyLog>()) { phone.delete(row) }
        for row in try phone.fetch(FetchDescriptor<LiftSession>()) { phone.delete(row) }
        try phone.save()
        let fresh = SyncLedger.fresh()
        try WatchSnapshotApplier.apply(try SnapshotBuilder.snapshot(ledger: fresh, context: phone, calendar: cal, now: now),
                                       outbox: box, context: watch, calendar: cal)

        XCTAssertEqual(box.state.epoch, fresh.epoch)
        XCTAssertTrue(box.pending.isEmpty, "Changes made before the reset don't come back")
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<DailyLog>()), 0)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<LiftSession>()), 0)
    }

    func test_watch_historyReplacesSessions_butKeepsAnUnsentLift() throws {
        let box = outbox()
        let ledger = SyncLedger.fresh()
        let swim = SwimSession(date: hours(-24 * 3))
        swim.durationMinutes = 30   // finished: the phone's unfinished sessions are not copied
        phone.insert(swim)
        try phone.save()
        try WatchSnapshotApplier.apply(try SnapshotBuilder.snapshot(ledger: ledger, context: phone, calendar: cal, now: now),
                                       outbox: box, context: watch, calendar: cal)

        // Finished, as only finished sessions are queued for the phone.
        let wristLift = LiftSession(date: hours(-1), template: "Lift B")
        wristLift.durationMinutes = 40
        watch.insert(JSONImportService.makeLiftSession(from: LiftSessionDTO(wristLift)))
        try watch.save()
        try box.enqueue(.liftSession(LiftSessionDTO(wristLift)), at: now)

        let history = try SnapshotBuilder.history(ledger: ledger, context: phone, calendar: cal, now: now)
        XCTAssertEqual(try WatchSnapshotApplier.apply(history, outbox: box, context: watch), .applied)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<SwimSession>()), 1)
        let lifts = try watch.fetch(FetchDescriptor<LiftSession>())
        XCTAssertEqual(lifts.count, 1)
        XCTAssertEqual(lifts.first?.sessionID, wristLift.sessionID)
        XCTAssertEqual(try WatchSnapshotApplier.apply(history, outbox: box, context: watch), .ignoredStale)
    }

    /// A fast the Watch ended is flagged so the phone ends its fasting Live
    /// Activity; starting a fast is not.
    func test_phone_flagsAFastEndedOnTheWatch() throws {
        var started = WatchChangeApplier.Outcome()
        try WatchChangeApplier.apply(.fast(day: now, start: hours(-2), end: nil, brokeEarly: false, reason: nil),
                                     context: phone, calendar: cal, outcome: &started)
        XCTAssertFalse(started.endedFast)
        var ended = WatchChangeApplier.Outcome()
        try WatchChangeApplier.apply(.fast(day: now, start: hours(-2), end: now, brokeEarly: false, reason: nil),
                                     context: phone, calendar: cal, outcome: &ended)
        XCTAssertTrue(ended.endedFast)
    }

    /// A workout still under way on the Watch (its session is unfinished, so
    /// it was never queued for the phone) survives the phone's history, and
    /// the phone's own unfinished sessions are not copied to the Watch.
    func test_watch_historyKeepsAWorkoutStillUnderWay() throws {
        let box = outbox()
        let ledger = SyncLedger.fresh()
        let phoneSwim = SwimSession(date: hours(-24 * 2))
        phoneSwim.durationMinutes = 30
        phone.insert(phoneSwim)
        phone.insert(LiftSession(date: hours(-2), template: "Phone lift in progress"))
        try phone.save()
        try WatchSnapshotApplier.apply(try SnapshotBuilder.snapshot(ledger: ledger, context: phone, calendar: cal, now: now),
                                       outbox: box, context: watch, calendar: cal)

        let wristLift = LiftSession(date: hours(-0.5), template: "Lift A")
        watch.insert(wristLift)
        watch.insert(SwimSession(date: hours(-0.25)))
        watch.insert(BasketballSession(date: now, startTime: hours(-0.2), endTime: hours(-0.2)))
        watch.insert(CustomActivitySession(date: hours(-0.1), templateName: "Yoga", durationMinutes: 0))
        try watch.save()

        let history = try SnapshotBuilder.history(ledger: ledger, context: phone, calendar: cal, now: now)
        XCTAssertEqual(try WatchSnapshotApplier.apply(history, outbox: box, context: watch), .applied)
        let lifts = try watch.fetch(FetchDescriptor<LiftSession>())
        XCTAssertEqual(lifts.map(\.sessionID), [wristLift.sessionID], "The workout under way stays; the phone's unfinished lift is not copied")
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<SwimSession>()), 2, "The unfinished swim stays beside the phone's finished one")
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<BasketballSession>()), 1)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<CustomActivitySession>()), 1)

        // A later history neither deletes nor doubles anything.
        let later = try SnapshotBuilder.history(ledger: ledger, context: phone, calendar: cal, now: hours(1))
        XCTAssertEqual(try WatchSnapshotApplier.apply(later, outbox: box, context: watch), .applied)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<LiftSession>()), 1)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<SwimSession>()), 2)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<BasketballSession>()), 1)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<CustomActivitySession>()), 1)
    }

    /// A phone reset wipes the Watch's finished sessions but never a
    /// workout still under way there.
    func test_watch_resetKeepsAWorkoutStillUnderWay() throws {
        let box = outbox()
        try WatchSnapshotApplier.apply(try SnapshotBuilder.snapshot(ledger: SyncLedger.fresh(), context: phone, calendar: cal, now: now),
                                       outbox: box, context: watch, calendar: cal)
        let finished = LiftSession(date: hours(-24 * 30), template: "Lift B")
        finished.durationMinutes = 45
        watch.insert(finished)
        let underWay = LiftSession(date: hours(-0.5), template: "Lift A")
        watch.insert(underWay)
        watch.insert(BasketballSession(date: now, startTime: hours(-0.2), endTime: hours(-0.2)))
        try watch.save()

        try WatchSnapshotApplier.apply(try SnapshotBuilder.snapshot(ledger: SyncLedger.fresh(), context: phone, calendar: cal, now: now),
                                       outbox: box, context: watch, calendar: cal)
        let lifts = try watch.fetch(FetchDescriptor<LiftSession>())
        XCTAssertEqual(lifts.map(\.sessionID), [underWay.sessionID])
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<BasketballSession>()), 1)
    }

    // MARK: - Outbox

    func test_outbox_survivesARelaunch() throws {
        let box = outbox()
        let installID = box.installID
        try box.enqueue(.minutesAdded(field: .music, minutes: 5, at: now), at: now)
        try box.enqueue(.completion(CompletionHistoryDTO(domain: StreakDomain.learning.rawValue, timestamp: now)), at: now)

        let reopened = outbox()
        XCTAssertEqual(reopened.installID, installID)
        XCTAssertEqual(reopened.pending.map(\.seq), [1, 2])
        try reopened.acknowledge(through: 1)
        XCTAssertEqual(outbox().pending.map(\.seq), [2])
        XCTAssertEqual(try outbox().enqueue(.minutesAdded(field: .music, minutes: 5, at: now)).seq, 3)
    }

    func test_outbox_firstEpochKeepsChanges_laterEpochDropsThem() throws {
        let box = outbox()
        try box.enqueue(.minutesAdded(field: .music, minutes: 5, at: now), at: now)
        XCTAssertTrue(try box.adopt(epoch: UUID()))
        XCTAssertEqual(box.pending.count, 1, "What the Watch logged before its first sync still goes to the phone")
        XCTAssertTrue(try box.adopt(epoch: UUID()))
        XCTAssertTrue(box.pending.isEmpty)
        XCTAssertEqual(box.envelope().epoch, box.state.epoch)
    }

    func test_ledgerStore_newEpochAfterReset() throws {
        let url = stateDir.appendingPathComponent("ledger.json")
        let store = SyncLedgerStore(url: url)
        var l = store.ledger
        l.appliedSeq["w1"] = 4
        try store.save(l)
        XCTAssertEqual(SyncLedgerStore(url: url).ledger, l)
        try store.beginNewEpoch()
        XCTAssertNotEqual(SyncLedgerStore(url: url).ledger.epoch, l.epoch)
        XCTAssertTrue(SyncLedgerStore(url: url).ledger.appliedSeq.isEmpty)
    }
}
