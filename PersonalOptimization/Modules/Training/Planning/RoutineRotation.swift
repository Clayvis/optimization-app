import Foundation

/// Picks the recent workout to do next: the routine whose muscle groups
/// were trained longest ago. Pure; Train's "Next in rotation" tile uses it.
enum RoutineRotation {
    /// A finished workout: when it was and the exercises it had.
    struct Routine: Equatable, Sendable {
        var date: Date
        var exerciseNames: [String]

        init(date: Date, exerciseNames: [String]) {
            self.date = date
            self.exerciseNames = exerciseNames
        }

        var groups: Set<MuscleGroup> { Set(exerciseNames.compactMap(MuscleGroup.classify)) }

        /// The groups that stand for the routine: its groups without the
        /// accessory work many routines share (core, forearms, calves),
        /// unless the routine has nothing else.
        var mainGroups: Set<MuscleGroup> {
            let all = groups
            let main = all.subtracting(RoutineRotation.accessoryGroups)
            return main.isEmpty ? all : main
        }
    }

    /// Groups trained alongside many routines (a plank on push and pull
    /// days); one of them trained yesterday says little about the routine.
    static let accessoryGroups: Set<MuscleGroup> = [.core, .forearms, .calves]

    /// The most recent date each group was trained, from any of `sessions`.
    static func lastTrained(_ sessions: [Routine]) -> [MuscleGroup: Date] {
        var result: [MuscleGroup: Date] = [:]
        for session in sessions {
            for group in session.groups where (result[group] ?? .distantPast) < session.date {
                result[group] = session.date
            }
        }
        return result
    }

    /// Index into `routines` of the one to do next, nil when empty. A
    /// routine's freshness is the latest time any of its main groups was
    /// trained (`mainGroups`; its own date when no group is recognized); the
    /// stalest wins, then the older routine, then the earlier index.
    static func nextIndex(routines: [Routine], lastTrained: [MuscleGroup: Date]) -> Int? {
        var best: (index: Int, freshness: Date, date: Date)?
        for (index, routine) in routines.enumerated() {
            let freshness = max(routine.date, routine.mainGroups.compactMap { lastTrained[$0] }.max() ?? routine.date)
            if let current = best,
               current.freshness < freshness || (current.freshness == freshness && current.date <= routine.date) {
                continue
            }
            best = (index, freshness, routine.date)
        }
        return best?.index
    }
}
