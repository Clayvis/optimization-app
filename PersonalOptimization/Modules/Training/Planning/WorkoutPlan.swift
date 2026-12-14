import Foundation

/// A workout of the day before it is saved as a PrescribedWorkout: what the
/// local planner builds and what a coach reply is turned into, so both pass
/// through PrescriptionGuard the same way. Pure value type.
struct WorkoutPlan: Equatable, Sendable {
    /// PrescribedWorkoutType's raw values.
    enum Kind: String, CaseIterable, Sendable {
        case liftA = "lift_a"
        case liftB = "lift_b"
        case basketball
        case swim
        case rest
        case custom

        var isLift: Bool { self == .liftA || self == .liftB }
    }

    /// One planned exercise. `reps` repeats `repsMin` so older app versions,
    /// which read only `reps`, still decode the plan.
    struct Exercise: Codable, Equatable, Sendable {
        var name: String
        var muscleGroup: String?
        var sets: Int
        var reps: Int
        var repsMin: Int
        var repsMax: Int
        var rir: Int?
        var weightLbs: Double?
        var restSec: Int?
        var note: String?

        init(name: String, muscleGroup: MuscleGroup?, sets: Int, repsMin: Int, repsMax: Int, rir: Int?,
             weightLbs: Double?, restSec: Int?, note: String? = nil) {
            self.name = name
            self.muscleGroup = muscleGroup?.rawValue
            self.sets = sets
            self.reps = repsMin
            self.repsMin = repsMin
            self.repsMax = max(repsMin, repsMax)
            self.rir = rir
            self.weightLbs = weightLbs
            self.restSec = restSec
            self.note = note
        }

        private enum CodingKeys: String, CodingKey {
            case name, muscleGroup, sets, reps, repsMin, repsMax, rir, weightLbs, restSec, note
        }

