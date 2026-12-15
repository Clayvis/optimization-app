import Foundation

/// Order of the watch's Train page: today's plan (a lift the coach prescribed
/// for today) first, then New workout, up to three Repeat rows, Basketball,
/// Swim and the user's activity templates. There are no fixed lift templates
/// ("Lift A", "My Workout"): the phone retired them.
///
/// Foundation only, so the order is testable without SwiftData or a watch.
enum WatchTrainMenu {
    static let repeatLimit = 3

    /// `PrescribedWorkoutType` raw values that are lifts.
    static let liftTypeRawValues: Set<String> = ["lift_a", "lift_b"]
    /// `PrescribedWorkoutStatus` raw values still worth offering.
    static let openStatusRawValues: Set<String> = ["suggested", "modified", "accepted"]

    /// A PrescribedWorkout reduced to what the menu needs.
    struct Plan: Sendable, Equatable {
        let id: String
        let forDate: Date
        let generatedAt: Date
        let workoutTypeRaw: String
        let statusRaw: String
        let title: String
    }

    /// A finished lift that can be repeated.
    struct RecentLift: Sendable, Equatable {
        let id: String
        let title: String
        let exerciseCount: Int
    }

    /// A custom activity template.
    struct Activity: Sendable, Equatable {
        let id: String
        let name: String
        let systemImageName: String
        let archived: Bool
    }

    enum Row: Sendable, Equatable, Identifiable {
        case todaysPlan(Plan)
        case newWorkout
        case repeatLift(RecentLift)
        case basketball
        case swim
        case activity(Activity)

        var id: String {
            switch self {
            case .todaysPlan(let plan): return "plan-\(plan.id)"
            case .newWorkout: return "new"
            case .repeatLift(let lift): return "repeat-\(lift.id)"
            case .basketball: return "basketball"
            case .swim: return "swim"
            case .activity(let activity): return "activity-\(activity.id)"
            }
        }
    }

    /// Today's lift plan: prescribed for the same calendar day as `now`, a
    /// lift, not skipped or completed. The newest one wins.
    static func todaysLiftPlan(_ plans: [Plan], now: Date, calendar: Calendar) -> Plan? {
        plans
            .filter { calendar.isDate($0.forDate, inSameDayAs: now)
                && liftTypeRawValues.contains($0.workoutTypeRaw)
                && openStatusRawValues.contains($0.statusRaw) }
            .max { lhs, rhs in
                lhs.generatedAt != rhs.generatedAt ? lhs.generatedAt < rhs.generatedAt : lhs.id < rhs.id
            }
    }

    /// The page in order. Repeat rows keep the given order (newest first) and
    /// skip workouts with no exercises; archived activities are left out.
    static func rows(todaysPlan: Plan?, recent: [RecentLift], activities: [Activity]) -> [Row] {
        var rows: [Row] = []
        if let todaysPlan { rows.append(.todaysPlan(todaysPlan)) }
        rows.append(.newWorkout)
        rows += recent.filter { $0.exerciseCount > 0 }.prefix(repeatLimit).map { Row.repeatLift($0) }
        rows += [.basketball, .swim]
        rows += activities.filter { !$0.archived }.map { Row.activity($0) }
        return rows
    }
}
