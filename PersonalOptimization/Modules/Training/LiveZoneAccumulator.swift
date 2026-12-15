import Foundation

/// Time in heart-rate zones built from live readings while a workout runs
/// (the watch's live workout builder reports a reading every few seconds).
///
/// Same rule as `TrainingLoad.zoneSeconds`: each reading counts until the
/// next one, never longer than `maxGap`, in the zone `TrainingLoad.zone`
/// gives it. Implausible, duplicate or out-of-order readings are dropped, and
/// paused time is never counted. The plain mean and max of the readings are
/// kept as a fallback for when Health's own statistics are missing.
///
/// Foundation only, so the macOS harness and the phone tests can run it.
struct LiveZoneAccumulator: Sendable, Equatable {
    private(set) var profile: TrainingLoad.HeartRateProfile
    let maxGap: TimeInterval
    private(set) var zoneSeconds: [Double]
    private(set) var readingCount = 0
    private(set) var maxBPM: Double?
    private(set) var isPaused = false
    private var bpmTotal: Double = 0
    private var last: TrainingLoad.HeartRateSample?
    /// Newest reading date ever accepted, kept across pauses so a stale
    /// reading delivered after a resume is still rejected.
    private var newest: Date?

    init(profile: TrainingLoad.HeartRateProfile = .fallback, maxGap: TimeInterval = TrainingLoad.maxSampleGap) {
        self.profile = profile
        self.maxGap = maxGap
        self.zoneSeconds = [Double](repeating: 0, count: Self.zoneCount)
    }

    static let zoneCount = 5

    /// Mean of the accepted readings, nil before the first one.
    var averageBPM: Double? {
        readingCount > 0 ? bpmTotal / Double(readingCount) : nil
    }

    /// Total counted zone time in seconds.
    var countedSeconds: Double { zoneSeconds.reduce(0, +) }

    /// Adds one reading. The previous reading's span (up to this one, capped
    /// at `maxGap`) goes to its zone. Readings while paused are ignored.
    mutating func add(_ sample: TrainingLoad.HeartRateSample) {
        guard !isPaused,
              sample.bpm.isFinite,
              TrainingLoad.plausibleHeartRate.contains(sample.bpm) else { return }
        if let newest, sample.date <= newest { return }
        close(until: sample.date)
        last = sample
        newest = sample.date
        readingCount += 1
        bpmTotal += sample.bpm
        maxBPM = Swift.max(maxBPM ?? sample.bpm, sample.bpm)
    }

    /// Counts the open span up to `date`, then stops counting until `resume`.
    mutating func pause(at date: Date) {
        guard !isPaused else { return }
        close(until: date)
        last = nil
        isPaused = true
    }

    /// Starts counting again from the next reading; the paused gap is never
    /// counted.
    mutating func resume(at date: Date) {
        _ = date
        isPaused = false
        last = nil
    }

    /// Counts the open span up to `date` and returns the zone seconds. Later
    /// readings start a new span, so calling this twice never double counts.
    @discardableResult
    mutating func finish(at date: Date) -> [Double] {
        if !isPaused { close(until: date) }
        last = nil
        return zoneSeconds
    }

    /// Replaces the max and resting heart rate used for zones from now on
    /// (already counted time keeps its zone).
    mutating func update(profile: TrainingLoad.HeartRateProfile) {
        self.profile = profile
    }

    private mutating func close(until date: Date) {
        guard let last else { return }
        let span = Swift.min(date.timeIntervalSince(last.date), maxGap)
        guard span > 0, span.isFinite else { return }
        zoneSeconds[TrainingLoad.zone(forBPM: last.bpm, profile: profile) - 1] += span
    }
}
