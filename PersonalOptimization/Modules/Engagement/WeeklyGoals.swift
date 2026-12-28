import Foundation
import Observation

/// These optional goals use distinct local days. They have no effect on the
/// daily protocol, reminders, XP or permanent achievement requirements.
enum WeeklyGoal: String, CaseIterable, Identifiable, Sendable {
    case training, water, study, nutrition, japanese, guitar, coursework, music, multiStudy, trainStudy, trainWater

    var id: String { rawValue }

    var title: String {
        switch self {
        case .training: "Finish a workout"
        case .water: "Meet your water goal"
        case .study: "Learn for \(ProtocolRules.learningGoalMinutes) minutes"
        case .nutrition: "Log a meal"
        case .japanese: "Practice Japanese"
        case .guitar: "Play guitar"
        case .coursework: "Study coursework"
        case .music: "Practice music"
        case .multiStudy: "Study two subjects"
        case .trainStudy: "Train and meet your learning goal"
        case .trainWater: "Train and meet your water goal"
        }
    }

    var role: CrewRole {
        switch self {
        case .training: .swordsman
        case .water: .sniper
        case .study, .japanese: .navigator
        case .nutrition: .cook
        case .guitar, .music: .musician
        case .coursework, .multiStudy: .archaeologist
        case .trainStudy: .shipwright
        case .trainWater: .helmsman
        }
    }

    var defaultDays: Int {
        switch self {
        case .water: 4
        case .study, .nutrition, .training: 3
        case .japanese, .guitar, .coursework, .music: 2
        case .multiStudy, .trainStudy, .trainWater: 1
        }
    }
}

/// Preferences only, on this device. A zero hides a goal. Training uses
/// Today's existing weekly target so the two screens always agree.
@Observable @MainActor
final class ProgressPreferences {
    static let shared = ProgressPreferences(defaults: ProcessInfo.processInfo.arguments.contains("--ui-testing") ? nil : .standard)
    private let defaults: UserDefaults?
    private static let planKey = "achievements.weeklyGoals"
    private static let pinKey = "achievements.pin"

    private(set) var days: [String: Int]
    private(set) var pinnedID: String?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        let saved = defaults?.dictionary(forKey: Self.planKey) as? [String: Int] ?? [:]
        if WeeklyGoal.allCases.contains(where: { (saved[$0.rawValue] ?? 0) > 0 }) {
            days = saved
        } else {
            days = [WeeklyGoal.training.rawValue: 1, WeeklyGoal.water.rawValue: WeeklyGoal.water.defaultDays,
                    WeeklyGoal.study.rawValue: WeeklyGoal.study.defaultDays]
        }
        pinnedID = defaults?.string(forKey: Self.pinKey)
    }

    var selected: [WeeklyGoal] { WeeklyGoal.allCases.filter { (days[$0.rawValue] ?? 0) > 0 } }

    func target(_ goal: WeeklyGoal, trainingDays: Int) -> Int {
        let value = goal == .training ? trainingDays : (days[goal.rawValue] ?? goal.defaultDays)
        return WeeklyWorkoutGoal.clamped(value)
    }

    func set(_ goal: WeeklyGoal, days value: Int) {
        guard value > 0 || selected.contains(where: { $0 != goal }) else { return }
        days[goal.rawValue] = min(7, max(0, value))
        defaults?.set(days, forKey: Self.planKey)
    }

    func pin(_ id: String?) {
        pinnedID = id
        defaults?.set(id, forKey: Self.pinKey)
    }
}
