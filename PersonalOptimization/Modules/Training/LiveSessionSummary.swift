import Foundation

/// What the watch knows about a workout when it ends: its window, active time
/// (pauses excluded), Health's heart-rate statistics, energy, distance, the
/// live zone time and the saved HKWorkout's UUID.
///
/// Plain values (Foundation only) so the typed-session writers, the phone
/// tests and the macOS harness never need HealthKit.
struct LiveSessionSummary: Sendable, Equatable, Codable {
    let start: Date
    let end: Date
    /// Seconds the workout was running, pauses excluded.
    let activeSeconds: TimeInterval
    let averageHR: Double?
    let maxHR: Double?
    let activeKcal: Double?
    let distanceMeters: Double?
    /// Seconds in heart-rate zones 1-5 (always five values).
    let zoneSeconds: [Double]
    let hkWorkoutUUID: UUID?

    init(start: Date,
         end: Date,
         activeSeconds: TimeInterval,
         averageHR: Double? = nil,
         maxHR: Double? = nil,
         activeKcal: Double? = nil,
         distanceMeters: Double? = nil,
         zoneSeconds: [Double] = [],
         hkWorkoutUUID: UUID? = nil) {
        self.start = start
        self.end = end
        self.activeSeconds = activeSeconds
        self.averageHR = averageHR
        self.maxHR = maxHR
        self.activeKcal = activeKcal
        self.distanceMeters = distanceMeters
        self.zoneSeconds = Self.cleanZones(zoneSeconds)
        self.hkWorkoutUUID = hkWorkoutUUID
    }

    /// Whole minutes for the session row (rounded, at least 1).
    var durationMinutes: Int {
        let minutes = (activeSeconds / 60).rounded()
        guard minutes.isFinite, minutes >= 1 else { return 1 }
        return Int(Swift.min(minutes, Double(Int32.max)))
    }

    /// Whole beats per minute for the session rows' `avgHR`.
    var averageBPM: Int? { TrainingLoadPresentation.beatsPerMinute(averageHR) }
    var maxBPM: Int? { TrainingLoadPresentation.beatsPerMinute(maxHR) }

    /// Basketball's `hrZoneMinutes` ("zone1"...), zones with no time left out.
    var zoneMinutes: [String: Int] { TrainingLoadPresentation.zoneMinutes(zoneSeconds) }

    /// True when any heart rate was measured.
    var hasHeartRate: Bool {
        averageHR != nil || maxHR != nil || zoneSeconds.contains { $0 > 0 }
    }

    /// Builds the summary from what the live session collected.
    ///
    /// - `activeSeconds`: the builder's elapsed time, capped at the window; a
    ///   missing or invalid value falls back to the wall-clock window.
    /// - Heart rate: Health's statistics when plausible, else the live
    ///   readings' mean and max. A max below the average is raised to it.
    /// - Energy below 1 kcal and distance of 0 read as not measured.
    static func make(start: Date,
                     end: Date,
                     activeSeconds: TimeInterval?,
                     statisticsAverageHR: Double?,
                     statisticsMaxHR: Double?,
                     accumulator: LiveZoneAccumulator,
                     zoneSeconds: [Double]? = nil,
                     activeKcal: Double?,
                     distanceMeters: Double?,
                     hkWorkoutUUID: UUID?) -> LiveSessionSummary {
        let window = Swift.max(0, end.timeIntervalSince(start))
        let active: TimeInterval
        if let activeSeconds, activeSeconds.isFinite, activeSeconds > 0 {
            // Paused time only ever shortens the window.
            active = window > 0 ? Swift.min(activeSeconds, window) : activeSeconds
        } else {
            active = window
        }
        let average = plausible(statisticsAverageHR) ?? plausible(accumulator.averageBPM)
        var maximum = plausible(statisticsMaxHR) ?? plausible(accumulator.maxBPM)
        if let average, let current = maximum, current < average { maximum = average }
        if maximum == nil, let average { maximum = average }
        let kcal = activeKcal.flatMap { $0.isFinite && $0 >= 1 ? $0 : nil }
        let distance = distanceMeters.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        return LiveSessionSummary(start: start,
                                  end: end,
                                  activeSeconds: active,
                                  averageHR: average,
                                  maxHR: maximum,
                                  activeKcal: kcal,
                                  distanceMeters: distance,
                                  zoneSeconds: zoneSeconds ?? accumulator.zoneSeconds,
                                  hkWorkoutUUID: hkWorkoutUUID)
    }

    /// A workout recorded without Health (access off, or the live session
    /// never started): the window only.
    static func wallClock(start: Date, end: Date) -> LiveSessionSummary {
        LiveSessionSummary(start: start, end: Swift.max(start, end),
                           activeSeconds: Swift.max(0, end.timeIntervalSince(start)))
    }

    /// The watch workout clock while no live Health session records: an
    /// ended workout (End ran, or watchOS stopped it, including a result
    /// restored after a relaunch) stays at its measured active time, the
    /// value End saves; otherwise wall clock from the session start.
    static func clockSeconds(ended: LiveSessionSummary?, sessionStart: Date, at date: Date) -> TimeInterval {
        if let ended { return ended.activeSeconds }
        return Swift.max(0, date.timeIntervalSince(sessionStart))
    }

    private static func plausible(_ value: Double?) -> Double? {
        guard let value, value.isFinite, TrainingLoad.plausibleHeartRate.contains(value) else { return nil }
        return value
    }

    private static func cleanZones(_ zones: [Double]) -> [Double] {
        (0..<LiveZoneAccumulator.zoneCount).map { index in
            guard index < zones.count, zones[index].isFinite else { return 0 }
            return Swift.max(0, zones[index])
        }
    }
}
