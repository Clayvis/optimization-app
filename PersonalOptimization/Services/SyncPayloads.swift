import Foundation

// Wire format for direct iPhone <-> Apple Watch sync over WatchConnectivity.
//
// The phone is the only full store. It sends the Watch a small rolling
// snapshot of what the Watch shows (PhoneSnapshot, through the application
// context) and a longer session history now and then (PhoneHistory, as a
// file). The Watch sends back what it logged as numbered changes
// (WatchEnvelope, through transferUserInfo), and keeps each change in its
// outbox until a snapshot says the phone has applied it.
//
// Every row travels as the same DTO the JSON backup uses, so a sync and a
// restore map fields the same way. Nothing here touches iCloud.

enum SyncProtocol {
    /// Bumped when a payload changes in a way an older build can't read.
    /// A receiver ignores payloads with a higher version than its own.
    static let version = 1
    /// WatchConnectivity's application context is capped by the system; the
    /// snapshot is kept under this many compressed bytes.
    static let snapshotByteBudget = 48 * 1024
}

/// What the Watch needs to show today and the last week, sent by the phone.
/// Each list replaces the Watch's copy of that type inside its window.
struct PhoneSnapshot: Codable, Sendable {
    var protocolVersion: Int = SyncProtocol.version
    /// Changes when the phone's data is reset or restored. A Watch that sees
    /// a new epoch drops its copy and any changes made under the old one.
    var epoch: UUID
    /// Increases with every snapshot, so an older one arriving late is ignored.
    var generation: Int
    var generatedAt: Date
    /// Highest Watch change number the phone has applied, per Watch install.
    var ackedWatchSeq: [String: Int]
    /// Start of the oldest day covered by daily logs, workout events, effort
    /// records, completions and prescriptions.
    var dayWindowStart: Date
    /// Start of the oldest day covered by hydration entries.
    var hydrationWindowStart: Date

    var profile: UserProfileDTO?
    var scheduleBlocks: [ScheduleBlockDTO]
    var customTemplates: [CustomActivityTemplateDTO]
    var streakCounters: [StreakCounterDTO]
    var learningStreaks: [LearningStreakDTO]
    var prescribedWorkouts: [PrescribedWorkoutDTO]
    var dailyLogs: [DailyLogDTO]
    var hydrationEntries: [HydrationEntryDTO]
    var workoutEvents: [WorkoutEventDTO]
    var effortRecords: [WorkoutEffortRecordDTO]
    var completions: [CompletionHistoryDTO]
    /// Whether the iPhone shows the One Piece skin, so the Watch matches it.
    /// Optional so snapshots from builds without the skin still decode.
    var grandLineSkin: Bool? = nil
}

/// Older training history for the Watch's workout screens, sent as a file.
/// Sessions cover [windowStart, now]; effort records cover
/// [windowStart, effortWindowEnd), the part the snapshot doesn't carry.
struct PhoneHistory: Codable, Sendable {
    var protocolVersion: Int = SyncProtocol.version
    var epoch: UUID
    var generatedAt: Date
    var windowStart: Date
    var effortWindowEnd: Date

    var liftSessions: [LiftSessionDTO]
    var swimSessions: [SwimSessionDTO]
    var basketballSessions: [BasketballSessionDTO]
    var customSessions: [CustomActivitySessionDTO]
    var effortRecords: [WorkoutEffortRecordDTO]
}

/// DailyLog minute counters the Watch can add to.
enum MinutesField: String, Codable, Sendable, CaseIterable {
    case japanese, guitar, music, coursework
}

/// One thing the user did on the Watch. Applying a change twice has the same
/// effect as applying it once, except `minutesAdded`, which the phone's
/// change-number watermark protects.
enum WatchChange: Codable, Sendable {
    case hydrationAdded(HydrationEntryDTO)
    case hydrationDeleted(HydrationEntryDTO)
    case minutesAdded(field: MinutesField, minutes: Int, at: Date)
    /// Sets the fast fields of the day containing `day` to these values.
    case fast(day: Date, start: Date?, end: Date?, brokeEarly: Bool, reason: String?)
    case completion(CompletionHistoryDTO)
    case workoutEvent(WorkoutEventDTO)
    /// Inserts the record, or updates the one with the same id.
    case effortRecord(WorkoutEffortRecordDTO)
    case liftSession(LiftSessionDTO)
    case swimSession(SwimSessionDTO)
    case basketballSession(BasketballSessionDTO)
    case customSession(CustomActivitySessionDTO)
    /// Sets the status of the newest prescription for the day containing `forDate`.
    case prescriptionStatus(forDate: Date, statusRaw: String, sessionUUIDString: String?)
}

/// A change with its place in the Watch's outbox.
struct WatchOp: Codable, Sendable {
    /// Increases by one per change on a Watch install, starting at 1.
    var seq: Int
    var opID: UUID
    var createdAt: Date
    var change: WatchChange
}

/// What the Watch sends: every change the phone hasn't confirmed yet.
struct WatchEnvelope: Codable, Sendable {
    var protocolVersion: Int = SyncProtocol.version
    /// Random per Watch install; the phone keeps one watermark per install.
    var installID: String
    /// The phone epoch the Watch last saw, nil before its first snapshot.
    var epoch: UUID?
    var ops: [WatchOp]
}

/// JSON plus LZFSE compression for everything that crosses to the other device.
enum SyncCodec {
    enum CodecError: Error { case compressionFailed, decompressionFailed }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let json = try JSONEncoder().encode(value)
        do {
            return try (json as NSData).compressed(using: .lzfse) as Data
        } catch {
            throw CodecError.compressionFailed
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let json: Data
        do {
            json = try (data as NSData).decompressed(using: .lzfse) as Data
        } catch {
            throw CodecError.decompressionFailed
        }
        return try JSONDecoder().decode(type, from: json)
    }
}
