import Foundation

/// Payloads of the watch's `workoutStarted` and `workoutEnded` connectivity
/// events. The watch sends each one live (when the phone is reachable) and
/// queued (delivered later even when the phone app is closed), so the phone
/// clears its "workout in progress" state and has the numbers before the
/// direct sync delivers the rows. The session id lets the phone ignore a start that
/// arrives after its own end.
///
/// Foundation only, so the shape is testable on any platform.
enum WorkoutSyncPayload {
    enum Key {
        static let type = "type"
        static let template = "template"
        static let sessionID = "sessionID"
        static let minutes = "minutes"
        static let averageHR = "avgHR"
        static let maxHR = "maxHR"
        static let activeKcal = "kcal"
        static let distanceMeters = "meters"
        static let hkWorkoutUUID = "hkWorkoutUUID"
        static let discarded = "discarded"
    }

    static func started(type: String, template: String?, sessionID: UUID) -> [String: String] {
        var payload = [Key.type: type, Key.sessionID: sessionID.uuidString]
        if let template, !template.isEmpty { payload[Key.template] = template }
        return payload
    }

    /// The end payload. A discarded workout carries no numbers.
    static func ended(type: String,
                      template: String?,
                      sessionID: UUID,
                      summary: LiveSessionSummary?,
                      discarded: Bool = false) -> [String: String] {
        var payload = started(type: type, template: template, sessionID: sessionID)
        if discarded {
            payload[Key.discarded] = "true"
            return payload
        }
        guard let summary else { return payload }
        payload[Key.minutes] = String(summary.durationMinutes)
        if let average = summary.averageBPM { payload[Key.averageHR] = String(average) }
        if let max = summary.maxBPM { payload[Key.maxHR] = String(max) }
        if let kcal = summary.activeKcal { payload[Key.activeKcal] = String(Int(kcal.rounded())) }
        if let meters = summary.distanceMeters { payload[Key.distanceMeters] = String(Int(meters.rounded())) }
        if let uuid = summary.hkWorkoutUUID { payload[Key.hkWorkoutUUID] = uuid.uuidString }
        return payload
    }

    /// The workout's session id, nil when absent or blank (older watch builds).
    static func sessionID(in payload: [String: String]) -> String? {
        guard let value = payload[Key.sessionID]?.trimmingCharacters(in: .whitespaces), !value.isEmpty else {
            return nil
        }
        return value
    }
}
