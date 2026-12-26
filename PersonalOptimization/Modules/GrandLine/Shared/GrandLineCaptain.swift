import Foundation

/// The companion as a pirate captain while the Grand Line skin is on: which
/// sprite animation plays for each companion state, and what it is called.
enum GrandLineCaptain {
    static func slot(for state: CharacterState) -> SpriteSlot {
        switch state {
        case .neutral: return .captainIdle
        case .training: return .captainTraining
        case .proud, .celebrating, .achievement: return .captainVictory
        case .tired, .recovering: return .captainRest
        case .thirsty: return .captainThirsty
        case .fasting: return .captainHungry
        case .urgent: return .captainAlert
        case .disappointed: return .captainDefeated
        case .comeback: return .captainWave
        }
    }

    /// The state's name with the skin on.
    static func name(for state: CharacterState) -> String {
        switch state {
        case .neutral: return String(localized: "Ready to set sail")
        case .thirsty: return String(localized: "Parched")
        case .fasting: return String(localized: "On rations")
        case .urgent: return String(localized: "All hands on deck")
        case .proud: return String(localized: "Bounty rising")
        case .disappointed: return String(localized: "Rough seas")
        case .tired: return String(localized: "Needs a nap")
        case .achievement: return String(localized: "Treasure found")
        case .training: return String(localized: "Haki training")
        case .recovering: return String(localized: "Docked for repairs")
        case .comeback: return String(localized: "Back aboard")
        case .celebrating: return String(localized: "Victory feast")
        }
    }

    /// The name to show now: the captain's with the skin on, else the standard one.
    static func displayName(for state: CharacterState) -> String {
        GrandLineSkin.isActive ? name(for: state) : state.displayName
    }
}
