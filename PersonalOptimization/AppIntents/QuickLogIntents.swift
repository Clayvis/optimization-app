import AppIntents
import Foundation
import SwiftData
import os

/// Voice + Siri quick-log intents (Opp 8). Shipped to bring logging
/// friction below 5 seconds (research: <5s logging produces 3-5x more daily
/// logs). Each intent uses the shared ModelContainerWrapper so it works
/// without the full app environment.

// MARK: - Hydration

struct LogHydrationIntent: AppIntent {
    static let title: LocalizedStringResource = "Log water"
    static let description = IntentDescription(
        "Logs an amount of water (or a beverage) into today's hydration ledger."
    )

    @Parameter(title: "Amount in ounces", default: 16)
    var amountOz: Double

    @Parameter(title: "Beverage", default: .water)
    var beverage: BeverageIntentOption

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amountOz) oz of \(\.$beverage)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let wrapper = ModelContainerWrapper.shared else {
            return .result(dialog: "Couldn't open the database.")
        }
        do {
            let config = try ScheduleConfigLoader.loadCached()
            let service = HydrationService(modelContext: wrapper.mainContext,
                                           targets: config.hydrationTargetsOz.followingSchedule(modelContext: wrapper.mainContext))
            _ = try service.logBeverage(amountOz: amountOz, beverageType: beverage.toBeverageType())
            return .result(dialog: "Logged \(Int(amountOz)) ounces.")
        } catch {
            return .result(dialog: "Logging failed: \(error.localizedDescription)")
        }
    }
}

enum BeverageIntentOption: String, AppEnum {
    case water, coffee, tea, electrolyte, other

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Beverage"
    static let caseDisplayRepresentations: [BeverageIntentOption: DisplayRepresentation] = [
        .water:       "water",
        .coffee:      "coffee",
        .tea:         "tea",
        .electrolyte: "electrolyte",
        .other:       "other"
    ]

    func toBeverageType() -> BeverageType {
        switch self {
        case .water:       return .water
        case .coffee:      return .coffee
        case .tea:         return .tea
        case .electrolyte: return .electrolyte
        case .other:       return .other
        }
    }
}

// MARK: - Fasting

struct StartFastIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a fast"
    static let description = IntentDescription("Begins a manual fast right now.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let wrapper = ModelContainerWrapper.shared else {
            return .result(dialog: "Couldn't open the database.")
        }
        let context = wrapper.mainContext
        guard let profile = context.fetchFirstOrNil(FetchDescriptor<UserProfile>()) else {
            return .result(dialog: "No profile yet.")
        }
        do {
            let service = FastingService(modelContext: context)
            _ = try service.startManualFast(profile: profile)
            return .result(dialog: "Fast started.")
        } catch FastingError.alreadyFasting {
            return .result(dialog: "A fast is already in progress.")
        } catch {
            return .result(dialog: "Couldn't start the fast: \(error.localizedDescription)")
        }
    }
}

struct EndFastIntent: AppIntent {
    static let title: LocalizedStringResource = "End the current fast"
    static let description = IntentDescription("Closes the open fasting window right now.")

    @Parameter(title: "Optional note", default: "")
    var note: String

    static var parameterSummary: some ParameterSummary {
        Summary("End fast with note \(\.$note)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let wrapper = ModelContainerWrapper.shared else {
            return .result(dialog: "Couldn't open the database.")
        }
        let context = wrapper.mainContext
        do {
            let service = FastingService(modelContext: context)
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            _ = try service.endManualFast(reason: trimmed.isEmpty ? nil : trimmed)
            return .result(dialog: "Fast ended.")
        } catch FastingError.noActiveFast {
            return .result(dialog: "No fast in progress.")
        } catch {
            return .result(dialog: "Couldn't end the fast: \(error.localizedDescription)")
        }
    }
}

// MARK: - Learning

struct LogLearningIntent: AppIntent {
    static let title: LocalizedStringResource = "Log learning minutes"
    static let description = IntentDescription("Adds minutes of focused learning to today's log.")

    @Parameter(title: "Module", default: .japanese)
    var module: LearningModuleOption

