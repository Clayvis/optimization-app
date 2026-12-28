import Foundation
import SwiftData

@Model
final class UserProfile {
    var name: String = ""
    var dob: Date = Date.distantPast
    /// "female", "male" or "unspecified" (prefer not to say). Profiles from
    /// before the choice existed keep whatever they stored.
    var sex: String = "unspecified"
    // Neutral starting values for a profile nobody has filled in yet; quick
    // setup replaces both with the person's own measurements.
    var heightInches: Double = 67
    var weightLbs: Double = 160
    /// Informational only: day math follows the device (UserCalendar).
    var timezone: String = TimeZone.current.identifier
    var fastWindowStartHour: Int = 22
    var fastWindowEndHour: Int = 10
    var bottleSizeOz: Double = 32
    var anthropicModel: String = "claude-sonnet-4-6"
    // Deprecated, kept for schema: the rollout phase picker is gone and nothing
    // reads this outside JSON export and import. Do not remove (CloudKit).
    var rolloutPhase: Int = 1
    var notificationBundling: Bool = false
    var mascotEnabled: Bool = true
    var reducedMotion: Bool = false
    var sickDayActiveUntil: Date?
    var travelModeActiveUntil: Date?
    var motivationStyle: String = "balanced"
    var customStylePrompt: String?
    var achillesCheckInEnabled: Bool = false
    var aiQuotesEnabled: Bool = false
    var onboardingCompleted: Bool = false
    var hydrationQuickPicksOzCSV: String = "4,8,12,16,20,24,32"

    // M3.7 additions (Block 3 + Block 4) — additive with defaults.
    var mascotVariant: String = "ninja_male"          // Stored legacy default. See dojoCompanion.
    var primaryGoal: String?                          // free-text user-stated goal
    var secondaryGoalsCSV: String = ""                // comma-separated secondary goals
    var equipmentAccess: String = "bodyweight"        // "gym" | "home_full" | "home_minimal" | "bodyweight" | "outdoor"
    var weeklyTrainingTargetSessions: Int = 3
    var restrictionsCSV: String = ""                  // injuries / dietary / time, comma-separated

    // V1 opportunities pass — Partner Mode scaffold (Opp 1).
    /// 6-character pairing code the user can share with their partner.
    /// Generated on demand. Expires 24h after creation. The CloudKit shared
    /// zone for partner data is wired up post-paid-developer; v1 ships UI +
    /// pairing state so users can opt in cleanly when it lands.
    var partnerPairingCode: String?
    var partnerPairingCodeExpiresAt: Date?
    /// Apple ID record name of the linked partner (set after a successful
    /// pair). Read by partner-mode views; nil = not paired.
    var partnerRecordID: String?
    var partnerLinkedAt: Date?
    var partnerOptedIntoSharing: Bool = true          // user can revoke per-domain in Settings later

    // V1 opportunities pass — Recovery + lapse scaffolding (Opps 3, 4).
    /// Last user-acknowledged "I feel fine, give me the regular workout"
    /// override against the RecoveryGate. Used so the gate can tell the user
    /// when overrides are repeated.
    var lastRecoveryOverrideAt: Date?
    var recoveryOverrideCountThisMonth: Int = 0

    // M4.1 — AI schedule generation. anchorEventsCSV holds user-declared
    // trigger labels (after_kid_dropoff, after_coffee, after_dinner) the AI
    // can ride blocks along. lastGeneratedAt powers the Settings cooldown
    // and the "Last generated" surface.
    var anchorEventsCSV: String = ""
    var lastGeneratedAt: Date?

    // M4.2 — Persist the user's most recent ScheduleIntake JSON so the form
    // hydrates next time they open it (instead of losing all their typing on
    // dismiss). Stored as a JSON string for forward compat — the intake
    // shape may grow.
    var lastIntakeJSON: String?

    // M4.2 — "What are you optimizing?" CSV of OptimizationFocus raw values
    // plus custom labels prefixed "custom:". Fed into both ScheduleAIService
    // and CoachService prompts so generations + suggestions respect them.
    var optimizationFocusesCSV: String = ""
    /// Last time the routine "anything new you're sharpening?" Coach card
    /// fired. Used by the 30-day cadence gate in TodayView.
    var lastFocusPromptAt: Date?

    // Pre-TestFlight P0/P1 pass — single-source-of-truth knobs and resilience.
    /// Deprecated, kept for schema: day math always follows the device time
    /// zone (UserCalendar), so nothing reads this outside JSON export and
    /// import. Do not remove (CloudKit).
    var travelModeFollowsDevice: Bool = false
    /// Hydration / notification quiet hours start (HH:mm, user-tz).
    var sleepWindowStartHHMM: String = "22:00"
    /// Hydration / notification quiet hours end (HH:mm, user-tz).
    var sleepWindowEndHHMM: String = "07:00"
    /// Daily AI token budget. 0 disables Claude calls entirely (local-only).
    var dailyTokenBudget: Int = 50_000
    /// True when the user opts in to syncing the Anthropic key across their
    /// Apple devices via iCloud Keychain. M4.2 set this to true by default
    /// via a forced migration; users can opt out by flipping this to false
    /// in Settings (the key is re-written with `ThisDeviceOnly` posture).
    var apiKeyICloudSync: Bool = true
    /// Free-form metadata blob for additive, non-queried fields. Lets future
    /// milestones evolve UserProfile without bumping the SwiftData schema.
    /// See AppSchema.swift for the rule.
    var metadataBlob: Data?

