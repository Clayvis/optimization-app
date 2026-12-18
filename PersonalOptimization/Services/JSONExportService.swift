import Foundation
import SwiftData
import os

// MARK: - Top-level payload

struct ExportPayload: Codable {
    let version: Int
    let exportedAt: Date
    let userProfile: UserProfileDTO?
    let scheduleBlocks: [ScheduleBlockDTO]
    let dailyLogs: [DailyLogDTO]
    let liftSessions: [LiftSessionDTO]
    let basketballSessions: [BasketballSessionDTO]
    let swimSessions: [SwimSessionDTO]
    let labDraws: [LabDrawDTO]
    let wearableEntries: [WearableEntryDTO]
    let protocolEntries: [ProtocolEntryDTO]
    let pomodoroSessions: [PomodoroSessionDTO]
    let adminTasks: [AdminTaskDTO]
    let learningStreaks: [LearningStreakDTO]
    let characterStateLogs: [CharacterStateLogDTO]

    // M3.7 additions (version >= 2). Optional so version 1 payloads decode unchanged.
    let activityArchives: [ActivityArchiveDTO]?
    let detectedPatterns: [DetectedPatternDTO]?
    let prescribedWorkouts: [PrescribedWorkoutDTO]?
    let scheduleSuggestions: [ScheduleSuggestionDTO]?
    let weeklyPrograms: [WeeklyProgramDTO]?
    var inBodyScans: [InBodyValues]? = nil
    var savedNutritionMeals: [SavedNutritionMealDTO]? = nil
    /// SchemaV14. Nil in older backups, which then leave current effort
    /// records untouched on restore.
    var workoutEffortRecords: [WorkoutEffortRecordDTO]? = nil

    // 2026-12-17 coverage pass: every remaining user-data model. Each key is
    // optional and nil in older backups. Restore replaces a type only when
    // its key is present, so an older backup leaves those rows as they are.
    var streakCounters: [StreakCounterDTO]? = nil
    var workoutEvents: [WorkoutEventDTO]? = nil
    var completionHistory: [CompletionHistoryDTO]? = nil
    var freezeApplications: [FreezeApplicationDTO]? = nil
    var hydrationEntries: [HydrationEntryDTO]? = nil
    var coachInsights: [CoachInsightDTO]? = nil
    var customActivityTemplates: [CustomActivityTemplateDTO]? = nil
    var customActivitySessions: [CustomActivitySessionDTO]? = nil
    var implementationIntentions: [ImplementationIntentionDTO]? = nil
    var weeklyReflections: [WeeklyReflectionDTO]? = nil
    var coachMemories: [CoachMemoryDTO]? = nil
    var lapseEvents: [LapseEventDTO]? = nil
    var milestoneUnlocks: [MilestoneUnlockDTO]? = nil
    var achievements: [AchievementDTO]? = nil
    /// An array, not a single value, so "key absent" (older backup, keep the
    /// current persona) stays distinct from "no persona in this backup".
    var userPersonas: [UserPersonaDTO]? = nil
    var scheduleGenerationRuns: [ScheduleGenerationRunDTO]? = nil
    var tokenUsageEntries: [TokenUsageEntryDTO]? = nil
    var foodItems: [FoodItemDTO]? = nil
    var foodEntries: [FoodEntryDTO]? = nil
    var nutritionTargets: [NutritionTargetsDTO]? = nil
}

// MARK: - DTOs

struct UserProfileDTO: Codable {
    let name: String
    let dob: Date
    let sex: String
    let heightInches: Double
    let weightLbs: Double
    let timezone: String
    let fastWindowStartHour: Int
    let fastWindowEndHour: Int
    let bottleSizeOz: Double
    let anthropicModel: String
    let rolloutPhase: Int
    let notificationBundling: Bool
    let mascotEnabled: Bool
    let reducedMotion: Bool
    // M3.7 fields. Optional for backward compatibility with version-1 payloads.
    let mascotVariant: String?
    let primaryGoal: String?
    let secondaryGoalsCSV: String?
    let equipmentAccess: String?
    let weeklyTrainingTargetSessions: Int?
    let restrictionsCSV: String?
    /// UserProfile.metadataBlob (fasting plan, InBody focus and other keyed
    /// settings). Optional, so backups from before it was exported still load.
    let metadataBlob: Data?
    // 2026-12-17 coverage pass. Every remaining stored field, optional so
    // older backups still decode. Absent keys keep the model defaults.
    var sickDayActiveUntil: Date? = nil
    var travelModeActiveUntil: Date? = nil
    var motivationStyle: String? = nil
    var customStylePrompt: String? = nil
    var achillesCheckInEnabled: Bool? = nil
    var aiQuotesEnabled: Bool? = nil
    var onboardingCompleted: Bool? = nil
    var hydrationQuickPicksOzCSV: String? = nil
    var partnerPairingCode: String? = nil
    var partnerPairingCodeExpiresAt: Date? = nil
    var partnerRecordID: String? = nil
    var partnerLinkedAt: Date? = nil
    var partnerOptedIntoSharing: Bool? = nil
    var lastRecoveryOverrideAt: Date? = nil
    var recoveryOverrideCountThisMonth: Int? = nil
    var anchorEventsCSV: String? = nil
    var lastGeneratedAt: Date? = nil
    var lastIntakeJSON: String? = nil
    var optimizationFocusesCSV: String? = nil
    var lastFocusPromptAt: Date? = nil
    var travelModeFollowsDevice: Bool? = nil
    var sleepWindowStartHHMM: String? = nil
    var sleepWindowEndHHMM: String? = nil
    var dailyTokenBudget: Int? = nil
    var apiKeyICloudSync: Bool? = nil
    var wakeHHMM: String? = nil
    var bedtimeHHMM: String? = nil
    var kidDropoffHHMM: String? = nil
    var kidPickupHHMM: String? = nil
    var trainingWindowStartHHMM: String? = nil
    var trainingWindowEndHHMM: String? = nil
    var preferredTrainingTimeOfDayRaw: String? = nil
    var learningWindowStartHHMM: String? = nil
    var learningWindowEndHHMM: String? = nil
}

