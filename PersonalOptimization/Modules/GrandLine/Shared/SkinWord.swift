import Foundation

/// Every piece of wording the Grand Line skin changes, with the standard text
/// beside its One Piece version. `text` returns the standard wording whenever
/// the skin is off, so turning it off restores today's app word for word
/// (`SkinWordTests` pins the standard column to the original literals).
enum SkinWord: String, CaseIterable, Sendable {
    // Tabs
    case tabToday, tabFast, tabWater, tabTrain, tabHub
    // Hub (Dojo tab)
    case hubTitle, hubTagline, hubSectionTitle
    case tileLearning, tileLearningSubtitle
    case tileBody, tileBodySubtitle
    case tileNutrition, tileNutritionSubtitle
    case tileJourney, tileJourneySubtitle
    case tileBiomarkers, tileBiomarkersSubtitle
    case tileAchievements, tileAchievementsSubtitle
    case tileSettings, tileSettingsSubtitle
    // Today
    case todayProtocol, oneMoreToClose, protocolStreakCaption, protectToday
    case progressTitle, progressMove, progressHydration, progressLearning
    // Screen titles
    case screenFasting, screenHydration, screenTraining, screenLearning
    case screenJourney, screenAchievements, screenLabs, screenBody
    // Companion
    case companionDefaultReason, companionTravelReason
    // Watch
    case watchGoalsToday

    /// The wording to show now.
    var text: String { GrandLineSkin.isActive ? pirate : standard }

    var standard: String {
        switch self {
        case .tabToday: return String(localized: "Today")
        case .tabFast: return String(localized: "Fast")
        case .tabWater: return String(localized: "Water")
        case .tabTrain: return String(localized: "Train")
        case .tabHub: return String(localized: "Dojo")
        case .hubTitle: return String(localized: "The Dojo")
        case .hubTagline: return String(localized: "Sharpen the whole system")
        case .hubSectionTitle: return String(localized: "Practice halls")
        case .tileLearning: return String(localized: "Learning")
        case .tileLearningSubtitle: return String(localized: "Language, guitar, music")
        case .tileBody: return String(localized: "InBody Coach")
        case .tileBodySubtitle: return String(localized: "Muscle, hydration, training focus")
        case .tileNutrition: return String(localized: "Nutrition")
        case .tileNutritionSubtitle: return String(localized: "Meals, macros, targets")
        case .tileJourney: return String(localized: "Journey")
        case .tileJourneySubtitle: return String(localized: "Trends, streaks, progress")
        case .tileBiomarkers: return String(localized: "Biomarkers")
        case .tileBiomarkersSubtitle: return String(localized: "Labs and health signals")
        case .tileAchievements: return String(localized: "Achievements")
        case .tileAchievementsSubtitle: return String(localized: "Earned wins and milestones")
        case .tileSettings: return String(localized: "Settings")
        case .tileSettingsSubtitle: return String(localized: "Profile, body, devices")
        case .todayProtocol: return String(localized: "Today's Protocol")
        case .oneMoreToClose: return String(localized: "One more to close:")
        case .protocolStreakCaption: return String(localized: "day protocol streak")
        case .protectToday: return String(localized: "Protect today")
        case .progressTitle: return String(localized: "TODAY'S PROGRESS")
        case .progressMove: return String(localized: "Move")
        case .progressHydration: return String(localized: "Hydration")
        case .progressLearning: return String(localized: "Learning")
        case .screenFasting: return String(localized: "Fasting")
        case .screenHydration: return String(localized: "Hydration")
        case .screenTraining: return String(localized: "Training")
        case .screenLearning: return String(localized: "Learning")
        case .screenJourney: return String(localized: "Journey")
        case .screenAchievements: return String(localized: "Achievements")
        case .screenLabs: return String(localized: "Labs")
        case .screenBody: return String(localized: "InBody Coach")
        case .companionDefaultReason: return String(localized: "One small win at a time. I'm here with you.")
        case .companionTravelReason: return String(localized: "Away from your routine. Your progress stays with you.")
        case .watchGoalsToday: return String(localized: "goals today")
        }
    }

    var pirate: String {
        switch self {
        case .tabToday: return String(localized: "Voyage")
        case .tabFast: return String(localized: "Rations")
        case .tabWater: return String(localized: "Barrels")
        case .tabTrain: return String(localized: "Haki")
        case .tabHub: return String(localized: "Ship")
        case .hubTitle: return String(localized: "The Ship")
        case .hubTagline: return String(localized: "Become King of the Pirates")
        case .hubSectionTitle: return String(localized: "Crew quarters")
        case .tileLearning: return String(localized: "Navigator's Charts")
        case .tileLearningSubtitle: return String(localized: "Observation Haki: language, guitar, music")
        case .tileBody: return String(localized: "Ship's Doctor")
        case .tileBodySubtitle: return String(localized: "Muscle, hydration, training focus")
        case .tileNutrition: return String(localized: "The Galley")
        case .tileNutritionSubtitle: return String(localized: "The cook's meals, macros, targets")
        case .tileJourney: return String(localized: "Log Pose")
        case .tileJourneySubtitle: return String(localized: "Trends, streaks, the course so far")
        case .tileBiomarkers: return String(localized: "Doctor's Lab")
        case .tileBiomarkersSubtitle: return String(localized: "Labs and health signals")
        case .tileAchievements: return String(localized: "Bounties")
        case .tileAchievementsSubtitle: return String(localized: "Weekly crew goals and achievements")
        case .tileSettings: return String(localized: "Captain's Quarters")
        case .tileSettingsSubtitle: return String(localized: "Settings, profile, devices")
        case .todayProtocol: return String(localized: "Today's Voyage")
        case .oneMoreToClose: return String(localized: "One more to make port:")
        case .protocolStreakCaption: return String(localized: "days at sea")
        case .protectToday: return String(localized: "Drop anchor")
        case .progressTitle: return String(localized: "HAKI TRAINING")
        case .progressMove: return String(localized: "Armament Haki")
        case .progressHydration: return String(localized: "Water barrels")
        case .progressLearning: return String(localized: "Observation Haki")
        case .screenFasting: return String(localized: "Rations")
        case .screenHydration: return String(localized: "Water Barrels")
        case .screenTraining: return String(localized: "Haki Training")
        case .screenLearning: return String(localized: "Navigator's Charts")
        case .screenJourney: return String(localized: "Log Pose")
        case .screenAchievements: return String(localized: "Bounties")
        case .screenLabs: return String(localized: "Doctor's Lab")
        case .screenBody: return String(localized: "Ship's Doctor")
        case .companionDefaultReason: return String(localized: "Set sail. One island at a time, Captain.")
        case .companionTravelReason: return String(localized: "Off course for now. Your bounty stays yours.")
        case .watchGoalsToday: return String(localized: "voyage goals")
        }
    }
}