    // M5 schedule re-haul anchors (V11). Templates resolve their time slots
    // against these anchors instead of carrying hardcoded wall-clock times,
    // so a "Balanced" template no longer assumes 18:00 lifts. Defaults are
    // safe starting points; the onboarding "Time anchors" step writes the
    // user's actual values before any template is applied.
    var wakeHHMM: String = "06:00"
    var bedtimeHHMM: String = "22:00"
    /// School-run anchors. An empty string means no school run; templates
    /// then place nothing around drop-off or pickup.
    var kidDropoffHHMM: String = ""
    var kidPickupHHMM: String = ""
    var trainingWindowStartHHMM: String = "06:00"
    var trainingWindowEndHHMM: String = "21:00"
    /// Raw value of TimeOfDayPreference. Use `preferredTrainingTimeOfDay`
    /// for typed access.
    var preferredTrainingTimeOfDayRaw: String = "evening"
    var learningWindowStartHHMM: String = "19:00"
    var learningWindowEndHHMM: String = "21:00"

    var preferredTrainingTimeOfDay: TimeOfDayPreference {
        get { TimeOfDayPreference(rawValue: preferredTrainingTimeOfDayRaw) ?? .evening }
        set { preferredTrainingTimeOfDayRaw = newValue.rawValue }
    }

    /// Parsed view of `anchorEventsCSV`. Empty CSV → empty array.
    /// Trims whitespace, drops empty tokens.
    var anchorEvents: [String] {
        anchorEventsCSV
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    init(name: String = "", dob: Date = .distantPast, sex: String = "unspecified") {
        self.name = name
        self.dob = dob
        self.sex = sex
    }

    /// Metadata helpers - same contract as DailyLog's: every `try?` below is a
    /// best-effort JSON round-trip against the additive Data blob. nil means
    /// the blob is missing or corrupt; the caller treats nil as "no value".
    func metadata<T: Decodable>(_ key: String, as type: T.Type) -> T? {
        // MARK: try? justified - corrupt blob means "no value"; see helper note.
        guard let blob = metadataBlob,
              let dict = try? JSONSerialization.jsonObject(with: blob) as? [String: Any], // MARK: try? justified - see prior line.
              let raw = dict[key] else { return nil }
        // MARK: try? justified - see helper note.
        guard let data = try? JSONSerialization.data(withJSONObject: raw, options: [.fragmentsAllowed]) else { return nil }
        // MARK: try? justified - see helper note.
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func setMetadata<T: Encodable>(_ key: String, value: T?) {
        var dict: [String: Any] = [:]
        // MARK: try? justified - see helper note on `metadata(_:as:)`.
        if let blob = metadataBlob,
           let existing = try? JSONSerialization.jsonObject(with: blob) as? [String: Any] { // MARK: try? justified - see prior line.
            dict = existing
        }
        if let value {
            // MARK: try? justified - see helper note on `metadata(_:as:)`.
            guard let data = try? JSONEncoder().encode(value),
                  let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return } // MARK: try? justified - see prior line.
            dict[key] = any
        } else {
            dict.removeValue(forKey: key)
        }
        // MARK: try? justified - see helper note on `metadata(_:as:)`.
        metadataBlob = try? JSONSerialization.data(withJSONObject: dict)
    }
}

extension UserProfile {
    /// Older profiles used the same value for the default and the male ninja.
    /// Give that default the new art without rewriting stored profiles. A
    /// deliberate selection in the picker or setup always wins from then on.
    var dojoCompanion: String {
        get {
            if mascotVariant == "ninja_male", metadata("mascot.explicitNinja", as: Bool.self) != true {
                return "kohaku"
            }
            return mascotVariant
        }
        set {
            mascotVariant = newValue
            if newValue == "ninja_male" { setMetadata("mascot.explicitNinja", value: true) }
        }
    }

    static let measurementSystemKey = "profile.measurementSystem"

    /// True when the person chose centimetres, kilograms and millilitres.
    /// Profiles from before the choice existed read as imperial. Storage
    /// stays in inches, pounds and ounces; screens convert at the edges.
    var usesMetric: Bool {
        get { metadata(Self.measurementSystemKey, as: String.self) == "metric" }
        set { setMetadata(Self.measurementSystemKey, value: newValue ? "metric" : "imperial") }
    }

    /// True when the profile has a school run (both anchors set).
    var hasSchoolRun: Bool {
        !kidDropoffHHMM.trimmingCharacters(in: .whitespaces).isEmpty
            && !kidPickupHHMM.trimmingCharacters(in: .whitespaces).isEmpty
    }
}