struct ScheduleBlockDTO: Codable {
    let dayOfWeek: Int
    let startTime: String
    let endTime: String
    let activity: String
    let typeRaw: String
    let module: String?
    let isOverride: Bool
    let overrideDate: Date?
    // 2026-12-17: optional, absent in older backups.
    var isCustom: Bool? = nil
    var anchorEvent: String? = nil
    var anchorOffsetMinutes: Int? = nil
}

struct DailyLogDTO: Codable {
    let date: Date
    let fastStart: Date?
    let fastEnd: Date?
    let fastBrokeEarly: Bool
    let fastBreakReason: String?
    let waterOz: Double
    let electrolyteSessions: Int
    let japaneseMinutes: Int
    let guitarMinutes: Int
    let courseworkMinutes: Int
    let subjectiveEnergy: Int?
    let achillesPain: Int?
    let sleepHours: Double?
    let restingHR: Int?
    let hrvRmssd: Double?
    let weightLbs: Double?
    let notes: String?
    // 2026-12-17: the HealthKit-derived and bookkeeping fields. Optional,
    // absent in older backups.
    var musicMinutes: Int? = nil
    var respiratoryRate: Double? = nil
    var oxygenSaturationPercent: Double? = nil
    var bodyFatPercentage: Double? = nil
    var leanBodyMassLbs: Double? = nil
    var heartRateRecovery1minBpm: Int? = nil
    var appleExerciseMinutes: Int? = nil
    var appleStandHours: Int? = nil
    var distanceMeters: Double? = nil
    var environmentalAudioDb: Double? = nil
    var wristTemperatureCelsius: Double? = nil
    var mindfulMinutes: Int? = nil
    var dietaryKcal: Double? = nil
    var dietaryProteinG: Double? = nil
    var dietaryCarbsG: Double? = nil
    var dietaryFatG: Double? = nil
    var caffeineMg: Double? = nil
    var timeInDaylightMinutes: Int? = nil
    var stepCount: Int? = nil
    var activeEnergyBurnedKcal: Double? = nil
    var healthKitSyncedAt: Date? = nil
    var metadataBlob: Data? = nil
    /// Kept so a merged duplicate restores as the tombstone it was, not as a
    /// second live row for the day.
    var supersededAt: Date? = nil
}

struct LiftSessionDTO: Codable {
    var sessionID: UUID? = nil
    let date: Date
    let template: String
    let exercises: [LiftExerciseDTO]
    let totalVolumeLbs: Double
    let durationMinutes: Int
    let avgHR: Int?
    let notes: String?
}

struct LiftExerciseDTO: Codable {
    let name: String
    let orderIndex: Int
    let sets: [LiftSetDTO]
    let rpe: Int?
    var progressionSets: Int? = nil
    var progressionLowerReps: Int? = nil
    var progressionUpperReps: Int? = nil
    var isCustom: Bool? = nil
}

struct LiftSetDTO: Codable {
    let weightLbs: Double
    let reps: Int
    let restSeconds: Int?
    let orderIndex: Int
    var repsInReserve: Int? = nil
}

struct BasketballSessionDTO: Codable {
    let date: Date
    let startTime: Date
    let endTime: Date
    let avgHR: Int?
    let maxHR: Int?
    let hrZoneMinutes: [String: Int]
    let hydrationOz: Double
    let achillesPostScore: Int?
    let notes: String?
}

struct SwimSessionDTO: Codable {
    let date: Date
    let poolLengthMeters: Double
    let laps: Int
    let totalMeters: Double
    let durationMinutes: Int
    let avgHR: Int?
    let location: String?
    var waterTypeRaw: String? = nil
}

struct LabDrawDTO: Codable {
    let date: Date
    let notes: String?
    let values: [String: Double]
    let sourcePdfFilename: String?
}

struct WearableEntryDTO: Codable {
    let date: Date
    let source: String
    let metrics: [String: Double]
    let notes: String?
}

struct ProtocolEntryDTO: Codable {
    let date: Date
    let category: String
    let title: String
    let notes: String?
    let dose: String?
    let retestDate: Date?
    let completed: Bool
    let completedAt: Date?
}

struct PomodoroSessionDTO: Codable {
    let date: Date
    let courseTag: String
    let workMinutes: Int
    let breakMinutes: Int
    let completedCycles: Int
    let notes: String?
}

struct AdminTaskDTO: Codable {
    let title: String
    let category: String
    let dueDate: Date?
    let completed: Bool
    let completedAt: Date?
    let notes: String?
    let createdAt: Date
}

struct LearningStreakDTO: Codable {
    let module: String
    let currentStreak: Int
    let longestStreak: Int
    let lastCompletedDate: Date?
    let totalMinutesAllTime: Int
}

struct CharacterStateLogDTO: Codable {
    let timestamp: Date
    let stateRaw: String
    let triggerReason: String
    let durationSeconds: Int?
}

// MARK: - M3.7 DTOs (version >= 2)

struct ActivityArchiveDTO: Codable {
    let date: Date
    let workoutVolumeTotal: Double
    let workoutCount: Int
    let fastingHours: Double
    let hydrationOz: Double
    let learningMinutes: Int
    let dominantMascotState: String
    let masterMetric: Double
    let stepsHK: Int?
    let activeCaloriesHK: Double?
    let exerciseMinutesHK: Int?
    let sleepMinutesHK: Int?
    let hrvAvgHK: Double?
    let restingHRHK: Int?
}

struct DetectedPatternDTO: Codable {
    let detectedAt: Date
    let patternTypeRaw: String
    let confidence: Double
    let summary: String
    let detail: String
    let actionableSuggestion: String?
    let dismissed: Bool
    let snoozedUntil: Date?
}

