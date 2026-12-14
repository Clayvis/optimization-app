import Foundation

/// Muscle groups for rotation, weekly volume and load steps. Exercise names
/// are classified by whole words, never substrings, so "Narrow-grip bench
/// press" is chest work and not a row. Shared by the planners, the history
/// sent to the coach, LiftService's progression and HypertrophyRules.
enum MuscleGroup: String, CaseIterable, Codable, Sendable {
    case quads, hamstrings, glutes, adductors, calves
    case chest, back, shoulders, biceps, triceps, forearms
    case core

    /// Body regions a lifting day is built around.
    enum Region: String, CaseIterable, Sendable {
        case lower, push, pull, core

        /// Plain name for "why today" copy.
        var displayName: String {
            switch self {
            case .lower: return "Legs"
            case .push: return "Chest and shoulders"
            case .pull: return "Back and arms"
            case .core: return "Core"
            }
        }
    }

    var displayName: String {
        switch self {
        case .quads: return "Quads"
        case .hamstrings: return "Hamstrings"
        case .glutes: return "Glutes"
        case .adductors: return "Adductors"
        case .calves: return "Calves"
        case .chest: return "Chest"
        case .back: return "Back"
        case .shoulders: return "Shoulders"
        case .biceps: return "Biceps"
        case .triceps: return "Triceps"
        case .forearms: return "Forearms"
        case .core: return "Core"
        }
    }

    var region: Region {
        switch self {
        case .quads, .hamstrings, .glutes, .adductors, .calves: return .lower
        case .chest, .shoulders, .triceps: return .push
        case .back, .biceps, .forearms: return .pull
        case .core: return .core
        }
    }

    var isLowerBody: Bool { region == .lower }

    /// The InBody focus area this group counts toward ("Thighs", "Calves",
    /// "Forearms"), as HypertrophyFocus names them.
    var focusArea: String? {
        switch self {
        case .quads, .hamstrings, .adductors: return "Thighs"
        case .calves: return "Calves"
        case .forearms: return "Forearms"
        default: return nil
        }
    }

    /// Groups a planner trains for an InBody focus area (case-insensitive).
    static func groups(forFocusArea area: String) -> [MuscleGroup] {
        switch area.lowercased() {
        case "thighs": return [.quads, .hamstrings]
        case "calves": return [.calves]
        case "forearms": return [.forearms]
        default: return []
        }
    }

    /// HypertrophyRules' original labels: "Calves", "Forearms", "Thighs" and
    /// "Pulling" (rows, pull-ups and pulldowns, half a forearm set each).
    var hypertrophyGroup: String? {
        switch self {
        case .calves: return "Calves"
        case .forearms: return "Forearms"
        case .quads, .hamstrings, .adductors: return "Thighs"
        case .back: return "Pulling"
        default: return nil
        }
    }

    // MARK: - Classification

    /// The group an exercise mainly trains, nil when the name matches no
    /// rule. Rules are checked in order; the first phrase found as
    /// consecutive words in the name wins ("Back squat" is quads because leg
    /// rules come before back rules; "Upright row" is shoulders because it
    /// comes before "row").
    static func classify(_ exerciseName: String) -> MuscleGroup? {
        let words = tokens(exerciseName)
        guard !words.isEmpty else { return nil }
        for rule in rules where contains(words, phrase: rule.phrase) {
            return rule.group
        }
        return nil
    }

    /// Lowercased words split on anything that is not a letter, with plurals
    /// folded ("Pull-ups" -> ["pull", "up"], "Calves" -> ["calf"]).
    static func tokens(_ name: String) -> [String] {
        name.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
            .map(singular)
    }

    /// True when `phrase` appears as consecutive words in `words`.
    static func contains(_ words: [String], phrase: [String]) -> Bool {
        guard !phrase.isEmpty, words.count >= phrase.count else { return false }
        for start in 0...(words.count - phrase.count)
        where Array(words[start..<(start + phrase.count)]) == phrase {
            return true
        }
        return false
    }

    private static func singular(_ word: String) -> String {
        switch word {
        case "calves": return "calf"
        case "flies": return "fly"
        default: break
        }
        if word.count > 4, word.hasSuffix("sses") || word.hasSuffix("ches") || word.hasSuffix("shes") {
            return String(word.dropLast(2))
        }
        if word.count >= 3, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") {
            return String(word.dropLast())
        }
        return word
    }

    private struct Rule {
        let phrase: [String]
        let group: MuscleGroup
    }

    private static func rules(_ group: MuscleGroup, _ phrases: [String]) -> [Rule] {
        phrases.map { Rule(phrase: $0.split(separator: " ").map(String.init), group: group) }
    }

    /// Ordered rules. Specific phrases come before broad ones that share a word.
    private static let rules: [Rule] =
        rules(.calves, ["calf", "soleus", "heel raise", "donkey raise"])
        + rules(.forearms, ["hammer curl", "reverse curl", "wrist", "farmer", "dead hang", "heavy hold",
                            "plate pinch", "gripper"])
        + rules(.hamstrings, ["romanian", "rdl", "sldl", "leg curl", "hamstring", "nordic", "good morning",
                              "stiff leg", "deadlift", "back extension", "hyperextension", "glute ham"])
        + rules(.adductors, ["adductor", "adduction", "copenhagen"])
        + rules(.quads, ["squat", "leg press", "leg extension", "lunge", "step up", "stepup", "hack", "quad",
                         "sissy", "wall sit", "pistol"])
        + rules(.glutes, ["hip thrust", "hip extension", "glute", "abductor", "abduction"])
        + rules(.shoulders, ["upright row", "face pull", "reverse fly", "reverse flye", "rear delt",
                             "lateral raise", "side raise", "front raise"])
        + rules(.back, ["row", "pullup", "pull up", "pulldown", "pull down", "chinup", "chin up", "lat",
                        "shrug", "pullover", "rack pull"])
        + rules(.triceps, ["bench dip", "tricep", "pushdown", "push down", "skullcrusher", "skull crusher",
                           "french press", "kickback", "jm press"])
        + rules(.chest, ["bench", "chest", "pec", "fly", "flye", "pushup", "push up", "crossover",
                         "incline press", "incline dumbbell press", "decline"])
        + rules(.shoulders, ["overhead press", "ohp", "shoulder", "military", "push press", "arnold", "delt",
                             "landmine press"])
        + rules(.biceps, ["curl", "bicep", "preacher"])
        + rules(.triceps, ["dip", "extension"])
        + rules(.core, ["plank", "crunch", "situp", "sit up", "ab", "abs", "leg raise", "knee raise", "pallof",
                        "dead bug", "hollow", "russian twist", "rollout", "woodchop", "oblique", "carry"])
}
