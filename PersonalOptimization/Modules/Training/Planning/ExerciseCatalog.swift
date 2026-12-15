import Foundation

/// A small built-in list of gym exercises per muscle group, used when the
/// user's own history has nothing for a group. Pure data. Calf options for
/// an Achilles restriction are seated; nothing here jumps or runs.
enum ExerciseCatalog {
    struct Entry: Equatable, Sendable {
        let name: String
        let group: MuscleGroup
        let repsMin: Int
        let repsMax: Int
        /// Multi-joint lifts get the longer rest.
        let compound: Bool
        /// Fine with an Achilles restriction (seated or no ankle loading).
        let achillesSafe: Bool
    }

    private static func entry(_ name: String, _ group: MuscleGroup, _ repsMin: Int, _ repsMax: Int,
                              compound: Bool, achillesSafe: Bool = true) -> Entry {
        Entry(name: name, group: group, repsMin: repsMin, repsMax: repsMax, compound: compound,
              achillesSafe: achillesSafe)
    }

    /// In order of preference within each group.
    static let entries: [Entry] = [
        entry("Leg press", .quads, 8, 12, compound: true),
        entry("Goblet squat", .quads, 8, 12, compound: true),
        entry("Leg extension", .quads, 10, 15, compound: false),
        entry("Romanian deadlift", .hamstrings, 8, 12, compound: true),
        entry("Seated leg curl", .hamstrings, 10, 15, compound: false),
        entry("Hip thrust", .glutes, 8, 12, compound: true),
        entry("Glute bridge", .glutes, 10, 15, compound: false),
        entry("Standing calf raise", .calves, 10, 15, compound: false, achillesSafe: false),
        entry("Seated calf raise", .calves, 12, 20, compound: false),
        entry("Leg press calf raise", .calves, 12, 15, compound: false),
        entry("Dumbbell bench press", .chest, 8, 12, compound: true),
        entry("Incline dumbbell press", .chest, 8, 12, compound: true),
        entry("Cable fly", .chest, 10, 15, compound: false),
        entry("Lat pulldown", .back, 8, 12, compound: true),
        entry("Seated cable row", .back, 8, 12, compound: true),
        entry("Seated dumbbell shoulder press", .shoulders, 8, 12, compound: true),
        entry("Lateral raise", .shoulders, 12, 15, compound: false),
        entry("Dumbbell curl", .biceps, 10, 15, compound: false),
        entry("Cable pushdown", .triceps, 10, 15, compound: false),
        entry("Overhead cable extension", .triceps, 10, 15, compound: false),
        entry("Hammer curl", .forearms, 10, 15, compound: false),
        entry("Wrist curl", .forearms, 12, 20, compound: false),
        entry("Reverse curl", .forearms, 12, 15, compound: false),
        entry("Cable crunch", .core, 10, 15, compound: false),
        entry("Hanging knee raise", .core, 10, 15, compound: false)
    ]

    /// Entries for a group, Achilles-safe ones only when restricted.
    static func options(for group: MuscleGroup, achillesRestricted: Bool) -> [Entry] {
        entries.filter { $0.group == group && (!achillesRestricted || $0.achillesSafe) }
    }

    /// The catalog entry with this name (case-insensitive), if any.
    static func entry(named name: String) -> Entry? {
        entries.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}