struct PrescribedWorkoutDTO: Codable {
    let generatedAt: Date
    let forDate: Date
    let workoutTypeRaw: String
    let template: String
    let rationale: String
    let statusRaw: String
    let sessionUUIDString: String?
    let tokenUsage: Int
    let modelUsed: String
    var creativeTitle: String? = nil
}

struct ScheduleSuggestionDTO: Codable {
    let generatedAt: Date
    let summary: String
    let detail: String
    let changeTypeRaw: String
    let changePayload: String
    let statusRaw: String
    let rationaleData: String
    let snoozedUntil: Date?
}

struct WeeklyProgramDTO: Codable {
    let weekStartDate: Date
    let generatedAt: Date
    let programJSON: String
    let coachNarrative: String
    let statusRaw: String
    let tokenUsage: Int
    let modelUsed: String
}

/// One WorkoutEffortRecord, superseded rows included so a restore is lossless.
struct WorkoutEffortRecordDTO: Codable, Equatable {
    let id: UUID
    let startDate: Date
    let endDate: Date
    let activityRaw: String
    let title: String
    let originRaw: String
    let sessionRef: String?
    let hkWorkoutUUID: String?
    let durationSeconds: Double
    let activeKcal: Double?
    let avgHR: Double?
    let maxHR: Double?
    let zoneSecondsCSV: String
    let userEffort: Double?
    let estimatedEffort: Double?
    let load: Double
    let loadBasisRaw: String
    let supersededAt: Date?
    let createdAt: Date
}

// MARK: - Coverage pass DTOs (2026-12-17)
//
// One DTO per remaining user-data model. Fields mirror the model's stored
// properties; enum-backed fields travel as their raw strings, and soft links
// (foodID, templateID, sourceID, scheduleBlockUUIDString) travel as the ids
// the model stores. None of these models has a SwiftData relationship.

struct StreakCounterDTO: Codable, Equatable {
    let domain: String
    let currentStreak: Int
    let longestStreak: Int
    let lastCompletedDate: Date?
    let freezesAvailable: Int
    let freezesUsedThisMonth: Int
    let freezeMonthAnchor: Date
}

struct WorkoutEventDTO: Codable, Equatable {
    let date: Date
    let completed: Bool
    let source: String
    let sourceID: UUID?
    let hkWorkoutUUID: UUID?
}

struct CompletionHistoryDTO: Codable, Equatable {
    let domain: String
    let timestamp: Date
}

struct FreezeApplicationDTO: Codable, Equatable {
    let domain: String
    let date: Date
}

struct HydrationEntryDTO: Codable, Equatable {
    let date: Date
    let amountOz: Double
    let beverageTypeRaw: String
    let note: String?
}

struct CoachInsightDTO: Codable, Equatable {
    let generatedAt: Date
    let insightText: String
    let contextSummary: String
    let tokenUsage: Int
    let refreshCount: Int
    let userInteractionRaw: String
}

struct CustomActivityTemplateDTO: Codable, Equatable {
    let name: String
    let systemImageName: String
    let defaultDurationMinutes: Int
    let trackDistance: Bool
    let notes: String?
    let createdAt: Date
    let archived: Bool
}

struct CustomActivitySessionDTO: Codable, Equatable {
    let date: Date
    let templateName: String
    let durationMinutes: Int
    let distanceMeters: Double?
    let intensity: String?
    let avgHR: Int?
    let caloriesKcal: Double?
    let notes: String?
    let templateID: UUID?
}

struct ImplementationIntentionDTO: Codable, Equatable {
    let trigger: String
    let triggerTypeRaw: String
    let action: String
    let scheduleBlockUUIDString: String?
    let triggerTimeMinutes: Int?
    let createdAt: Date
    let lastCompletedAt: Date?
    let active: Bool
}

struct WeeklyReflectionDTO: Codable, Equatable {
    let weekStartDate: Date
    let generatedAt: Date
    let adherencePercent: Double
    let bestDomain: String
    let weakestDomain: String
    let bestDayOfWeek: Int
    let workoutCount: Int
    let hydrationDaysMet: Int
    let fastingDaysCompleted: Int
    let learningMinutesTotal: Int
    let dominantMascotState: String
    let coachMessage: String
    let userNote: String?
}

struct CoachMemoryDTO: Codable, Equatable {
    let key: String
    let value: String
    let importance: Int
    let expiresAt: Date?
    let createdAt: Date
}

struct LapseEventDTO: Codable, Equatable {
    let startedAt: Date
    let detectedAt: Date
    let severityRaw: String
    let resolvedAt: Date?
    let welcomeBackShown: Bool
}

struct MilestoneUnlockDTO: Codable, Equatable {
    let identifier: String
    let unlockedAt: Date
    let celebrationShown: Bool
    let milestoneTypeRaw: String
}

struct AchievementDTO: Codable, Equatable {
    let identifier: String
    let unlockedAt: Date
    let celebrationShown: Bool
}

struct UserPersonaDTO: Codable, Equatable {
    let motivationDriverRaw: String?
    let communicationStyleRaw: String?
    let accountabilityPreferenceRaw: String?
    let failureResponseRaw: String?
    let recoverySensitivityRaw: String?
    let peakAlertnessRaw: String?
    let decisionStyleRaw: String?
    let identityAnchorsCSV: String
    let historicalAttemptsCSV: String
    let goodWeekDescription: String
    let idealCoachLine: String
    let confidence: Int
    let lastQuestionAskedAt: Date?
    let answeredQuestionKeysCSV: String
}

struct ScheduleGenerationRunDTO: Codable, Equatable {
    let generatedAt: Date
    let modelUsed: String
    let intakeJSON: String
    let proposalJSON: String
    let statusRaw: String
    let tokenUsage: Int
    let costEstimateCents: Int
}

struct TokenUsageEntryDTO: Codable, Equatable {
    let date: Date
    let inputTokens: Int
    let outputTokens: Int
    let callCount: Int
    let lastCallAt: Date?
}