    @Parameter(title: "Minutes", default: 25)
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$minutes) minutes of \(\.$module)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let wrapper = ModelContainerWrapper.shared else {
            return .result(dialog: "Couldn't open the database.")
        }
        guard minutes > 0 else {
            return .result(dialog: "Minutes must be more than zero.")
        }
        let context = wrapper.mainContext
        let timezone = UserCalendar.timezone(modelContext: context)
        do {
            if let learningModule = module.learningModule {
                // Same path as the in-app timer: today's minutes, a
                // CompletionHistory row and the module's streak recompute.
                try LearningService(modelContext: context, timezone: timezone)
                    .logMinutes(module: learningModule, minutes: minutes)
            } else {
                // Coursework has no LearningModule (no streak row), so credit
                // the minutes and the learning domain directly.
                let cal = UserCalendar.current(modelContext: context)
                let log = DailyLogStore(modelContext: context, calendar: cal).upsertToday()
                let before = log.courseworkMinutes
                let (updated, overflow) = before.addingReportingOverflow(minutes)
                guard !overflow else { return .result(dialog: "Check the number of minutes.") }
                log.courseworkMinutes = updated
                do {
                    try context.save()
                } catch {
                    log.courseworkMinutes = before
                    throw error
                }
                SyncHooks.minutes("coursework", minutes, at: Date())
                CompletionHistoryWriter.record(domain: .learning, at: Date(), modelContext: context)
            }
        } catch LearningService.LogError.streakAfterSave {
            NotificationCenter.default.post(name: .userStateChanged, object: nil)
            return .result(dialog: "Practice saved. The streak could not refresh. No need to log again.")
        } catch {
            Logger.app.error("LogLearningIntent save failed: \(error.localizedDescription, privacy: .public)")
            return .result(dialog: "Couldn't log the minutes: \(error.localizedDescription)")
        }
        NotificationCenter.default.post(name: .userStateChanged, object: nil)
        return .result(dialog: "Added \(minutes) minutes of \(module.rawValue).")
    }
}

enum LearningModuleOption: String, AppEnum {
    case japanese, guitar, coursework, music

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Module"
    static let caseDisplayRepresentations: [LearningModuleOption: DisplayRepresentation] = [
        .japanese:   "Japanese",
        .guitar:     "guitar",
        .coursework: "coursework",
        .music:      "music"
    ]

    /// The module whose streak this option feeds. Nil for coursework, which
    /// has minutes on DailyLog but no LearningModule or streak.
    var learningModule: LearningModule? {
        switch self {
        case .japanese:   return .japanese
        case .guitar:     return .guitar
        case .music:      return .music
        case .coursework: return nil
        }
    }
}

// MARK: - Coach memory ("tell my coach...")

// iOS-only intent. The Coach memory module isn't built into the watch
// target, so this intent compiles only for the phone. The watch surface
// for "tell my coach" lives in the watch app's text-entry view instead.
#if os(iOS)
struct TellCoachIntent: AppIntent {
    static let title: LocalizedStringResource = "Tell my coach"
    static let description = IntentDescription("Saves a free-text note the Coach will reference for the next 7 days.")

    @Parameter(title: "Note")
    var note: String

    static var parameterSummary: some ParameterSummary {
        Summary("Tell coach \(\.$note)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let wrapper = ModelContainerWrapper.shared else {
            return .result(dialog: "Couldn't open the database.")
        }
        do {
            let service = CoachMemoryService(modelContext: wrapper.mainContext)
            _ = try service.add(value: note, importance: 4, expiresIn: 7)
            return .result(dialog: "Saved. The Coach will hold that for a week.")
        } catch {
            return .result(dialog: "Couldn't save: \(error.localizedDescription)")
        }
    }
}
#endif

// MARK: - Workout

/// Zero-friction "I just worked out" log. Credits the day's workout without the
/// timer-based session UI, for the common case where the user trained but did
/// not run an in-app session (and the Watch/HealthKit import has not landed yet).
/// Deduped naturally: an imported HealthKit workout and this manual log both
/// create a WorkoutEvent for the day, and the streak counts the day, not rows.
struct LogWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a workout"
    static let description = IntentDescription("Records that you completed a workout today. No timer needed.")

    @Parameter(title: "Type", default: .lift)
    var type: WorkoutTypeOption

    static var parameterSummary: some ParameterSummary {
        Summary("Log a \(\.$type) workout")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let wrapper = ModelContainerWrapper.shared else {
            return .result(dialog: "Couldn't open the database.")
        }
        let context = wrapper.mainContext
        let day = UserCalendar.current(modelContext: context).startOfDay(for: Date())
        // A fresh sourceID gives this manual event its own sync key, so the
        // phone can tell it apart from another manual log of the same kind
        // on the same day when the Watch sends it over.
        context.insert(WorkoutEvent(date: day, completed: true, source: type.toSource(), sourceID: UUID()))
        do {
            try context.save()
        } catch {
            Logger.app.error("LogWorkoutIntent save failed: \(error.localizedDescription, privacy: .public)")
            return .result(dialog: "Couldn't save the workout: \(error.localizedDescription)")
        }
        CompletionHistoryWriter.record(domain: .workout, at: Date(), modelContext: context)
        NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
        return .result(dialog: "\(IdentityCopy.workoutLogged)")
    }
}

enum WorkoutTypeOption: String, AppEnum {
    case lift, basketball, swim, cardio

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Workout type"
    static let caseDisplayRepresentations: [WorkoutTypeOption: DisplayRepresentation] = [
        .lift:       "lift",
        .basketball: "basketball",
        .swim:       "swim",
        .cardio:     "cardio"
    ]

    func toSource() -> WorkoutEventSource {
        switch self {
        case .lift:       return .lift
        case .basketball: return .basketball
        case .swim:       return .swim
        case .cardio:     return .custom
        }
    }
}
