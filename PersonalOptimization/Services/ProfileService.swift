import Foundation
import SwiftData
import os

@MainActor
enum ProfileService {

    /// Returns the single canonical UserProfile, creating one if none exists.
    /// Single-user app: if multiple profiles exist (rare, from an old sync edge case), returns the first.
    static func currentOrCreate(modelContext: ModelContext) -> UserProfile {
        let fetched = modelContext.fetchOrEmpty(FetchDescriptor<UserProfile>())
        if let existing = fetched.first {
            return existing
        }
        let new = UserProfile()
        // The stored default is an earlier model, kept for profiles that
        // already hold it; a new profile starts on the current one.
        new.anthropicModel = ClaudeModel.standard.rawValue
        modelContext.insert(new)
        do {
            try modelContext.save()
        } catch {
            Logger.persistence.error("Failed to save new UserProfile: \(error.localizedDescription, privacy: .public)")
        }
        return new
    }
}

/// First-launch values stay in a draft until a valid, complete save. Height
/// and weight start empty so nobody inherits another person's measurements.
/// Input is forgiving: an empty inches field means 0, feet may carry a
/// decimal ("5.5" is 5 ft 6 in), either "." or "," works as the decimal mark,
/// and a height in metres ("1.65") reads as centimetres.
struct QuickProfileDraft {
    var name = ""
    var usesMetric = false
    var heightMajor = ""
    var heightMinor = ""
    var weight = ""
    /// "female", "male" or "unspecified" (prefer not to say, the default).
    var sex = QuickProfileDraft.unspecifiedSex
    /// Optional. Nil keeps the profile's unset sentinel (`Date.distantPast`).
    var dateOfBirth: Date?
    var goal = "Build a consistent routine"
    var weeklyWorkouts = 3
    var dailyMinutes = 10
    var equipment = "bodyweight"
    var mascotVariant = "kohaku"

    static let unspecifiedSex = "unspecified"
    static let sexOptions = ["female", "male", unspecifiedSex]
    /// The goals setup offers. The stored text is the choice's own wording.
    static let goalOptions: [(id: String, title: String)] = [
        ("Build a consistent routine", String(localized: "Build consistency")),
        ("Get stronger", String(localized: "Get stronger")),
        ("Improve endurance", String(localized: "Improve endurance")),
        ("Move more", String(localized: "Move more")),
        ("Feel more energized", String(localized: "Feel more energized"))
    ]
    /// The session lengths setup offers.
    static let minuteOptions = [5, 10, 20]
    static let equipmentOptions = ["gym", "home_full", "home_minimal", "bodyweight", "outdoor"]
    static let mascotOptions = ["kohaku", "ninja_male", "ninja_female"]
    /// Accepted body ranges (inches, pounds). Wide on purpose: the check
    /// only catches typos such as centimetres typed into the feet field.
    static let heightRangeInches: ClosedRange<Double> = 24...108
    static let weightRangeLbs: ClosedRange<Double> = 40...900

    var heightInches: Double? {
        guard let major = Self.number(heightMajor), major > 0 else { return nil }
        if usesMetric {
            // "1.65" is metres; anything from 3 up is centimetres.
            let centimetres = major < 3 ? major * 100 : major
            return centimetres / 2.54
        }
        let minor: Double
        if heightMinor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            minor = 0
        } else {
            guard let parsed = Self.number(heightMinor), parsed >= 0, parsed < 12 else { return nil }
            minor = parsed
        }
        // A feet value above 9 is a total in inches ("64"), not feet.
        if major > 9 { return minor == 0 ? major : nil }
        return major * 12 + minor
    }

    var weightLbs: Double? {
        Self.number(weight).map { usesMetric ? $0 * 2.2046226218 : $0 }
    }

    /// The first problem with the body fields, or nil when both are usable.
    var bodyIssue: QuickProfileError? {
        guard let heightInches, heightInches.isFinite, Self.heightRangeInches.contains(heightInches) else {
            return .invalidHeight(metric: usesMetric)
        }
        guard let weightLbs, weightLbs.isFinite, Self.weightRangeLbs.contains(weightLbs) else {
            return .invalidWeight(metric: usesMetric)
        }
        return nil
    }

    func validateBody() throws {
        if let bodyIssue { throw bodyIssue }
    }

    mutating func changeUnits(toMetric: Bool) {
        guard usesMetric != toMetric else { return }
        let inches = heightInches
        let pounds = weightLbs
        usesMetric = toMetric
        if let inches, inches.isFinite, Self.heightRangeInches.contains(inches) {
            // Round the total before splitting feet and inches, so a value
            // near the next foot cannot become an invalid "5 feet, 12 inches".
            let roundedInches = (inches * 100).rounded() / 100
            heightMajor = Self.format(toMetric ? inches * 2.54 : floor(roundedInches / 12))
            heightMinor = toMetric ? "" : Self.format(roundedInches.truncatingRemainder(dividingBy: 12))
        } else {
            heightMajor = ""
            heightMinor = ""
        }
        if let pounds, pounds.isFinite, Self.weightRangeLbs.contains(pounds) {
            weight = Self.format(toMetric ? pounds / 2.2046226218 : pounds)
        } else {
            weight = ""
        }
    }

    /// Parses a typed number with either decimal mark. Rejects grouping,
    /// stray text and non-finite values.
    static func number(_ text: String) -> Double? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let decimal = Locale.current.decimalSeparator ?? "."
        trimmed = trimmed.replacingOccurrences(of: decimal, with: ".")
        if !trimmed.contains(".") { trimmed = trimmed.replacingOccurrences(of: ",", with: ".") }
        guard let value = Double(trimmed), value.isFinite else { return nil }
        return value
    }

    private static func format(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }
}