/// A catalog food. `id` is kept so FoodEntry.foodID and SavedMealItem.foodID
/// still resolve after a restore.
struct FoodItemDTO: Codable, Equatable {
    let id: UUID
    let name: String
    let brand: String?
    let barcode: String?
    let source: String
    let externalID: String?
    let servingSize: Double
    let servingUnit: String
    let servingsPerContainer: Double?
    let calories: Double
    let protein: Double
    let carbs: Double
    let fat: Double
    let fiber: Double?
    let sugar: Double?
    let isFavorite: Bool
    let lastUsed: Date?
    let useCount: Int
    let createdAt: Date
}

/// One logged food with its per-serving snapshot, as stored.
struct FoodEntryDTO: Codable, Equatable {
    let id: UUID
    let date: Date
    let loggedAt: Date
    let meal: String
    let foodID: UUID?
    let servings: Double
    let name: String
    let brand: String?
    let servingSize: Double
    let servingUnit: String
    let calories: Double
    let protein: Double
    let carbs: Double
    let fat: Double
    let fiber: Double?
    let sugar: Double?
    let healthKitSampleIDsCSV: String
    let healthKitSyncedAt: Date?
}

/// One targets row. Every row is exported because past days are judged
/// against the row in force on that day.
struct NutritionTargetsDTO: Codable, Equatable {
    let id: UUID
    let effectiveFrom: Date
    let calories: Double
    let proteinGrams: Double
    let carbsGrams: Double
    let fatGrams: Double
    let eatBackExerciseCalories: Bool
    let exerciseEatBackPercent: Double
    let createdAt: Date
}

// MARK: - Mappers (model -> DTO)

extension UserProfileDTO {
    init(_ m: UserProfile) {
        self.init(
            name: m.name, dob: m.dob, sex: m.sex,
            heightInches: m.heightInches, weightLbs: m.weightLbs,
            timezone: m.timezone,
            fastWindowStartHour: m.fastWindowStartHour, fastWindowEndHour: m.fastWindowEndHour,
            bottleSizeOz: m.bottleSizeOz, anthropicModel: m.anthropicModel,
            rolloutPhase: m.rolloutPhase, notificationBundling: m.notificationBundling,
            mascotEnabled: m.mascotEnabled, reducedMotion: m.reducedMotion,
            mascotVariant: m.mascotVariant,
            primaryGoal: m.primaryGoal,
            secondaryGoalsCSV: m.secondaryGoalsCSV,
            equipmentAccess: m.equipmentAccess,
            weeklyTrainingTargetSessions: m.weeklyTrainingTargetSessions,
            restrictionsCSV: m.restrictionsCSV,
            metadataBlob: m.metadataBlob,
            sickDayActiveUntil: m.sickDayActiveUntil,
            travelModeActiveUntil: m.travelModeActiveUntil,
            motivationStyle: m.motivationStyle,
            customStylePrompt: m.customStylePrompt,
            achillesCheckInEnabled: m.achillesCheckInEnabled,
            aiQuotesEnabled: m.aiQuotesEnabled,
            onboardingCompleted: m.onboardingCompleted,
            hydrationQuickPicksOzCSV: m.hydrationQuickPicksOzCSV,
            partnerPairingCode: m.partnerPairingCode,
            partnerPairingCodeExpiresAt: m.partnerPairingCodeExpiresAt,
            partnerRecordID: m.partnerRecordID,
            partnerLinkedAt: m.partnerLinkedAt,
            partnerOptedIntoSharing: m.partnerOptedIntoSharing,
            lastRecoveryOverrideAt: m.lastRecoveryOverrideAt,
            recoveryOverrideCountThisMonth: m.recoveryOverrideCountThisMonth,
            anchorEventsCSV: m.anchorEventsCSV,
            lastGeneratedAt: m.lastGeneratedAt,
            lastIntakeJSON: m.lastIntakeJSON,
            optimizationFocusesCSV: m.optimizationFocusesCSV,
            lastFocusPromptAt: m.lastFocusPromptAt,
            travelModeFollowsDevice: m.travelModeFollowsDevice,
            sleepWindowStartHHMM: m.sleepWindowStartHHMM,
            sleepWindowEndHHMM: m.sleepWindowEndHHMM,
            dailyTokenBudget: m.dailyTokenBudget,
            apiKeyICloudSync: m.apiKeyICloudSync,
            wakeHHMM: m.wakeHHMM,
            bedtimeHHMM: m.bedtimeHHMM,
            kidDropoffHHMM: m.kidDropoffHHMM,
            kidPickupHHMM: m.kidPickupHHMM,
            trainingWindowStartHHMM: m.trainingWindowStartHHMM,
            trainingWindowEndHHMM: m.trainingWindowEndHHMM,
            preferredTrainingTimeOfDayRaw: m.preferredTrainingTimeOfDayRaw,
            learningWindowStartHHMM: m.learningWindowStartHHMM,
            learningWindowEndHHMM: m.learningWindowEndHHMM
        )
    }
}

extension ScheduleBlockDTO {
    init(_ m: ScheduleBlock) {
        self.init(
            dayOfWeek: m.dayOfWeek, startTime: m.startTime, endTime: m.endTime,
            activity: m.activity, typeRaw: m.typeRaw, module: m.module,
            isOverride: m.isOverride, overrideDate: m.overrideDate,
            isCustom: m.isCustom, anchorEvent: m.anchorEvent,
            anchorOffsetMinutes: m.anchorOffsetMinutes
        )
    }
}

