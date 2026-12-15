import Foundation

/// What Today's hero and the plan card show for a saved plan: title, kind,
/// minutes, up to three "why today" lines, the fallback note and, for
/// sessions that are not lifts, the activity, duration and intensity. Pure;
/// reads older rows (no reasons, no minutes) too.
struct WorkoutPlanSummary: Equatable, Sendable {
    let title: String
    let kindLabel: String
    let minutes: Int?
    let reasons: [String]
    let note: String?
    let isRest: Bool
    let isLift: Bool
    /// Built on the phone without the coach ("local-rules").
    let isLocal: Bool
    /// The custom activity to start, for custom plans.
    let activityName: String?
    /// Activity, duration and intensity lines for non-lift plans.
    let details: [String]

    static let maxReasons = 3

    init(workoutTypeRaw: String, title: String, rationale: String, template: String, modelUsed: String) {
        let kind = WorkoutPlan.Kind(rawValue: workoutTypeRaw) ?? .rest
        let parsed = WorkoutPlan.Template.read(template)
        let plan = WorkoutPlan(kind: kind, title: title, rationale: rationale, template: parsed)
        let label: String
        switch kind {
        case .liftA, .liftB: label = "Strength"
        case .basketball: label = "Basketball"
        case .swim: label = "Swim"
        case .rest: label = "Rest"
        case .custom: label = parsed.activityName ?? "Activity"
        }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = trimmedTitle.isEmpty ? label : trimmedTitle
        kindLabel = label
        minutes = kind == .rest ? nil : plan.estimatedMinutes
        var lines = (parsed.reasons ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if lines.isEmpty, let reason = parsed.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
            lines = [reason]
        }
        if lines.isEmpty, let sentence = Self.firstSentence(rationale) { lines = [sentence] }
        reasons = Array(lines.prefix(Self.maxReasons))
        note = parsed.note
        isRest = kind == .rest
        isLift = kind.isLift
        isLocal = modelUsed == LocalWorkoutPlanner.source
        activityName = kind == .custom ? parsed.activityName : nil
        var details: [String] = []
        if !kind.isLift, kind != .rest {
            if let name = parsed.activityName, kind == .custom { details.append(name) }
            if let duration = parsed.durationMin { details.append("\(duration) min") }
            if let zone = parsed.intensityZone { details.append(Self.zoneText(zone)) }
        }
        self.details = details
    }

    /// "Easy, zone 1-2", "Steady, zone 2-3", "Hard, zone 3-4"; other text as given.
    static func zoneText(_ zone: String) -> String {
        let digits = zone.compactMap { $0.wholeNumberValue }
        guard let low = digits.min(), let high = digits.max() else { return zone }
        let effort = high <= 2 ? "Easy" : high <= 3 ? "Steady" : "Hard"
        return low == high ? "\(effort), zone \(low)" : "\(effort), zone \(low)-\(high)"
    }

    /// The rationale's first sentence, for rows saved before reasons existed.
    static func firstSentence(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let end = trimmed.firstIndex(where: { $0 == "." || $0 == "!" || $0 == "?" }) {
            return String(trimmed[..<end])
        }
        return trimmed
    }
}