        /// Accepts a single `reps` (older rows) or `repsMin`/`repsMax`.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            sets = try container.decode(Int.self, forKey: .sets)
            let single = try container.decodeIfPresent(Int.self, forKey: .reps)
            let low = try container.decodeIfPresent(Int.self, forKey: .repsMin) ?? single
            guard let low else {
                throw DecodingError.keyNotFound(CodingKeys.reps, .init(codingPath: container.codingPath,
                                                                       debugDescription: "reps or repsMin"))
            }
            reps = low
            repsMin = low
            repsMax = max(low, try container.decodeIfPresent(Int.self, forKey: .repsMax) ?? low)
            rir = try container.decodeIfPresent(Int.self, forKey: .rir)
            weightLbs = try container.decodeIfPresent(Double.self, forKey: .weightLbs)
            restSec = try container.decodeIfPresent(Int.self, forKey: .restSec)
            // MARK: try? justified - a malformed label is dropped, the exercise still counts.
            muscleGroup = (try? container.decodeIfPresent(String.self, forKey: .muscleGroup)) ?? nil
            // MARK: try? justified - a malformed note is dropped, the exercise still counts.
            note = (try? container.decodeIfPresent(String.self, forKey: .note)) ?? nil
        }
    }

    /// What the plan was built for. A suggested plan is rebuilt when today's
    /// recovery verdict, time budget or Achilles limits no longer match.
    /// The Achilles fields are nil without a limit, so plans saved before
    /// they existed still match for everyone without one.
    struct Fingerprint: Codable, Equatable, Sendable {
        var recovery: String
        var minutes: Int
        /// True when the profile lists an Achilles restriction; else nil.
        var achillesRestricted: Bool?
        /// Recent Achilles pain bucket the guard acts on (5 or 7); else nil.
        var achillesPain: Int?

        init(recovery: String, minutes: Int, achillesRestricted: Bool? = nil, achillesPain: Int? = nil) {
            self.recovery = recovery
            self.minutes = minutes
            self.achillesRestricted = achillesRestricted == true ? true : nil
            self.achillesPain = achillesPain
        }

        /// The fingerprint for a planning input: the Achilles pain bucket is
        /// 7 at pain 7 or more, 5 at 5-6, nil below (the guard's thresholds).
        init(recovery: String, minutes: Int, achillesRestricted: Bool, painScore: Int?) {
            let pain = painScore ?? 0
            self.init(recovery: recovery, minutes: minutes, achillesRestricted: achillesRestricted,
                      achillesPain: pain >= 7 ? 7 : pain >= 5 ? 5 : nil)
        }
    }

    /// The JSON stored in `PrescribedWorkout.template`. Every key is
    /// optional; decoding skips keys it cannot read so an older or partial
    /// row still shows what it has. Lifts are validated separately
    /// (SuggestedLiftPlan) before a workout can start.
    struct Template: Codable, Equatable, Sendable {
        var exercises: [Exercise]?
        var activityName: String?
        var intensityZone: String?
        var durationMin: Int?
        var reason: String?
        var reasons: [String]?
        var estimatedMinutes: Int?
        var note: String?
        var source: String?
        var generatedWith: Fingerprint?

        init(exercises: [Exercise]? = nil, activityName: String? = nil, intensityZone: String? = nil,
             durationMin: Int? = nil, reason: String? = nil, reasons: [String]? = nil,
             estimatedMinutes: Int? = nil, note: String? = nil, source: String? = nil,
             generatedWith: Fingerprint? = nil) {
            self.exercises = exercises
            self.activityName = activityName
            self.intensityZone = intensityZone
            self.durationMin = durationMin
            self.reason = reason
            self.reasons = reasons
            self.estimatedMinutes = estimatedMinutes
            self.note = note
            self.source = source
            self.generatedWith = generatedWith
        }

        private enum CodingKeys: String, CodingKey {
            case exercises, activityName, intensityZone, durationMin, reason, reasons, estimatedMinutes, note
            case source, generatedWith
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
                // MARK: try? justified - each key is read on its own; an unreadable key is left out of the view.
                (try? container.decodeIfPresent(type, forKey: key)) ?? nil
            }
            exercises = value([Exercise].self, .exercises)
            activityName = value(String.self, .activityName)
            intensityZone = value(String.self, .intensityZone)
            durationMin = value(Int.self, .durationMin)
            reason = value(String.self, .reason)
            reasons = value([String].self, .reasons)
            estimatedMinutes = value(Int.self, .estimatedMinutes)
            note = value(String.self, .note)
            source = value(String.self, .source)
            generatedWith = value(Fingerprint.self, .generatedWith)
        }

        /// Sorted-key JSON, so the same plan always saves the same text.
        /// Throws only if a value cannot be encoded (it never holds NaN).
        func jsonString() throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(self)
            return String(decoding: data, as: UTF8.self)
        }

        /// The stored template's readable parts; an empty template when the
        /// text is not a JSON object.
        static func read(_ json: String) -> Template {
            guard let data = json.data(using: .utf8) else { return Template() }
            // MARK: try? justified - a row that is not an object shows its title and rationale only.
            return (try? JSONDecoder().decode(Template.self, from: data)) ?? Template()
        }
    }

    var kind: Kind
    var title: String
    var rationale: String
    var template: Template

    init(kind: Kind, title: String, rationale: String, template: Template) {
        self.kind = kind
        self.title = title
        self.rationale = rationale
        self.template = template
    }

    // MARK: - Time

    /// Warm-up included in every lifting estimate.
    static let warmUpSeconds = 180
    /// Average working time of one set.
    static let secondsPerSet = 40
    /// Setup and moving between exercises.
    static let secondsPerExercise = 60
    /// Rest assumed when a plan gives none.
    static let defaultRestSeconds = 90

    /// Seconds one exercise takes: setup plus sets of work and rest.
    static func seconds(for exercise: Exercise) -> Int {
        secondsPerExercise + max(0, exercise.sets) * (secondsPerSet + max(0, exercise.restSec ?? defaultRestSeconds))
    }

    /// Minutes for a lifting session, rounded up; 0 with no exercises.
    static func estimatedMinutes(for exercises: [Exercise]) -> Int {
        guard !exercises.isEmpty else { return 0 }
        let total = exercises.reduce(warmUpSeconds) { $0 + seconds(for: $1) }
        return Int((Double(total) / 60).rounded(.up))
    }

    /// Display minutes: the stored estimate, else the exercises or duration.
    var estimatedMinutes: Int? {
        if let minutes = template.estimatedMinutes, minutes > 0 { return minutes }
        if let exercises = template.exercises, !exercises.isEmpty { return Self.estimatedMinutes(for: exercises) }
        return template.durationMin
    }
}