extension DailyLogDTO {
    init(_ m: DailyLog) {
        self.init(
            date: m.date, fastStart: m.fastStart, fastEnd: m.fastEnd,
            fastBrokeEarly: m.fastBrokeEarly, fastBreakReason: m.fastBreakReason,
            waterOz: m.waterOz, electrolyteSessions: m.electrolyteSessions,
            japaneseMinutes: m.japaneseMinutes, guitarMinutes: m.guitarMinutes,
            courseworkMinutes: m.courseworkMinutes,
            subjectiveEnergy: m.subjectiveEnergy, achillesPain: m.achillesPain,
            sleepHours: m.sleepHours, restingHR: m.restingHR, hrvRmssd: m.hrvRmssd,
            weightLbs: m.weightLbs, notes: m.notes,
            musicMinutes: m.musicMinutes,
            respiratoryRate: m.respiratoryRate,
            oxygenSaturationPercent: m.oxygenSaturationPercent,
            bodyFatPercentage: m.bodyFatPercentage,
            leanBodyMassLbs: m.leanBodyMassLbs,
            heartRateRecovery1minBpm: m.heartRateRecovery1minBpm,
            appleExerciseMinutes: m.appleExerciseMinutes,
            appleStandHours: m.appleStandHours,
            distanceMeters: m.distanceMeters,
            environmentalAudioDb: m.environmentalAudioDb,
            wristTemperatureCelsius: m.wristTemperatureCelsius,
            mindfulMinutes: m.mindfulMinutes,
            dietaryKcal: m.dietaryKcal,
            dietaryProteinG: m.dietaryProteinG,
            dietaryCarbsG: m.dietaryCarbsG,
            dietaryFatG: m.dietaryFatG,
            caffeineMg: m.caffeineMg,
            timeInDaylightMinutes: m.timeInDaylightMinutes,
            stepCount: m.stepCount,
            activeEnergyBurnedKcal: m.activeEnergyBurnedKcal,
            healthKitSyncedAt: m.healthKitSyncedAt,
            metadataBlob: m.metadataBlob,
            supersededAt: m.supersededAt
        )
    }
}

extension LiftSetDTO {
    init(_ m: LiftSet) {
        self.init(weightLbs: m.weightLbs, reps: m.reps, restSeconds: m.restSeconds, orderIndex: m.orderIndex, repsInReserve: m.repsInReserve)
    }
}

extension LiftExerciseDTO {
    init(_ m: LiftExercise) {
        self.init(
            name: m.name, orderIndex: m.orderIndex,
            sets: (m.sets ?? []).sorted(by: { $0.orderIndex < $1.orderIndex }).map(LiftSetDTO.init),
            rpe: m.rpe, progressionSets: m.progressionSets,
            progressionLowerReps: m.progressionLowerReps, progressionUpperReps: m.progressionUpperReps,
            isCustom: m.isCustom
        )
    }
}

extension LiftSessionDTO {
    init(_ m: LiftSession) {
        self.init(
            sessionID: m.sessionID, date: m.date, template: m.template,
            exercises: (m.exercises ?? []).sorted(by: { $0.orderIndex < $1.orderIndex }).map(LiftExerciseDTO.init),
            totalVolumeLbs: m.totalVolumeLbs, durationMinutes: m.durationMinutes,
            avgHR: m.avgHR, notes: m.notes
        )
    }
}

extension BasketballSessionDTO {
    init(_ m: BasketballSession) {
        self.init(
            date: m.date, startTime: m.startTime, endTime: m.endTime,
            avgHR: m.avgHR, maxHR: m.maxHR, hrZoneMinutes: m.hrZoneMinutes,
            hydrationOz: m.hydrationOz, achillesPostScore: m.achillesPostScore, notes: m.notes
        )
    }
}

extension SwimSessionDTO {
    init(_ m: SwimSession) {
        self.init(
            date: m.date, poolLengthMeters: m.poolLengthMeters,
            laps: m.laps, totalMeters: m.totalMeters,
            durationMinutes: m.durationMinutes, avgHR: m.avgHR, location: m.location,
            waterTypeRaw: m.waterTypeRaw
        )
    }
}

extension LabDrawDTO {
    init(_ m: LabDraw) {
        self.init(date: m.date, notes: m.notes, values: m.values, sourcePdfFilename: m.sourcePdfFilename)
    }
}

extension WearableEntryDTO {
    init(_ m: WearableEntry) {
        self.init(date: m.date, source: m.source, metrics: m.metrics, notes: m.notes)
    }
}

extension ProtocolEntryDTO {
    init(_ m: ProtocolEntry) {
        self.init(
            date: m.date, category: m.category, title: m.title,
            notes: m.notes, dose: m.dose, retestDate: m.retestDate,
            completed: m.completed, completedAt: m.completedAt
        )
    }
}

extension PomodoroSessionDTO {
    init(_ m: PomodoroSession) {
        self.init(
            date: m.date, courseTag: m.courseTag,
            workMinutes: m.workMinutes, breakMinutes: m.breakMinutes,
            completedCycles: m.completedCycles, notes: m.notes
        )
    }
}

extension AdminTaskDTO {
    init(_ m: AdminTask) {
        self.init(
            title: m.title, category: m.category, dueDate: m.dueDate,
            completed: m.completed, completedAt: m.completedAt, notes: m.notes,
            createdAt: m.createdAt
        )
    }
}

extension LearningStreakDTO {
    init(_ m: LearningStreak) {
        self.init(
            module: m.module, currentStreak: m.currentStreak, longestStreak: m.longestStreak,
            lastCompletedDate: m.lastCompletedDate, totalMinutesAllTime: m.totalMinutesAllTime
        )
    }
}

extension CharacterStateLogDTO {
    init(_ m: CharacterStateLog) {
        self.init(
            timestamp: m.timestamp, stateRaw: m.stateRaw,
            triggerReason: m.triggerReason, durationSeconds: m.durationSeconds
        )
    }
}

extension ActivityArchiveDTO {
    init(_ m: ActivityArchive) {
        self.init(
            date: m.date,
            workoutVolumeTotal: m.workoutVolumeTotal,
            workoutCount: m.workoutCount,
            fastingHours: m.fastingHours,
            hydrationOz: m.hydrationOz,
            learningMinutes: m.learningMinutes,
            dominantMascotState: m.dominantMascotState,
            masterMetric: m.masterMetric,
            stepsHK: m.stepsHK,
            activeCaloriesHK: m.activeCaloriesHK,
            exerciseMinutesHK: m.exerciseMinutesHK,
            sleepMinutesHK: m.sleepMinutesHK,
            hrvAvgHK: m.hrvAvgHK,
            restingHRHK: m.restingHRHK
        )
    }
}

