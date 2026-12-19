import Foundation
import SwiftData
import os

@MainActor
final class BasketballService {
    private let modelContext: ModelContext
    private let healthKit: HealthKitServiceProtocol?
    private let logger = Logger.app

    init(modelContext: ModelContext, healthKit: HealthKitServiceProtocol? = nil) {
        self.modelContext = modelContext
        self.healthKit = healthKit
    }

    /// Starts a session at `start`, with a placeholder endTime equal to start.
    func startSession(at start: Date) throws -> BasketballSession {
        let session = BasketballSession(date: start, startTime: start, endTime: start)
        modelContext.insert(session)
        try modelContext.save()
        return session
    }

    /// Adds one minute to the zone bucket for the given heart rate.
    func logMinute(in session: BasketballSession, bpm: Int, maxHR: Int) throws {
        let zone = BasketballService.zone(for: bpm, maxHR: maxHR)
        var zones = session.hrZoneMinutes
        zones[zone, default: 0] += 1
        session.hrZoneMinutes = zones
        try modelContext.save()
    }

    /// Closes the session and writes check-in fields. Also stamps the DailyLog with
    /// today's Achilles score so the cross-pillar dashboard surfaces it.
    /// HealthKit write is dispatched fire-and-forget via SessionLifecycleService.
    ///
    /// With `effort` (the phone and watch end flows), the session's
    /// WorkoutEffortRecord is saved with the ledger entry (linked through the
    /// event's `sourceID`, which the watch supplies), the user's rating goes to
    /// Health with the workout, and the returned task then stores Health's
    /// average and max heart rate and the zone minutes on the session. Heart
    /// rate the watch measured live is stored right away, with its HKWorkout
    /// UUID on the ledger event. Tests await the task.
    ///
    /// `hydrationOz` is water drunk during the game that is not in the
    /// hydration log yet (bridged as one entry). The phone and watch screens
    /// log water as it is drunk (`logSessionWater`) and pass 0. The session's
    /// `hydrationOz` is the water logged between start and `waterWindowEnd`
    /// (default `endTime`), from any screen or device, plus the bridged
    /// amount, so no drink counts twice. The watch passes its wall-clock end
    /// there, because its `endTime` counts active minutes only.
    @discardableResult
    func endSession(_ session: BasketballSession,
                    endTime: Date,
                    achillesPostScore: Int?,
                    hydrationOz: Double,
                    estimatedCalories: Double? = nil,
                    effort: SessionEffortInput? = nil,
                    waterWindowEnd: Date? = nil) throws -> Task<Void, Never>? {
        // An unfinished session has endTime == startTime. A second End (double
        // tap, or a retry after the first one saved) must not log it twice.
        guard session.startTime == session.endTime else { return nil }
        session.hydrationOz = sessionWaterOz(session, through: max(endTime, waterWindowEnd ?? endTime))
            + max(0, hydrationOz)
        session.endTime = endTime
        session.achillesPostScore = achillesPostScore

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = UserCalendar.timezone(modelContext: modelContext)
        let dailyLog = DailyLogStore(modelContext: modelContext, calendar: cal).upsert(for: session.date)
        if let achillesPostScore { dailyLog.achillesPain = achillesPostScore }
        let day = cal.startOfDay(for: session.date)
        let sourceID = effort?.eventSourceID ?? UUID()
        modelContext.insert(WorkoutEvent(date: day, completed: true, source: .basketball, sourceID: sourceID,
                                         hkWorkoutUUID: effort?.hkWorkoutUUID))
        if let measured = effort?.measuredHeartRate {
            // The watch measured these live; Health is not read again.
            if let average = measured.averageBPM { session.avgHR = average }
            if let max = measured.maxBPM { session.maxHR = max }
            let zones = TrainingLoadPresentation.zoneMinutes(measured.zoneSeconds)
            if !zones.isEmpty { session.hrZoneMinutes = zones }
        }
        let recorder = SessionEffortRecorder(modelContext: modelContext, healthKit: healthKit, calendar: cal)
        let window = SessionEffortWindow(activity: .basketball, title: "Basketball", start: session.startTime,
                                         end: endTime, sessionRef: sourceID.uuidString)
        if let effort { recorder.recordEnd(window, input: effort) }

        // Bridge in-session hydration into the global hydration ledger so the
        // Hydration tab + streaks reflect water consumed during basketball.
        // Idempotent per session: a HydrationEntry stamped at session.date with a
        // "basketball" note is upserted rather than appended.
        if hydrationOz > 0 {
            let sessionDay = session.date
            let note = Self.hydrationNote
            let descriptor = FetchDescriptor<HydrationEntry>(
                predicate: #Predicate<HydrationEntry> {
                    $0.date == sessionDay && $0.note == note
                }
            )
            let existing = modelContext.fetchFirstOrNil(descriptor)
            let priorEffective = existing?.effectiveOz ?? 0
            let entry: HydrationEntry
            if let existing {
                entry = existing
                entry.amountOz = hydrationOz
                entry.beverageTypeRaw = BeverageType.water.rawValue
            } else {
                entry = HydrationEntry(date: session.date,
                                       amountOz: hydrationOz,
                                       beverageType: .water,
                                       note: Self.hydrationNote)
                modelContext.insert(entry)
            }
            dailyLog.waterOz = max(0, dailyLog.waterOz - priorEffective + entry.effectiveOz)
            CompletionHistoryWriter.record(domain: .hydration, at: session.date, modelContext: modelContext)
        }

