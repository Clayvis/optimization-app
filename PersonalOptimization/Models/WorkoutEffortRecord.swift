import Foundation
import SwiftData

/// One workout's effort and training load (SchemaV14). Written for sessions
/// logged on the phone, sessions recorded by the watch app, and HKWorkouts
/// imported from Health. Load is session-RPE units: effort (1-10) x minutes.
///
/// CloudKit-safe: every field has a default or is optional and nothing is
/// unique. Duplicates (the same workout seen from the watch and from Health)
/// are resolved by `WorkoutEffortService.reconcile`, which stamps
/// `supersededAt` on the losers. Rows are never deleted outside a user
/// restore (CLAUDE.md retention).
@Model
final class WorkoutEffortRecord {
    var id: UUID = UUID()
    var startDate: Date = Date.distantPast
    var endDate: Date = Date.distantPast
    var activityRaw: String = WorkoutEffortActivity.other.rawValue
    var title: String = ""
    var originRaw: String = WorkoutEffortOrigin.phone.rawValue
    /// LiftSession.sessionID or WorkoutEvent.sourceID as a string, when the
    /// record belongs to a session logged in the app.
    var sessionRef: String?
    /// HKWorkout UUID string when the workout exists in Health.
    var hkWorkoutUUID: String?
    var durationSeconds: Double = 0
    var activeKcal: Double?
    var avgHR: Double?
    var maxHR: Double?
    /// Seconds in heart-rate zones 1-5 (% heart-rate reserve), comma separated.
    var zoneSecondsCSV: String = "0,0,0,0,0"
    /// The user's 1-10 rating (Apple's workout effort scale).
    var userEffort: Double?
    /// Apple's estimated 1-10 effort for the workout.
    var estimatedEffort: Double?
    /// Effort x minutes, recomputed whenever an input changes.
    var load: Double = 0
    var loadBasisRaw: String = WorkoutEffortLoadBasis.activityDefault.rawValue
    /// Non-nil when a better record for the same workout exists. Superseded
    /// rows are kept, and every query skips them.
    var supersededAt: Date?
    var createdAt: Date = Date.distantPast

    init(activity: WorkoutEffortActivity,
         origin: WorkoutEffortOrigin,
         startDate: Date,
         endDate: Date,
         title: String = "",
         createdAt: Date = Date()) {
        self.id = UUID()
        self.activityRaw = activity.rawValue
        self.originRaw = origin.rawValue
        self.startDate = startDate
        self.endDate = endDate
        self.durationSeconds = max(0, endDate.timeIntervalSince(startDate))
        self.title = title
        self.createdAt = createdAt
    }

    var activity: WorkoutEffortActivity {
        get { WorkoutEffortActivity(rawValue: activityRaw) ?? .other }
        set { activityRaw = newValue.rawValue }
    }

    var origin: WorkoutEffortOrigin {
        get { WorkoutEffortOrigin(rawValue: originRaw) ?? .phone }
        set { originRaw = newValue.rawValue }
    }

    var loadBasis: WorkoutEffortLoadBasis {
        get { WorkoutEffortLoadBasis(rawValue: loadBasisRaw) ?? .activityDefault }
        set { loadBasisRaw = newValue.rawValue }
    }

    /// Five zone durations in seconds. Malformed or short CSV reads as zeros
    /// for the missing entries; negative values read as zero.
    var zoneSeconds: [Double] {
        get { Self.parseZoneCSV(zoneSecondsCSV) }
        set { zoneSecondsCSV = Self.zoneCSV(newValue) }
    }

    var minutes: Double { durationSeconds / 60 }

    /// The 1-10 effort behind `load` (load / minutes), nil for a zero-length record.
    var effortScore: Double? {
        guard durationSeconds > 0, load.isFinite else { return nil }
        return load / minutes
    }

    var isLive: Bool { supersededAt == nil }

    static let zoneCount = 5

    static func parseZoneCSV(_ csv: String) -> [Double] {
        let parts = csv.split(separator: ",", omittingEmptySubsequences: false)
        return (0..<zoneCount).map { index in
            guard index < parts.count,
                  let value = Double(parts[index].trimmingCharacters(in: .whitespaces)),
                  value.isFinite, value > 0 else { return 0 }
            return value
        }
    }

    static func zoneCSV(_ seconds: [Double]) -> String {
        (0..<zoneCount).map { index -> String in
            let value = index < seconds.count ? seconds[index] : 0
            let clean = value.isFinite ? max(0, value) : 0
            return String(Int(clean.rounded()))
        }.joined(separator: ",")
    }
}