enum QuickProfileError: LocalizedError, Equatable {
    case invalidHeight(metric: Bool)
    case invalidWeight(metric: Bool)
    case invalidGoal

    var errorDescription: String? {
        switch self {
        case .invalidHeight(metric: true):
            return String(localized: "Enter your height in centimeters, for example 165.")
        case .invalidHeight(metric: false):
            return String(localized: "Enter your height in feet and inches, for example 5 and 6. Leave inches empty for 0.")
        case .invalidWeight(metric: true):
            return String(localized: "Enter your weight in kilograms, for example 65.")
        case .invalidWeight(metric: false):
            return String(localized: "Enter your weight in pounds, for example 145.")
        case .invalidGoal:
            return String(localized: "Choose a goal and a weekly plan before starting.")
        }
    }
}

extension ProfileService {
    /// Saves the quick profile atomically. Validation and store errors are
    /// thrown to onboarding; failure cannot mark the profile complete.
    /// Repeated completion never overwrites an already configured profile.
    static func completeQuickSetup(_ draft: QuickProfileDraft, profile: UserProfile,
                                   modelContext: ModelContext, defaults: UserDefaults = .standard) throws {
        guard !profile.onboardingCompleted else { return }
        try draft.validateBody()
        let goal = draft.goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.isEmpty, (1...7).contains(draft.weeklyWorkouts),
              QuickProfileDraft.minuteOptions.contains(draft.dailyMinutes),
              QuickProfileDraft.equipmentOptions.contains(draft.equipment),
              QuickProfileDraft.mascotOptions.contains(draft.mascotVariant),
              QuickProfileDraft.sexOptions.contains(draft.sex),
              let height = draft.heightInches, let weight = draft.weightLbs else {
            throw QuickProfileError.invalidGoal
        }
        try modelContext.transaction {
            profile.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.heightInches = height
            profile.weightLbs = weight
            profile.sex = draft.sex
            if let dob = draft.dateOfBirth { profile.dob = dob }
            profile.primaryGoal = goal
            profile.weeklyTrainingTargetSessions = draft.weeklyWorkouts
            profile.equipmentAccess = draft.equipment
            profile.dojoCompanion = draft.mascotVariant
            profile.mascotEnabled = true
            profile.timezone = TimeZone.current.identifier
            profile.setMetadata("quickProfile.completed", value: true)
            profile.setMetadata("dailyWorkout.goalMinutes", value: draft.dailyMinutes)
            profile.setMetadata("dailyWorkout.weeklyGoal", value: draft.weeklyWorkouts)
            profile.usesMetric = draft.usesMetric
            // Water follows body weight for everyone set up here; the bundled
            // weekday table stays with profiles from before quick setup.
            profile.setMetadata(HydrationGoal.modeKey, value: HydrationGoal.bodyWeightMode)
            profile.onboardingCompleted = true
            try modelContext.save()
        }
        defaults.set(draft.dailyMinutes, forKey: "dailyWorkout.goalMinutes")
        defaults.set(draft.weeklyWorkouts, forKey: "dailyWorkout.weeklyGoal")
    }