        do {
            try modelContext.save()
        } catch {
            // Back to unfinished, so the visible retry can save it.
            modelContext.rollback()
            logger.error("Basketball save failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        CompletionHistoryWriter.record(domain: .workout, at: session.date, modelContext: modelContext)
        logger.info("Ended basketball session, achilles=\(achillesPostScore ?? -1, privacy: .public)")

        SessionLifecycleService.shared.dispatchHealthKitWorkout(
            activityType: .basketball,
            start: session.startTime,
            end: endTime,
            totalEnergyKcal: estimatedCalories,
            totalDistanceMeters: nil,
            userEffort: effort?.userEffort,
            healthKit: healthKit,
            modelContainer: modelContext.container
        )
        #if os(iOS)
        WorkoutLiveActivityController.dismissAllSync()
        #endif
        guard let effort else { return nil }
        return recorder.enrichLater(window, input: effort) { heartRate in
            if let average = heartRate.averageBPM { session.avgHR = average }
            if let max = heartRate.maxBPM { session.maxHR = max }
            let zones = TrainingLoadPresentation.zoneMinutes(heartRate.zoneSeconds)
            if !zones.isEmpty { session.hrZoneMinutes = zones }
        }
    }

    // MARK: - Water during the session

    /// Note on HydrationEntry rows logged from a basketball session: the
    /// session's water control and the end-of-game bridge (stamped at the
    /// session's start).
    static let hydrationNote = "basketball"

    /// Ounces logged between the session's start and `end`, from any screen
    /// or device, leaving out the end-of-game bridge entry. Water logged on
    /// the Hydration page during the game counts here too, so the session
    /// screen and the Hydration page agree and nothing is entered twice.
    func sessionWaterOz(_ session: BasketballSession, through end: Date) -> Double {
        sessionEntries(session, through: end)
            .filter { !($0.date == session.date && $0.note == Self.hydrationNote) }
            .reduce(0) { $0 + $1.amountOz }
    }

    /// Logs `oz` of water as its own HydrationEntry through `hydration` right
    /// away, so today's total, the streak and the watch face update during the
    /// game, not at the end.
    /// - Throws: SwiftData save errors.
    func logSessionWater(_ session: BasketballSession, oz: Double, hydration: HydrationService,
                         at date: Date = Date()) throws {
        guard oz > 0 else { return }
        // Strictly after the start, so it can never be taken for the bridge entry.
        let stamp = max(date, session.startTime.addingTimeInterval(1))
        try hydration.logBeverage(amountOz: oz, beverageType: .water, at: stamp, note: Self.hydrationNote)
    }

    /// Removes the latest entry this session's water control logged (the
    /// user tapped minus; an explicit user action). Water logged elsewhere is
    /// never removed. Returns false when there is nothing to undo.
    /// - Throws: SwiftData save errors.
    @discardableResult
    func undoSessionWater(_ session: BasketballSession, hydration: HydrationService,
                          now: Date = Date()) throws -> Bool {
        let candidates = sessionEntries(session, through: now)
            .filter { $0.note == Self.hydrationNote && $0.date > session.date }
        guard let latest = candidates.max(by: { $0.date < $1.date }) else { return false }
        try hydration.deleteEntry(latest)
        return true
    }

    private func sessionEntries(_ session: BasketballSession, through end: Date) -> [HydrationEntry] {
        let start = session.startTime
        let upper = max(end, start)
        return modelContext.fetchOrEmpty(FetchDescriptor<HydrationEntry>(
            predicate: #Predicate<HydrationEntry> { $0.date >= start && $0.date <= upper }
        ))
    }

    /// Removes an unfinished session the user discarded (an explicit,
    /// confirmed user action). A finished session is never removed.
    /// Throws `SessionDiscardError.finished`, or the save error.
    func discardSession(_ session: BasketballSession) throws {
        guard session.startTime == session.endTime else { throw SessionDiscardError.finished }
        modelContext.delete(session)
        try modelContext.save()
        logger.info("Discarded an unfinished basketball session at the user's request")
    }

    /// Active session = endTime equals startTime (placeholder set by startSession).
    func currentSession(at date: Date) -> BasketballSession? {
        let descriptor = FetchDescriptor<BasketballSession>(
            sortBy: [SortDescriptor(\.startTime, order: .reverse)]
        )
        let sessions = modelContext.fetchOrEmpty(descriptor)
        return sessions.first { $0.startTime == $0.endTime }
    }

    // MARK: - Pure helpers

    /// Maps a heart rate to one of zone1..zone5 by % of max HR.
    /// <60% = zone1, 60-70% = zone2, 70-80% = zone3, 80-90% = zone4, >=90% = zone5.
    static func zone(for bpm: Int, maxHR: Int) -> String {
        guard maxHR > 0 else { return "zone1" }
        let pct = Double(bpm) / Double(maxHR)
        switch pct {
        case ..<0.6: return "zone1"
        case ..<0.7: return "zone2"
        case ..<0.8: return "zone3"
        case ..<0.9: return "zone4"
        default:     return "zone5"
        }
    }

    /// Should we prompt the user to drink? Cadence is 30 min from start, only re-prompts
    /// after the previous prompt rolls past another 30-minute multiple.
    static func shouldPromptHydration(elapsed: TimeInterval, lastPromptElapsed: TimeInterval?) -> Bool {
        let cadence: TimeInterval = 30 * 60
        let nextDue = ((lastPromptElapsed ?? 0) / cadence + 1) * cadence
        return elapsed >= nextDue
    }
}