extension DetectedPatternDTO {
    init(_ m: DetectedPattern) {
        self.init(
            detectedAt: m.detectedAt,
            patternTypeRaw: m.patternTypeRaw,
            confidence: m.confidence,
            summary: m.summary,
            detail: m.detail,
            actionableSuggestion: m.actionableSuggestion,
            dismissed: m.dismissed,
            snoozedUntil: m.snoozedUntil
        )
    }
}

extension PrescribedWorkoutDTO {
    init(_ m: PrescribedWorkout) {
        self.init(
            generatedAt: m.generatedAt,
            forDate: m.forDate,
            workoutTypeRaw: m.workoutTypeRaw,
            template: m.template,
            rationale: m.rationale,
            statusRaw: m.statusRaw,
            sessionUUIDString: m.sessionUUIDString,
            tokenUsage: m.tokenUsage,
            modelUsed: m.modelUsed,
            creativeTitle: m.creativeTitle
        )
    }
}

extension ScheduleSuggestionDTO {
    init(_ m: ScheduleSuggestion) {
        self.init(
            generatedAt: m.generatedAt,
            summary: m.summary,
            detail: m.detail,
            changeTypeRaw: m.changeTypeRaw,
            changePayload: m.changePayload,
            statusRaw: m.statusRaw,
            rationaleData: m.rationaleData,
            snoozedUntil: m.snoozedUntil
        )
    }
}

extension WeeklyProgramDTO {
    init(_ m: WeeklyProgram) {
        self.init(
            weekStartDate: m.weekStartDate,
            generatedAt: m.generatedAt,
            programJSON: m.programJSON,
            coachNarrative: m.coachNarrative,
            statusRaw: m.statusRaw,
            tokenUsage: m.tokenUsage,
            modelUsed: m.modelUsed
        )
    }
}

extension WorkoutEffortRecordDTO {
    init(_ m: WorkoutEffortRecord) {
        self.init(
            id: m.id,
            startDate: m.startDate,
            endDate: m.endDate,
            activityRaw: m.activityRaw,
            title: m.title,
            originRaw: m.originRaw,
            sessionRef: m.sessionRef,
            hkWorkoutUUID: m.hkWorkoutUUID,
            durationSeconds: m.durationSeconds,
            activeKcal: m.activeKcal,
            avgHR: m.avgHR,
            maxHR: m.maxHR,
            zoneSecondsCSV: m.zoneSecondsCSV,
            userEffort: m.userEffort,
            estimatedEffort: m.estimatedEffort,
            load: m.load,
            loadBasisRaw: m.loadBasisRaw,
            supersededAt: m.supersededAt,
            createdAt: m.createdAt
        )
    }
}

// MARK: - Coverage pass mappers (2026-12-17)

extension StreakCounterDTO {
    init(_ m: StreakCounter) {
        self.init(
            domain: m.domain, currentStreak: m.currentStreak, longestStreak: m.longestStreak,
            lastCompletedDate: m.lastCompletedDate, freezesAvailable: m.freezesAvailable,
            freezesUsedThisMonth: m.freezesUsedThisMonth, freezeMonthAnchor: m.freezeMonthAnchor
        )
    }
}

extension WorkoutEventDTO {
    init(_ m: WorkoutEvent) {
        self.init(date: m.date, completed: m.completed, source: m.source,
                  sourceID: m.sourceID, hkWorkoutUUID: m.hkWorkoutUUID)
    }
}

extension CompletionHistoryDTO {
    init(_ m: CompletionHistory) {
        self.init(domain: m.domain, timestamp: m.timestamp)
    }
}

extension FreezeApplicationDTO {
    init(_ m: FreezeApplication) {
        self.init(domain: m.domain, date: m.date)
    }
}

extension HydrationEntryDTO {
    init(_ m: HydrationEntry) {
        self.init(date: m.date, amountOz: m.amountOz, beverageTypeRaw: m.beverageTypeRaw, note: m.note)
    }
}

extension CoachInsightDTO {
    init(_ m: CoachInsight) {
        self.init(
            generatedAt: m.generatedAt, insightText: m.insightText,
            contextSummary: m.contextSummary, tokenUsage: m.tokenUsage,
            refreshCount: m.refreshCount, userInteractionRaw: m.userInteractionRaw
        )
    }
}

extension CustomActivityTemplateDTO {
    init(_ m: CustomActivityTemplate) {
        self.init(
            name: m.name, systemImageName: m.systemImageName,
            defaultDurationMinutes: m.defaultDurationMinutes, trackDistance: m.trackDistance,
            notes: m.notes, createdAt: m.createdAt, archived: m.archived
        )
    }
}

extension CustomActivitySessionDTO {
    init(_ m: CustomActivitySession) {
        self.init(
            date: m.date, templateName: m.templateName, durationMinutes: m.durationMinutes,
            distanceMeters: m.distanceMeters, intensity: m.intensity, avgHR: m.avgHR,
            caloriesKcal: m.caloriesKcal, notes: m.notes, templateID: m.templateID
        )
    }
}

extension ImplementationIntentionDTO {
    init(_ m: ImplementationIntention) {
        self.init(
            trigger: m.trigger, triggerTypeRaw: m.triggerTypeRaw, action: m.action,
            scheduleBlockUUIDString: m.scheduleBlockUUIDString,
            triggerTimeMinutes: m.triggerTimeMinutes, createdAt: m.createdAt,
            lastCompletedAt: m.lastCompletedAt, active: m.active
        )
    }
}