    /// Saves a second run of setup (Settings > Run setup again) over a
    /// profile that is already set up. `baseline` is the draft as it was
    /// filled from the profile: an answer that still equals it is not
    /// written, so nothing changes that the person did not change, and a
    /// stored value setup does not offer (a goal typed in Settings, a longer
    /// session) survives. Nothing else on the profile is touched: the water
    /// goal mode, the companion switch and the time zone keep their values,
    /// and no record is removed.
    static func updateFromSetup(_ draft: QuickProfileDraft, baseline: QuickProfileDraft, profile: UserProfile,
                                modelContext: ModelContext, defaults: UserDefaults = .standard) throws {
        try draft.validateBody()
        let goal = draft.goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.isEmpty, (1...7).contains(draft.weeklyWorkouts),
              QuickProfileDraft.minuteChoices(keeping: baseline.dailyMinutes).contains(draft.dailyMinutes),
              draft.equipment == baseline.equipment || QuickProfileDraft.equipmentOptions.contains(draft.equipment),
              draft.mascotVariant == baseline.mascotVariant
                || QuickProfileDraft.mascotOptions.contains(draft.mascotVariant),
              draft.sex == baseline.sex || QuickProfileDraft.sexOptions.contains(draft.sex),
              let height = draft.heightInches, let weight = draft.weightLbs else {
            throw QuickProfileError.invalidGoal
        }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try modelContext.transaction {
            if draft.name != baseline.name { profile.name = name }
            // The fields show two decimals, so a value that only differs by
            // that rounding (or by a unit switch and back) was not edited.
            if abs(height - profile.heightInches) > 0.02 { profile.heightInches = height }
            if abs(weight - profile.weightLbs) > 0.05 { profile.weightLbs = weight }
            if draft.sex != baseline.sex { profile.sex = draft.sex }
            // Turning the date of birth off is the person removing it.
            if draft.dateOfBirth != baseline.dateOfBirth { profile.dob = draft.dateOfBirth ?? .distantPast }
            if draft.goal != baseline.goal { profile.primaryGoal = goal }
            if draft.weeklyWorkouts != baseline.weeklyWorkouts {
                profile.weeklyTrainingTargetSessions = draft.weeklyWorkouts
                profile.setMetadata(WeeklyWorkoutGoal.key, value: draft.weeklyWorkouts)
            }
            if draft.dailyMinutes != baseline.dailyMinutes {
                profile.setMetadata(WorkoutPlanningContext.timeBudgetKey, value: draft.dailyMinutes)
            }
            if draft.equipment != baseline.equipment { profile.equipmentAccess = draft.equipment }
            if draft.mascotVariant != baseline.mascotVariant { profile.dojoCompanion = draft.mascotVariant }
            if draft.usesMetric != baseline.usesMetric { profile.usesMetric = draft.usesMetric }
            try modelContext.save()
        }
        // This iPhone's copies, which Today reads before a profile exists.
        if draft.dailyMinutes != baseline.dailyMinutes {
            defaults.set(draft.dailyMinutes, forKey: WorkoutPlanningContext.timeBudgetKey)
        }
        if draft.weeklyWorkouts != baseline.weeklyWorkouts {
            defaults.set(draft.weeklyWorkouts, forKey: WeeklyWorkoutGoal.key)
        }
    }
}

extension QuickProfileDraft {
    /// The profile's current answers, for a second run of setup. A height or
    /// weight outside the accepted range leaves its field empty, to be typed.
    @MainActor
    init(profile: UserProfile, defaults: UserDefaults = .standard) {
        self.init()
        name = profile.name
        usesMetric = profile.usesMetric
        let inches = profile.heightInches
        if inches.isFinite, Self.heightRangeInches.contains(inches) {
            if usesMetric {
                heightMajor = Self.format(inches * 2.54)
            } else {
                // Round the total before splitting, as `changeUnits` does.
                let rounded = (inches * 100).rounded() / 100
                heightMajor = Self.format(floor(rounded / 12))
                heightMinor = Self.format(rounded.truncatingRemainder(dividingBy: 12))
            }
        }
        let pounds = profile.weightLbs
        if pounds.isFinite, Self.weightRangeLbs.contains(pounds) {
            weight = Self.format(usesMetric ? pounds / 2.2046226218 : pounds)
        }
        sex = profile.sex
        dateOfBirth = profile.dob == .distantPast ? nil : profile.dob
        if let stored = profile.primaryGoal?.trimmingCharacters(in: .whitespacesAndNewlines), !stored.isEmpty {
            goal = stored
        }
        weeklyWorkouts = WeeklyWorkoutGoal.current(profile: profile)
        dailyMinutes = WorkoutPlanningContext.timeBudgetMinutes(profile: profile, defaults: defaults)
        equipment = profile.equipmentAccess
        mascotVariant = profile.dojoCompanion
    }

    /// The session lengths to offer on a second run: setup's own plus the
    /// one the profile holds, which Settings and Today can set longer.
    static func minuteChoices(keeping stored: Int) -> [Int] {
        minuteOptions.contains(stored) ? minuteOptions : (minuteOptions + [stored]).sorted()
    }
}

/// The weekly workout-day target. Three stores hold it: the profile's
/// `weeklyTrainingTargetSessions` (Coach and AI schedule context), the
/// profile metadata key (Today's Week ring and the workout planner, and it
/// syncs to the watch) and UserDefaults (Today's value before a profile
/// exists). Settings and Today both write through `set`, so the three never
/// disagree.
@MainActor
enum WeeklyWorkoutGoal {
    static let key = "dailyWorkout.weeklyGoal"
    static let range = 1...7

    static func clamped(_ days: Int) -> Int {
        min(range.upperBound, max(range.lowerBound, days))
    }

    /// The goal as Today reads it: the metadata key first, then the profile
    /// field, clamped to 1 to 7.
    static func current(profile: UserProfile) -> Int {
        clamped(profile.metadata(key, as: Int.self) ?? profile.weeklyTrainingTargetSessions)
    }

    /// Writes the clamped goal to every store and returns it. The caller
    /// saves the model context.
    @discardableResult
    static func set(_ days: Int, on profile: UserProfile?, defaults: UserDefaults = .standard) -> Int {
        let value = clamped(days)
        if let profile {
            profile.weeklyTrainingTargetSessions = value
            profile.setMetadata(key, value: value)
        }
        defaults.set(value, forKey: key)
        return value
    }
}
