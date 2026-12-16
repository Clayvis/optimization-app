import Foundation

/// Validate the coach's structured exercise plan before any workout is created.
/// Suggested loads remain review information, never completed sets.
///
/// Accepts a single `reps` target (rows saved before the workout-of-the-day
/// pass) or a `repsMin`/`repsMax` range, plus optional `muscleGroup`, `note`,
/// and plan-level `reasons` and `estimatedMinutes`; unknown keys are ignored.
struct SuggestedLiftPlan: Decodable {
    struct Exercise: Decodable {
        let name: String
        let sets: Int
        /// The single rep target, or the bottom of the range.
        let reps: Int
        /// The top of the range; nil for a single target.
        let repsMax: Int?
        let weightLbs: Double?
        let restSec: Int?
        let rir: Int?
        let muscleGroup: MuscleGroup?
        /// Short line from the planner, such as "Progression: +5 lb".
        let note: String?

        private enum CodingKeys: String, CodingKey {
            case name, sets, reps, repsMin, repsMax, weightLbs, restSec, rir, muscleGroup, note
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            sets = try container.decode(Int.self, forKey: .sets)
            let low = try container.decodeIfPresent(Int.self, forKey: .repsMin)
                ?? container.decodeIfPresent(Int.self, forKey: .reps)
            guard let low else {
                throw DecodingError.keyNotFound(CodingKeys.reps, .init(codingPath: container.codingPath,
                                                                       debugDescription: "reps or repsMin"))
            }
            reps = low
            repsMax = try container.decodeIfPresent(Int.self, forKey: .repsMax)
            weightLbs = try container.decodeIfPresent(Double.self, forKey: .weightLbs)
            restSec = try container.decodeIfPresent(Int.self, forKey: .restSec)
            rir = try container.decodeIfPresent(Int.self, forKey: .rir)
            // MARK: try? justified - an unknown or malformed label falls back to classifying the name.
            let label = (try? container.decodeIfPresent(String.self, forKey: .muscleGroup)) ?? nil
            muscleGroup = label.flatMap { MuscleGroup(rawValue: $0.lowercased()) }
            // MARK: try? justified - a malformed note is dropped; the exercise is still valid.
            note = (try? container.decodeIfPresent(String.self, forKey: .note)) ?? nil
        }
    }
    let exercises: [Exercise]
    /// "Why today" lines; empty for older rows.
    let reasons: [String]
    let estimatedMinutes: Int?

    private enum CodingKeys: String, CodingKey { case exercises, reasons, estimatedMinutes }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        exercises = try container.decode([Exercise].self, forKey: .exercises)
        // MARK: try? justified - reasons and minutes are display extras; a malformed value is left out.
        reasons = ((try? container.decodeIfPresent([String].self, forKey: .reasons)) ?? nil) ?? []
        // MARK: try? justified - see reasons above.
        estimatedMinutes = (try? container.decodeIfPresent(Int.self, forKey: .estimatedMinutes)) ?? nil
    }

    static func read(_ prescription: PrescribedWorkout) throws -> SuggestedLiftPlan {
        guard prescription.workoutType == .liftA || prescription.workoutType == .liftB else {
            throw LiftServiceError.invalidPlan
        }
        return try decode(templateJSON: prescription.template)
    }

    /// Decodes and validates a lift template: 1-30 exercises with names,
    /// 1-10 sets, reps 1-40 (a range's top at or above its bottom), loads
    /// 0-10,000 lb, rest 0-3,600 s and RIR 0-10. Throws `invalidPlan`.
    static func decode(templateJSON: String) throws -> SuggestedLiftPlan {
        guard let data = templateJSON.data(using: .utf8) else { throw LiftServiceError.invalidPlan }
        let plan: SuggestedLiftPlan
        do { plan = try JSONDecoder().decode(Self.self, from: data) }
        catch { throw LiftServiceError.invalidPlan }
        guard !plan.exercises.isEmpty, plan.exercises.count <= 30,
              plan.exercises.allSatisfy({ exercise in
                  !exercise.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && (1...10).contains(exercise.sets) && (1...40).contains(exercise.reps)
                      && (exercise.repsMax.map({ (exercise.reps...40).contains($0) }) ?? true)
                      && (exercise.weightLbs.map({ $0.isFinite && (0...10_000).contains($0) }) ?? true)
                      && (exercise.restSec.map({ (0...3_600).contains($0) }) ?? true)
                      && (exercise.rir.map({ (0...10).contains($0) }) ?? true)
              }) else { throw LiftServiceError.invalidPlan }
        return plan
    }

    func template(title: String, rationale: String) -> LiftTemplate {
        LiftTemplate(name: title, focus: rationale, exercises: exercises.enumerated().map { index, exercise in
            LiftTemplateExercise(name: exercise.name, orderIndex: index, targetSets: exercise.sets, targetReps: exercise.reps,
                                 suggestedWeightLbs: exercise.weightLbs, restSeconds: exercise.restSec, targetRIR: exercise.rir,
                                 targetRepsMax: exercise.repsMax.flatMap { $0 > exercise.reps ? $0 : nil },
                                 note: exercise.note)
        })
    }
}

extension SuggestedLiftPlan.Exercise {
    /// "3 × 8-10 · 135 lb" for a preview row: sets, reps (or the range) and
    /// the suggested load when there is one.
    var previewText: String {
        let reps = repsMax.map { $0 > self.reps ? "\(self.reps)-\($0)" : "\(self.reps)" } ?? "\(self.reps)"
        var text = "\(sets) × \(reps)"
        if let weightLbs, weightLbs > 0 { text += " · \(weightLbs.formatted()) lb" }
        return text
    }
}