extension WeeklyReflectionDTO {
    init(_ m: WeeklyReflection) {
        self.init(
            weekStartDate: m.weekStartDate, generatedAt: m.generatedAt,
            adherencePercent: m.adherencePercent, bestDomain: m.bestDomain,
            weakestDomain: m.weakestDomain, bestDayOfWeek: m.bestDayOfWeek,
            workoutCount: m.workoutCount, hydrationDaysMet: m.hydrationDaysMet,
            fastingDaysCompleted: m.fastingDaysCompleted,
            learningMinutesTotal: m.learningMinutesTotal,
            dominantMascotState: m.dominantMascotState,
            coachMessage: m.coachMessage, userNote: m.userNote
        )
    }
}

extension CoachMemoryDTO {
    init(_ m: CoachMemory) {
        self.init(key: m.key, value: m.value, importance: m.importance,
                  expiresAt: m.expiresAt, createdAt: m.createdAt)
    }
}

extension LapseEventDTO {
    init(_ m: LapseEvent) {
        self.init(startedAt: m.startedAt, detectedAt: m.detectedAt, severityRaw: m.severityRaw,
                  resolvedAt: m.resolvedAt, welcomeBackShown: m.welcomeBackShown)
    }
}

extension MilestoneUnlockDTO {
    init(_ m: MilestoneUnlock) {
        self.init(identifier: m.identifier, unlockedAt: m.unlockedAt,
                  celebrationShown: m.celebrationShown, milestoneTypeRaw: m.milestoneTypeRaw)
    }
}

extension AchievementDTO {
    init(_ m: Achievement) {
        self.init(identifier: m.identifier, unlockedAt: m.unlockedAt, celebrationShown: m.celebrationShown)
    }
}

extension UserPersonaDTO {
    init(_ m: UserPersona) {
        self.init(
            motivationDriverRaw: m.motivationDriverRaw,
            communicationStyleRaw: m.communicationStyleRaw,
            accountabilityPreferenceRaw: m.accountabilityPreferenceRaw,
            failureResponseRaw: m.failureResponseRaw,
            recoverySensitivityRaw: m.recoverySensitivityRaw,
            peakAlertnessRaw: m.peakAlertnessRaw,
            decisionStyleRaw: m.decisionStyleRaw,
            identityAnchorsCSV: m.identityAnchorsCSV,
            historicalAttemptsCSV: m.historicalAttemptsCSV,
            goodWeekDescription: m.goodWeekDescription,
            idealCoachLine: m.idealCoachLine,
            confidence: m.confidence,
            lastQuestionAskedAt: m.lastQuestionAskedAt,
            answeredQuestionKeysCSV: m.answeredQuestionKeysCSV
        )
    }
}

extension ScheduleGenerationRunDTO {
    init(_ m: ScheduleGenerationRun) {
        self.init(
            generatedAt: m.generatedAt, modelUsed: m.modelUsed,
            intakeJSON: m.intakeJSON, proposalJSON: m.proposalJSON,
            statusRaw: m.statusRaw, tokenUsage: m.tokenUsage,
            costEstimateCents: m.costEstimateCents
        )
    }
}

extension TokenUsageEntryDTO {
    init(_ m: TokenUsageEntry) {
        self.init(date: m.date, inputTokens: m.inputTokens, outputTokens: m.outputTokens,
                  callCount: m.callCount, lastCallAt: m.lastCallAt)
    }
}

extension FoodItemDTO {
    init(_ m: FoodItem) {
        self.init(
            id: m.id, name: m.name, brand: m.brand, barcode: m.barcode,
            source: m.source, externalID: m.externalID,
            servingSize: m.servingSize, servingUnit: m.servingUnit,
            servingsPerContainer: m.servingsPerContainer,
            calories: m.calories, protein: m.protein, carbs: m.carbs, fat: m.fat,
            fiber: m.fiber, sugar: m.sugar,
            isFavorite: m.isFavorite, lastUsed: m.lastUsed, useCount: m.useCount,
            createdAt: m.createdAt
        )
    }
}

extension FoodEntryDTO {
    init(_ m: FoodEntry) {
        self.init(
            id: m.id, date: m.date, loggedAt: m.loggedAt, meal: m.meal,
            foodID: m.foodID, servings: m.servings,
            name: m.name, brand: m.brand,
            servingSize: m.servingSize, servingUnit: m.servingUnit,
            calories: m.calories, protein: m.protein, carbs: m.carbs, fat: m.fat,
            fiber: m.fiber, sugar: m.sugar,
            healthKitSampleIDsCSV: m.healthKitSampleIDsCSV,
            healthKitSyncedAt: m.healthKitSyncedAt
        )
    }
}

extension NutritionTargetsDTO {
    init(_ m: NutritionTargets) {
        self.init(
            id: m.id, effectiveFrom: m.effectiveFrom,
            calories: m.calories, proteinGrams: m.proteinGrams,
            carbsGrams: m.carbsGrams, fatGrams: m.fatGrams,
            eatBackExerciseCalories: m.eatBackExerciseCalories,
            exerciseEatBackPercent: m.exerciseEatBackPercent,
            createdAt: m.createdAt
        )
    }
}

// MARK: - Service

@MainActor
enum JSONExportService {

    /// Encodes the full SwiftData store (excluding Keychain items and external files)
    /// into a versioned JSON payload per SECURITY.md.
    /// Version 2 (M3.7) adds ActivityArchive, DetectedPattern, PrescribedWorkout,
    /// ScheduleSuggestion, WeeklyProgram, plus expanded UserProfile fields.
    /// Later keys (InBody, saved meals, effort records and the 2026-12-17
    /// coverage pass) are optional additions that stay inside version 2, so an
    /// app build that predates them still reads a newer file.
    /// Deliberately not exported: HealthKitWriteFailure and BackgroundTaskLog,
    /// per-device diagnostics (see JSONExportImportTests coverage test).
    static func export(modelContext: ModelContext, exportedAt: Date = Date()) throws -> Data {
        let profiles = try modelContext.fetch(FetchDescriptor<UserProfile>())
        let scheduleBlocks = try modelContext.fetch(FetchDescriptor<ScheduleBlock>())
        let dailyLogs = try modelContext.fetch(FetchDescriptor<DailyLog>())
        let liftSessions = try modelContext.fetch(FetchDescriptor<LiftSession>())
        let basketball = try modelContext.fetch(FetchDescriptor<BasketballSession>())
        let swims = try modelContext.fetch(FetchDescriptor<SwimSession>())
        let labs = try modelContext.fetch(FetchDescriptor<LabDraw>())
        let wearables = try modelContext.fetch(FetchDescriptor<WearableEntry>())
        let protocols = try modelContext.fetch(FetchDescriptor<ProtocolEntry>())
        let pomodoros = try modelContext.fetch(FetchDescriptor<PomodoroSession>())
        let admins = try modelContext.fetch(FetchDescriptor<AdminTask>())
        let streaks = try modelContext.fetch(FetchDescriptor<LearningStreak>())
        let characterLogs = try modelContext.fetch(FetchDescriptor<CharacterStateLog>())
        let archives = try modelContext.fetch(FetchDescriptor<ActivityArchive>())
        let patterns = try modelContext.fetch(FetchDescriptor<DetectedPattern>())
        let prescribed = try modelContext.fetch(FetchDescriptor<PrescribedWorkout>())
        let suggestions = try modelContext.fetch(FetchDescriptor<ScheduleSuggestion>())
        let weeklyPrograms = try modelContext.fetch(FetchDescriptor<WeeklyProgram>())

        let payload = ExportPayload(
            version: 2,
            exportedAt: exportedAt,
            userProfile: profiles.first.map(UserProfileDTO.init),
            scheduleBlocks: scheduleBlocks.map(ScheduleBlockDTO.init),
            dailyLogs: dailyLogs.map(DailyLogDTO.init),
            liftSessions: liftSessions.map(LiftSessionDTO.init),
            basketballSessions: basketball.map(BasketballSessionDTO.init),
            swimSessions: swims.map(SwimSessionDTO.init),
            labDraws: labs.map(LabDrawDTO.init),
            wearableEntries: wearables.map(WearableEntryDTO.init),
            protocolEntries: protocols.map(ProtocolEntryDTO.init),
            pomodoroSessions: pomodoros.map(PomodoroSessionDTO.init),
            adminTasks: admins.map(AdminTaskDTO.init),
            learningStreaks: streaks.map(LearningStreakDTO.init),
            characterStateLogs: characterLogs.map(CharacterStateLogDTO.init),
            activityArchives: archives.map(ActivityArchiveDTO.init),
            detectedPatterns: patterns.map(DetectedPatternDTO.init),
            prescribedWorkouts: prescribed.map(PrescribedWorkoutDTO.init),
            scheduleSuggestions: suggestions.map(ScheduleSuggestionDTO.init),
            weeklyPrograms: weeklyPrograms.map(WeeklyProgramDTO.init),
            inBodyScans: try modelContext.fetch(FetchDescriptor<InBodyScan>()).map(\.values),
            savedNutritionMeals: try modelContext.fetch(FetchDescriptor<SavedMeal>()).map(SavedNutritionMealDTO.init),
            workoutEffortRecords: try modelContext.fetch(FetchDescriptor<WorkoutEffortRecord>())
                .map(WorkoutEffortRecordDTO.init),
            streakCounters: try modelContext.fetch(FetchDescriptor<StreakCounter>()).map(StreakCounterDTO.init),
            workoutEvents: try modelContext.fetch(FetchDescriptor<WorkoutEvent>()).map(WorkoutEventDTO.init),
            completionHistory: try modelContext.fetch(FetchDescriptor<CompletionHistory>())
                .map(CompletionHistoryDTO.init),
            freezeApplications: try modelContext.fetch(FetchDescriptor<FreezeApplication>())
                .map(FreezeApplicationDTO.init),
            hydrationEntries: try modelContext.fetch(FetchDescriptor<HydrationEntry>()).map(HydrationEntryDTO.init),
            coachInsights: try modelContext.fetch(FetchDescriptor<CoachInsight>()).map(CoachInsightDTO.init),
            customActivityTemplates: try modelContext.fetch(FetchDescriptor<CustomActivityTemplate>())
                .map(CustomActivityTemplateDTO.init),
            customActivitySessions: try modelContext.fetch(FetchDescriptor<CustomActivitySession>())
                .map(CustomActivitySessionDTO.init),
            implementationIntentions: try modelContext.fetch(FetchDescriptor<ImplementationIntention>())
                .map(ImplementationIntentionDTO.init),
            weeklyReflections: try modelContext.fetch(FetchDescriptor<WeeklyReflection>())
                .map(WeeklyReflectionDTO.init),
            coachMemories: try modelContext.fetch(FetchDescriptor<CoachMemory>()).map(CoachMemoryDTO.init),
            lapseEvents: try modelContext.fetch(FetchDescriptor<LapseEvent>()).map(LapseEventDTO.init),
            milestoneUnlocks: try modelContext.fetch(FetchDescriptor<MilestoneUnlock>())
                .map(MilestoneUnlockDTO.init),
            achievements: try modelContext.fetch(FetchDescriptor<Achievement>()).map(AchievementDTO.init),
            userPersonas: try modelContext.fetch(FetchDescriptor<UserPersona>()).map(UserPersonaDTO.init),
            scheduleGenerationRuns: try modelContext.fetch(FetchDescriptor<ScheduleGenerationRun>())
                .map(ScheduleGenerationRunDTO.init),
            tokenUsageEntries: try modelContext.fetch(FetchDescriptor<TokenUsageEntry>())
                .map(TokenUsageEntryDTO.init),
            foodItems: try modelContext.fetch(FetchDescriptor<FoodItem>()).map(FoodItemDTO.init),
            foodEntries: try modelContext.fetch(FetchDescriptor<FoodEntry>()).map(FoodEntryDTO.init),
            nutritionTargets: try modelContext.fetch(FetchDescriptor<NutritionTargets>())
                .map(NutritionTargetsDTO.init)
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }
}
