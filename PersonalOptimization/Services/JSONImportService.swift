import Foundation
import SwiftData
import os

enum JSONImportError: LocalizedError {
    case unsupportedVersion(Int)
    case decodingFailed(Error)

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let v): return "Export payload version \(v) is not supported"
        case .decodingFailed(let e): return "Failed to decode export payload: \(e.localizedDescription)"
        }
    }
}

@MainActor
enum JSONImportService {

    /// Export format versions restore accepts. Nonisolated so the restore
    /// screen's file summary can check a file before asking to replace data.
    nonisolated static let supportedVersions: ClosedRange<Int> = 1...2

    /// Restores a previously-exported store. Replace semantics: deletes all
    /// existing entities for each type before inserting the imported records.
    /// This is round-trip lossless when the export+import cycle is uninterrupted.
    /// On success it starts a new sync epoch, so the watch takes the restored
    /// data in place of its own.
    static func restore(data: Data, modelContext: ModelContext) throws {
        let payload: ExportPayload
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            payload = try decoder.decode(ExportPayload.self, from: data)
        } catch {
            throw JSONImportError.decodingFailed(error)
        }

        guard supportedVersions.contains(payload.version) else {
            throw JSONImportError.unsupportedVersion(payload.version)
        }

        for value in payload.inBodyScans ?? [] { try value.validate() }
        for value in payload.savedNutritionMeals ?? [] { try value.validate() }
        try modelContext.transaction {
            if payload.inBodyScans != nil { try modelContext.delete(model: InBodyScan.self) }
            if payload.workoutEffortRecords != nil { try modelContext.delete(model: WorkoutEffortRecord.self) }
            if payload.savedNutritionMeals != nil {
                try modelContext.delete(model: SavedMealItem.self)
                try modelContext.delete(model: SavedMeal.self)
            }
            try wipeCoveragePassTypes(present: payload, modelContext: modelContext)
            try wipe(modelContext: modelContext)
            try insertAll(from: payload, into: modelContext)
            try modelContext.save()
        }
        // Streak-integrity safeguard: an import file may carry two DailyLog rows
        // that collapse to the same calendar day under the user's calendar.
        // Non-destructive dedupe merges them into one canonical row so the
        // imported streak counts cannot be corrupted by duplicate-date entries.
        // MARK: try? justified - import already succeeded; a dedupe hiccup is a
        // persistence diagnostic logged inside the store, not a reason to fail
        // the whole restore.
        _ = try? DailyLogStore.forUser(modelContext: modelContext).dedupe()  // MARK: try? justified - post-import cleanup is best-effort; a failed dedupe leaves valid duplicate-tolerant data.
        Logger.persistence.info("Restore complete: \(payload.scheduleBlocks.count, privacy: .public) blocks, \(payload.dailyLogs.count, privacy: .public) logs")
        // The watch drops its copy and any change made against the old data.
        // Nil on the watch and in tests.
        PhoneSyncCoordinator.shared?.dataWasReplaced()
    }

    private static func wipe(modelContext: ModelContext) throws {
        try modelContext.delete(model: UserProfile.self)
        try modelContext.delete(model: ScheduleBlock.self)
        try modelContext.delete(model: DailyLog.self)
        try modelContext.delete(model: LiftSession.self)
        try modelContext.delete(model: LiftExercise.self)
        try modelContext.delete(model: LiftSet.self)
        try modelContext.delete(model: BasketballSession.self)
        try modelContext.delete(model: SwimSession.self)
        try modelContext.delete(model: LabDraw.self)
        try modelContext.delete(model: WearableEntry.self)
        try modelContext.delete(model: ProtocolEntry.self)
        try modelContext.delete(model: PomodoroSession.self)
        try modelContext.delete(model: AdminTask.self)
        try modelContext.delete(model: LearningStreak.self)
        try modelContext.delete(model: CharacterStateLog.self)
        // M3.7 entities. Safe-no-op when payload is version 1 (no rows to load).
        try modelContext.delete(model: ActivityArchive.self)
        try modelContext.delete(model: DetectedPattern.self)
        try modelContext.delete(model: PrescribedWorkout.self)
        try modelContext.delete(model: ScheduleSuggestion.self)
        try modelContext.delete(model: WeeklyProgram.self)
    }

    /// The 2026-12-17 coverage pass types. Each is replaced only when the
    /// backup carries its key, so an older backup leaves current rows alone
    /// (same rule as InBody scans, saved meals and effort records).
    private static func wipeCoveragePassTypes(present p: ExportPayload, modelContext: ModelContext) throws {
        if p.streakCounters != nil { try modelContext.delete(model: StreakCounter.self) }
        if p.workoutEvents != nil { try modelContext.delete(model: WorkoutEvent.self) }
        if p.completionHistory != nil { try modelContext.delete(model: CompletionHistory.self) }
        if p.freezeApplications != nil { try modelContext.delete(model: FreezeApplication.self) }
        if p.hydrationEntries != nil { try modelContext.delete(model: HydrationEntry.self) }
        if p.coachInsights != nil { try modelContext.delete(model: CoachInsight.self) }
        if p.customActivityTemplates != nil { try modelContext.delete(model: CustomActivityTemplate.self) }
        if p.customActivitySessions != nil { try modelContext.delete(model: CustomActivitySession.self) }
        if p.implementationIntentions != nil { try modelContext.delete(model: ImplementationIntention.self) }
        if p.weeklyReflections != nil { try modelContext.delete(model: WeeklyReflection.self) }
        if p.coachMemories != nil { try modelContext.delete(model: CoachMemory.self) }
        if p.lapseEvents != nil { try modelContext.delete(model: LapseEvent.self) }
        if p.milestoneUnlocks != nil { try modelContext.delete(model: MilestoneUnlock.self) }
        if p.achievements != nil { try modelContext.delete(model: Achievement.self) }
        if p.userPersonas != nil { try modelContext.delete(model: UserPersona.self) }
        if p.scheduleGenerationRuns != nil { try modelContext.delete(model: ScheduleGenerationRun.self) }
        if p.tokenUsageEntries != nil { try modelContext.delete(model: TokenUsageEntry.self) }
        if p.foodItems != nil { try modelContext.delete(model: FoodItem.self) }
        if p.foodEntries != nil { try modelContext.delete(model: FoodEntry.self) }
        if p.nutritionTargets != nil { try modelContext.delete(model: NutritionTargets.self) }
    }

    private static func insertAll(from payload: ExportPayload, into ctx: ModelContext) throws {
        for value in payload.inBodyScans ?? [] { ctx.insert(InBodyScan(values: value)) }
        for meal in payload.savedNutritionMeals ?? [] { ctx.insert(meal.model()) }
        for dto in payload.workoutEffortRecords ?? [] { ctx.insert(makeWorkoutEffortRecord(from: dto)) }
        if let p = payload.userProfile {
            ctx.insert(makeUserProfile(from: p))
        }
        for dto in payload.scheduleBlocks { ctx.insert(makeScheduleBlock(from: dto)) }
        for dto in payload.dailyLogs { ctx.insert(makeDailyLog(from: dto)) }
        for dto in payload.liftSessions { ctx.insert(makeLiftSession(from: dto)) }
        for dto in payload.basketballSessions { ctx.insert(makeBasketball(from: dto)) }
        for dto in payload.swimSessions { ctx.insert(makeSwim(from: dto)) }
        for dto in payload.labDraws { ctx.insert(makeLab(from: dto)) }
        for dto in payload.wearableEntries { ctx.insert(makeWearable(from: dto)) }
        for dto in payload.protocolEntries { ctx.insert(makeProtocol(from: dto)) }
        for dto in payload.pomodoroSessions { ctx.insert(makePomodoro(from: dto)) }
        for dto in payload.adminTasks { ctx.insert(makeAdmin(from: dto)) }
        for dto in payload.learningStreaks { ctx.insert(makeStreak(from: dto)) }
        for dto in payload.characterStateLogs { ctx.insert(makeCharacterLog(from: dto)) }
        for dto in payload.activityArchives ?? [] { ctx.insert(makeActivityArchive(from: dto)) }
        for dto in payload.detectedPatterns ?? [] { ctx.insert(makeDetectedPattern(from: dto)) }
        for dto in payload.prescribedWorkouts ?? [] { ctx.insert(makePrescribedWorkout(from: dto)) }
        for dto in payload.scheduleSuggestions ?? [] { ctx.insert(makeScheduleSuggestion(from: dto)) }
        for dto in payload.weeklyPrograms ?? [] { ctx.insert(makeWeeklyProgram(from: dto)) }
        insertCoveragePassRows(from: payload, into: ctx)
    }

    private static func insertCoveragePassRows(from p: ExportPayload, into ctx: ModelContext) {
        for dto in p.streakCounters ?? [] { ctx.insert(makeStreakCounter(from: dto)) }
        for dto in p.workoutEvents ?? [] { ctx.insert(makeWorkoutEvent(from: dto)) }
        for dto in p.completionHistory ?? [] { ctx.insert(makeCompletionHistory(from: dto)) }
        for dto in p.freezeApplications ?? [] { ctx.insert(makeFreezeApplication(from: dto)) }
        for dto in p.hydrationEntries ?? [] { ctx.insert(makeHydrationEntry(from: dto)) }
        for dto in p.coachInsights ?? [] { ctx.insert(makeCoachInsight(from: dto)) }
        for dto in p.customActivityTemplates ?? [] { ctx.insert(makeCustomActivityTemplate(from: dto)) }
        for dto in p.customActivitySessions ?? [] { ctx.insert(makeCustomActivitySession(from: dto)) }
        for dto in p.implementationIntentions ?? [] { ctx.insert(makeImplementationIntention(from: dto)) }
        for dto in p.weeklyReflections ?? [] { ctx.insert(makeWeeklyReflection(from: dto)) }
        for dto in p.coachMemories ?? [] { ctx.insert(makeCoachMemory(from: dto)) }
        for dto in p.lapseEvents ?? [] { ctx.insert(makeLapseEvent(from: dto)) }
        for dto in p.milestoneUnlocks ?? [] { ctx.insert(makeMilestoneUnlock(from: dto)) }
        for dto in p.achievements ?? [] { ctx.insert(makeAchievement(from: dto)) }
        for dto in p.userPersonas ?? [] { ctx.insert(makeUserPersona(from: dto)) }
        for dto in p.scheduleGenerationRuns ?? [] { ctx.insert(makeScheduleGenerationRun(from: dto)) }
        for dto in p.tokenUsageEntries ?? [] { ctx.insert(makeTokenUsageEntry(from: dto)) }
        for dto in p.foodItems ?? [] { ctx.insert(makeFoodItem(from: dto)) }
        for dto in p.foodEntries ?? [] { ctx.insert(makeFoodEntry(from: dto)) }
        for dto in p.nutritionTargets ?? [] { ctx.insert(makeNutritionTargets(from: dto)) }
    }

    // MARK: - DTO -> Model factories
    //
    // Internal, not private: the phone and Watch sync code (WatchChangeApplier, WatchSnapshotApplier)
    // builds replica rows from the same DTOs, so a restore and a sync can
    // never disagree on how a field maps back to a model.

    static func makeUserProfile(from d: UserProfileDTO) -> UserProfile {
        let p = UserProfile(name: d.name, dob: d.dob, sex: d.sex)
        p.heightInches = d.heightInches
        p.weightLbs = d.weightLbs
        p.timezone = d.timezone
        p.fastWindowStartHour = d.fastWindowStartHour
        p.fastWindowEndHour = d.fastWindowEndHour
        p.bottleSizeOz = d.bottleSizeOz
        p.anthropicModel = d.anthropicModel
        p.rolloutPhase = d.rolloutPhase
        p.notificationBundling = d.notificationBundling
        p.mascotEnabled = d.mascotEnabled
        p.reducedMotion = d.reducedMotion
        // M3.7 fields. Optional in v1 payloads; keep struct defaults if absent.
        if let v = d.mascotVariant { p.mascotVariant = v }
        p.primaryGoal = d.primaryGoal
        if let v = d.secondaryGoalsCSV { p.secondaryGoalsCSV = v }
        if let v = d.equipmentAccess { p.equipmentAccess = v }
        if let v = d.weeklyTrainingTargetSessions { p.weeklyTrainingTargetSessions = v }
        if let v = d.restrictionsCSV { p.restrictionsCSV = v }
        // Absent in older backups; the profile then keeps its empty blob.
        if let v = d.metadataBlob { p.metadataBlob = v }
        // 2026-12-17 coverage pass. Optional model fields take the backup's
        // value (absent means nil, the fresh profile's value anyway);
        // non-optional ones keep the model default when the key is absent.
        p.sickDayActiveUntil = d.sickDayActiveUntil
        p.travelModeActiveUntil = d.travelModeActiveUntil
        if let v = d.motivationStyle { p.motivationStyle = v }
        p.customStylePrompt = d.customStylePrompt
        if let v = d.achillesCheckInEnabled { p.achillesCheckInEnabled = v }
        if let v = d.aiQuotesEnabled { p.aiQuotesEnabled = v }
        if let v = d.onboardingCompleted { p.onboardingCompleted = v }
        if let v = d.hydrationQuickPicksOzCSV { p.hydrationQuickPicksOzCSV = v }
        p.partnerPairingCode = d.partnerPairingCode
        p.partnerPairingCodeExpiresAt = d.partnerPairingCodeExpiresAt
        p.partnerRecordID = d.partnerRecordID
        p.partnerLinkedAt = d.partnerLinkedAt
        if let v = d.partnerOptedIntoSharing { p.partnerOptedIntoSharing = v }
        p.lastRecoveryOverrideAt = d.lastRecoveryOverrideAt
        if let v = d.recoveryOverrideCountThisMonth { p.recoveryOverrideCountThisMonth = v }
        if let v = d.anchorEventsCSV { p.anchorEventsCSV = v }
        p.lastGeneratedAt = d.lastGeneratedAt
        p.lastIntakeJSON = d.lastIntakeJSON
        if let v = d.optimizationFocusesCSV { p.optimizationFocusesCSV = v }
        p.lastFocusPromptAt = d.lastFocusPromptAt
        if let v = d.travelModeFollowsDevice { p.travelModeFollowsDevice = v }
        if let v = d.sleepWindowStartHHMM { p.sleepWindowStartHHMM = v }
        if let v = d.sleepWindowEndHHMM { p.sleepWindowEndHHMM = v }
        if let v = d.dailyTokenBudget { p.dailyTokenBudget = v }
        if let v = d.apiKeyICloudSync { p.apiKeyICloudSync = v }
        if let v = d.wakeHHMM { p.wakeHHMM = v }
        if let v = d.bedtimeHHMM { p.bedtimeHHMM = v }
        if let v = d.kidDropoffHHMM { p.kidDropoffHHMM = v }
        if let v = d.kidPickupHHMM { p.kidPickupHHMM = v }
        if let v = d.trainingWindowStartHHMM { p.trainingWindowStartHHMM = v }
        if let v = d.trainingWindowEndHHMM { p.trainingWindowEndHHMM = v }
        if let v = d.preferredTrainingTimeOfDayRaw { p.preferredTrainingTimeOfDayRaw = v }
        if let v = d.learningWindowStartHHMM { p.learningWindowStartHHMM = v }
        if let v = d.learningWindowEndHHMM { p.learningWindowEndHHMM = v }
        return p
    }

    // MARK: - Coverage pass factories (2026-12-17)
    //
    // Raw strings are written back as exported, so a value this build does not
    // know (written by a newer build) survives a restore instead of collapsing
    // to the enum's fallback. Timestamps that a model init stamps with Date()
    // are overwritten with the exported value.

    static func makeStreakCounter(from d: StreakCounterDTO) -> StreakCounter {
        let c = StreakCounter(domain: StreakDomain(rawValue: d.domain) ?? .workout)
        c.domain = d.domain
        c.currentStreak = d.currentStreak
        c.longestStreak = d.longestStreak
        c.lastCompletedDate = d.lastCompletedDate
        c.freezesAvailable = d.freezesAvailable
        c.freezesUsedThisMonth = d.freezesUsedThisMonth
        c.freezeMonthAnchor = d.freezeMonthAnchor
        return c
    }

    static func makeWorkoutEvent(from d: WorkoutEventDTO) -> WorkoutEvent {
        let e = WorkoutEvent(
            date: d.date,
            completed: d.completed,
            source: WorkoutEventSource(rawValue: d.source) ?? .lift,
            sourceID: d.sourceID,
            hkWorkoutUUID: d.hkWorkoutUUID
        )
        e.source = d.source
        return e
    }

    static func makeCompletionHistory(from d: CompletionHistoryDTO) -> CompletionHistory {
        let h = CompletionHistory(domain: StreakDomain(rawValue: d.domain) ?? .workout, timestamp: d.timestamp)
        h.domain = d.domain
        return h
    }

    static func makeFreezeApplication(from d: FreezeApplicationDTO) -> FreezeApplication {
        let f = FreezeApplication(domain: StreakDomain(rawValue: d.domain) ?? .workout, date: d.date)
        f.domain = d.domain
        return f
    }

    static func makeHydrationEntry(from d: HydrationEntryDTO) -> HydrationEntry {
        let h = HydrationEntry(date: d.date, amountOz: d.amountOz, note: d.note)
        h.beverageTypeRaw = d.beverageTypeRaw
        return h
    }

    static func makeCoachInsight(from d: CoachInsightDTO) -> CoachInsight {
        let i = CoachInsight(
            generatedAt: d.generatedAt,
            insightText: d.insightText,
            contextSummary: d.contextSummary,
            tokenUsage: d.tokenUsage,
            refreshCount: d.refreshCount
        )
        i.userInteractionRaw = d.userInteractionRaw
        return i
    }

    static func makeCustomActivityTemplate(from d: CustomActivityTemplateDTO) -> CustomActivityTemplate {
        let t = CustomActivityTemplate(
            name: d.name,
            systemImageName: d.systemImageName,
            defaultDurationMinutes: d.defaultDurationMinutes,
            trackDistance: d.trackDistance,
            notes: d.notes
        )
        t.createdAt = d.createdAt
        t.archived = d.archived
        return t
    }

    static func makeCustomActivitySession(from d: CustomActivitySessionDTO) -> CustomActivitySession {
        let s = CustomActivitySession(
            date: d.date,
            templateName: d.templateName,
            durationMinutes: d.durationMinutes,
            distanceMeters: d.distanceMeters,
            intensity: d.intensity,
            notes: d.notes
        )
        s.avgHR = d.avgHR
        s.caloriesKcal = d.caloriesKcal
        s.templateID = d.templateID
        return s
    }

    static func makeImplementationIntention(from d: ImplementationIntentionDTO) -> ImplementationIntention {
        let i = ImplementationIntention(
            trigger: d.trigger,
            triggerType: TriggerType(rawValue: d.triggerTypeRaw) ?? .afterEvent,
            action: d.action,
            triggerTimeMinutes: d.triggerTimeMinutes
        )
        i.triggerTypeRaw = d.triggerTypeRaw
        i.scheduleBlockUUIDString = d.scheduleBlockUUIDString
        i.createdAt = d.createdAt
        i.lastCompletedAt = d.lastCompletedAt
        i.active = d.active
        return i
    }

    static func makeWeeklyReflection(from d: WeeklyReflectionDTO) -> WeeklyReflection {
        WeeklyReflection(
            weekStartDate: d.weekStartDate,
            generatedAt: d.generatedAt,
            adherencePercent: d.adherencePercent,
            bestDomain: d.bestDomain,
            weakestDomain: d.weakestDomain,
            bestDayOfWeek: d.bestDayOfWeek,
            workoutCount: d.workoutCount,
            hydrationDaysMet: d.hydrationDaysMet,
            fastingDaysCompleted: d.fastingDaysCompleted,
            learningMinutesTotal: d.learningMinutesTotal,
            dominantMascotState: d.dominantMascotState,
            coachMessage: d.coachMessage,
            userNote: d.userNote
        )
    }

    /// The init clamps importance to 1...5, the range every stored row
    /// already holds.
    static func makeCoachMemory(from d: CoachMemoryDTO) -> CoachMemory {
        let m = CoachMemory(key: d.key, value: d.value, importance: d.importance, expiresAt: d.expiresAt)
        m.createdAt = d.createdAt
        return m
    }

    static func makeLapseEvent(from d: LapseEventDTO) -> LapseEvent {
        let e = LapseEvent(
            startedAt: d.startedAt,
            detectedAt: d.detectedAt,
            severity: LapseSeverity(rawValue: d.severityRaw) ?? .soft
        )
        e.severityRaw = d.severityRaw
        e.resolvedAt = d.resolvedAt
        e.welcomeBackShown = d.welcomeBackShown
        return e
    }

    static func makeMilestoneUnlock(from d: MilestoneUnlockDTO) -> MilestoneUnlock {
        let m = MilestoneUnlock(
            identifier: d.identifier,
            milestoneType: MilestoneType(rawValue: d.milestoneTypeRaw) ?? .streakDays,
            unlockedAt: d.unlockedAt
        )
        m.milestoneTypeRaw = d.milestoneTypeRaw
        m.celebrationShown = d.celebrationShown
        return m
    }

    static func makeAchievement(from d: AchievementDTO) -> Achievement {
        let a = Achievement(identifier: d.identifier, unlockedAt: d.unlockedAt)
        a.celebrationShown = d.celebrationShown
        return a
    }

    static func makeUserPersona(from d: UserPersonaDTO) -> UserPersona {
        let p = UserPersona()
        p.motivationDriverRaw = d.motivationDriverRaw
        p.communicationStyleRaw = d.communicationStyleRaw
        p.accountabilityPreferenceRaw = d.accountabilityPreferenceRaw
        p.failureResponseRaw = d.failureResponseRaw
        p.recoverySensitivityRaw = d.recoverySensitivityRaw
        p.peakAlertnessRaw = d.peakAlertnessRaw
        p.decisionStyleRaw = d.decisionStyleRaw
        p.identityAnchorsCSV = d.identityAnchorsCSV
        p.historicalAttemptsCSV = d.historicalAttemptsCSV
        p.goodWeekDescription = d.goodWeekDescription
        p.idealCoachLine = d.idealCoachLine
        p.confidence = d.confidence
        p.lastQuestionAskedAt = d.lastQuestionAskedAt
        p.answeredQuestionKeysCSV = d.answeredQuestionKeysCSV
        return p
    }

    static func makeScheduleGenerationRun(from d: ScheduleGenerationRunDTO) -> ScheduleGenerationRun {
        let r = ScheduleGenerationRun(
            generatedAt: d.generatedAt,
            modelUsed: d.modelUsed,
            intakeJSON: d.intakeJSON,
            proposalJSON: d.proposalJSON,
            tokenUsage: d.tokenUsage,
            costEstimateCents: d.costEstimateCents
        )
        r.statusRaw = d.statusRaw
        return r
    }

    static func makeTokenUsageEntry(from d: TokenUsageEntryDTO) -> TokenUsageEntry {
        TokenUsageEntry(
            date: d.date,
            inputTokens: d.inputTokens,
            outputTokens: d.outputTokens,
            callCount: d.callCount,
            lastCallAt: d.lastCallAt
        )
    }

    static func makeFoodItem(from d: FoodItemDTO) -> FoodItem {
        let f = FoodItem(
            name: d.name,
            brand: d.brand,
            barcode: d.barcode,
            externalID: d.externalID,
            servingSize: d.servingSize,
            servingUnit: d.servingUnit,
            servingsPerContainer: d.servingsPerContainer,
            calories: d.calories,
            protein: d.protein,
            carbs: d.carbs,
            fat: d.fat,
            fiber: d.fiber,
            sugar: d.sugar,
            createdAt: d.createdAt
        )
        f.id = d.id
        f.source = d.source
        f.isFavorite = d.isFavorite
        f.lastUsed = d.lastUsed
        f.useCount = d.useCount
        return f
    }

    /// FoodEntry's only init copies a snapshot from a FoodItem. An uninserted
    /// FoodItem carries the exported snapshot in (same adapter approach as
    /// NutritionPortion.foodSnapshot); it is never inserted, so no catalog row
    /// appears. Every field is then set from the backup.
    static func makeFoodEntry(from d: FoodEntryDTO) -> FoodEntry {
        let snapshot = FoodItem(
            name: d.name, brand: d.brand, servingSize: d.servingSize, servingUnit: d.servingUnit,
            calories: d.calories, protein: d.protein, carbs: d.carbs, fat: d.fat,
            fiber: d.fiber, sugar: d.sugar
        )
        let e = FoodEntry(
            date: d.date,
            loggedAt: d.loggedAt,
            meal: MealSlot(rawValue: d.meal) ?? .snack,
            food: snapshot,
            servings: d.servings
        )
        e.id = d.id
        e.meal = d.meal
        e.foodID = d.foodID
        e.healthKitSampleIDsCSV = d.healthKitSampleIDsCSV
        e.healthKitSyncedAt = d.healthKitSyncedAt
        return e
    }

    static func makeNutritionTargets(from d: NutritionTargetsDTO) -> NutritionTargets {
        let t = NutritionTargets(
            effectiveFrom: d.effectiveFrom,
            values: NutritionTargetValues(calories: d.calories,
                                          proteinGrams: d.proteinGrams,
                                          carbsGrams: d.carbsGrams,
                                          fatGrams: d.fatGrams,
                                          eatBackExerciseCalories: d.eatBackExerciseCalories,
                                          exerciseEatBackPercent: d.exerciseEatBackPercent),
            createdAt: d.createdAt
        )
        t.id = d.id
        return t
    }

    // MARK: - SchemaV14 factories

    /// Restores a record as exported. Unknown kinds fall back to the model's
    /// defaults and the zone list is normalized to five non-negative values.
    static func makeWorkoutEffortRecord(from d: WorkoutEffortRecordDTO) -> WorkoutEffortRecord {
        let record = WorkoutEffortRecord(
            activity: WorkoutEffortActivity(rawValue: d.activityRaw) ?? .other,
            origin: WorkoutEffortOrigin(rawValue: d.originRaw) ?? .phone,
            startDate: d.startDate,
            endDate: d.endDate,
            title: d.title,
            createdAt: d.createdAt
        )
        record.id = d.id
        record.sessionRef = d.sessionRef
        record.hkWorkoutUUID = d.hkWorkoutUUID
        record.durationSeconds = max(0, d.durationSeconds)
        record.activeKcal = d.activeKcal
        record.avgHR = d.avgHR
        record.maxHR = d.maxHR
        record.zoneSecondsCSV = WorkoutEffortRecord.zoneCSV(WorkoutEffortRecord.parseZoneCSV(d.zoneSecondsCSV))
        record.userEffort = d.userEffort
        record.estimatedEffort = d.estimatedEffort
        record.load = max(0, d.load)
        record.loadBasis = WorkoutEffortLoadBasis(rawValue: d.loadBasisRaw) ?? .activityDefault
        record.supersededAt = d.supersededAt
        return record
    }

    // MARK: - M3.7 factories

    static func makeActivityArchive(from d: ActivityArchiveDTO) -> ActivityArchive {
        let a = ActivityArchive(date: d.date)
        a.workoutVolumeTotal = d.workoutVolumeTotal
        a.workoutCount = d.workoutCount
        a.fastingHours = d.fastingHours
        a.hydrationOz = d.hydrationOz
        a.learningMinutes = d.learningMinutes
        a.dominantMascotState = d.dominantMascotState
        a.masterMetric = d.masterMetric
        a.stepsHK = d.stepsHK
        a.activeCaloriesHK = d.activeCaloriesHK
        a.exerciseMinutesHK = d.exerciseMinutesHK
        a.sleepMinutesHK = d.sleepMinutesHK
        a.hrvAvgHK = d.hrvAvgHK
        a.restingHRHK = d.restingHRHK
        return a
    }

    static func makeDetectedPattern(from d: DetectedPatternDTO) -> DetectedPattern {
        let type = PatternType(rawValue: d.patternTypeRaw) ?? .scheduleDrift
        let p = DetectedPattern(
            detectedAt: d.detectedAt,
            patternType: type,
            confidence: d.confidence,
            summary: d.summary,
            detail: d.detail,
            actionableSuggestion: d.actionableSuggestion
        )
        p.dismissed = d.dismissed
        p.snoozedUntil = d.snoozedUntil
        return p
    }

    static func makePrescribedWorkout(from d: PrescribedWorkoutDTO) -> PrescribedWorkout {
        let type = PrescribedWorkoutType(rawValue: d.workoutTypeRaw) ?? .rest
        let pw = PrescribedWorkout(
            generatedAt: d.generatedAt,
            forDate: d.forDate,
            workoutType: type,
            template: d.template,
            rationale: d.rationale,
            tokenUsage: d.tokenUsage,
            modelUsed: d.modelUsed
        )
        pw.statusRaw = d.statusRaw
        pw.sessionUUIDString = d.sessionUUIDString
        if let v = d.creativeTitle { pw.creativeTitle = v }
        return pw
    }

    static func makeScheduleSuggestion(from d: ScheduleSuggestionDTO) -> ScheduleSuggestion {
        let type = ScheduleSuggestionChangeType(rawValue: d.changeTypeRaw) ?? .shiftBlock
        let s = ScheduleSuggestion(
            generatedAt: d.generatedAt,
            summary: d.summary,
            detail: d.detail,
            changeType: type,
            changePayload: d.changePayload,
            rationaleData: d.rationaleData
        )
        s.statusRaw = d.statusRaw
        s.snoozedUntil = d.snoozedUntil
        return s
    }

    static func makeWeeklyProgram(from d: WeeklyProgramDTO) -> WeeklyProgram {
        let wp = WeeklyProgram(
            weekStartDate: d.weekStartDate,
            generatedAt: d.generatedAt,
            programJSON: d.programJSON,
            coachNarrative: d.coachNarrative,
            tokenUsage: d.tokenUsage,
            modelUsed: d.modelUsed
        )
        wp.statusRaw = d.statusRaw
        return wp
    }

    static func makeScheduleBlock(from d: ScheduleBlockDTO) -> ScheduleBlock {
        let blockType = BlockType(rawValue: d.typeRaw) ?? .other
        let b = ScheduleBlock(
            dayOfWeek: d.dayOfWeek, startTime: d.startTime, endTime: d.endTime,
            activity: d.activity, type: blockType, module: d.module
        )
        b.isOverride = d.isOverride
        b.overrideDate = d.overrideDate
        if let v = d.isCustom { b.isCustom = v }
        b.anchorEvent = d.anchorEvent
        b.anchorOffsetMinutes = d.anchorOffsetMinutes
        return b
    }

    static func makeDailyLog(from d: DailyLogDTO, calendar: Calendar = .current) -> DailyLog {
        let l = DailyLog(date: d.date, calendar: calendar)
        l.fastStart = d.fastStart
        l.fastEnd = d.fastEnd
        l.fastBrokeEarly = d.fastBrokeEarly
        l.fastBreakReason = d.fastBreakReason
        l.waterOz = d.waterOz
        l.electrolyteSessions = d.electrolyteSessions
        l.japaneseMinutes = d.japaneseMinutes
        l.guitarMinutes = d.guitarMinutes
        l.courseworkMinutes = d.courseworkMinutes
        l.subjectiveEnergy = d.subjectiveEnergy
        l.achillesPain = d.achillesPain
        l.sleepHours = d.sleepHours
        l.restingHR = d.restingHR
        l.hrvRmssd = d.hrvRmssd
        l.weightLbs = d.weightLbs
        l.notes = d.notes
        // 2026-12-17 coverage pass. Absent in older backups: nil (or 0 for
        // musicMinutes), which is what a fresh row holds.
        if let v = d.musicMinutes { l.musicMinutes = v }
        l.respiratoryRate = d.respiratoryRate
        l.oxygenSaturationPercent = d.oxygenSaturationPercent
        l.bodyFatPercentage = d.bodyFatPercentage
        l.leanBodyMassLbs = d.leanBodyMassLbs
        l.heartRateRecovery1minBpm = d.heartRateRecovery1minBpm
        l.appleExerciseMinutes = d.appleExerciseMinutes
        l.appleStandHours = d.appleStandHours
        l.distanceMeters = d.distanceMeters
        l.environmentalAudioDb = d.environmentalAudioDb
        l.wristTemperatureCelsius = d.wristTemperatureCelsius
        l.mindfulMinutes = d.mindfulMinutes
        l.dietaryKcal = d.dietaryKcal
        l.dietaryProteinG = d.dietaryProteinG
        l.dietaryCarbsG = d.dietaryCarbsG
        l.dietaryFatG = d.dietaryFatG
        l.caffeineMg = d.caffeineMg
        l.timeInDaylightMinutes = d.timeInDaylightMinutes
        l.stepCount = d.stepCount
        l.activeEnergyBurnedKcal = d.activeEnergyBurnedKcal
        l.healthKitSyncedAt = d.healthKitSyncedAt
        l.metadataBlob = d.metadataBlob
        l.supersededAt = d.supersededAt
        return l
    }

    static func makeLiftSession(from d: LiftSessionDTO) -> LiftSession {
        let session = LiftSession(date: d.date, template: d.template)
        session.sessionID = d.sessionID ?? session.sessionID
        session.totalVolumeLbs = d.totalVolumeLbs
        session.durationMinutes = d.durationMinutes
        session.avgHR = d.avgHR
        session.notes = d.notes
        var exercises: [LiftExercise] = []
        for ed in d.exercises {
            let e = LiftExercise(name: ed.name, orderIndex: ed.orderIndex, isCustom: ed.isCustom ?? false)
            e.rpe = ed.rpe
            e.progressionSets = ed.progressionSets ?? 3
            e.progressionLowerReps = ed.progressionLowerReps ?? 10
            e.progressionUpperReps = ed.progressionUpperReps ?? 15
            var sets: [LiftSet] = []
            for sd in ed.sets {
                let s = LiftSet(weightLbs: sd.weightLbs, reps: sd.reps, orderIndex: sd.orderIndex)
                s.restSeconds = sd.restSeconds
                s.repsInReserve = sd.repsInReserve
                sets.append(s)
            }
            e.sets = sets
            exercises.append(e)
        }
        session.exercises = exercises
        return session
    }

    static func makeBasketball(from d: BasketballSessionDTO) -> BasketballSession {
        let s = BasketballSession(date: d.date, startTime: d.startTime, endTime: d.endTime)
        s.avgHR = d.avgHR
        s.maxHR = d.maxHR
        s.hrZoneMinutes = d.hrZoneMinutes
        s.hydrationOz = d.hydrationOz
        s.achillesPostScore = d.achillesPostScore
        s.notes = d.notes
        return s
    }

    static func makeSwim(from d: SwimSessionDTO) -> SwimSession {
        let s = SwimSession(date: d.date, poolLengthMeters: d.poolLengthMeters)
        s.laps = d.laps
        s.totalMeters = d.totalMeters
        s.durationMinutes = d.durationMinutes
        s.avgHR = d.avgHR
        s.location = d.location
        if let v = d.waterTypeRaw { s.waterTypeRaw = v }
        return s
    }

    static func makeLab(from d: LabDrawDTO) -> LabDraw {
        let l = LabDraw(date: d.date, values: d.values)
        l.notes = d.notes
        l.sourcePdfFilename = d.sourcePdfFilename
        return l
    }

    static func makeWearable(from d: WearableEntryDTO) -> WearableEntry {
        let w = WearableEntry(date: d.date, source: d.source)
        w.metrics = d.metrics
        w.notes = d.notes
        return w
    }

    static func makeProtocol(from d: ProtocolEntryDTO) -> ProtocolEntry {
        let p = ProtocolEntry(date: d.date, category: d.category, title: d.title)
        p.notes = d.notes
        p.dose = d.dose
        p.retestDate = d.retestDate
        p.completed = d.completed
        p.completedAt = d.completedAt
        return p
    }

    static func makePomodoro(from d: PomodoroSessionDTO) -> PomodoroSession {
        let s = PomodoroSession(date: d.date, courseTag: d.courseTag,
                                workMinutes: d.workMinutes, breakMinutes: d.breakMinutes)
        s.completedCycles = d.completedCycles
        s.notes = d.notes
        return s
    }

    static func makeAdmin(from d: AdminTaskDTO) -> AdminTask {
        let a = AdminTask(title: d.title, category: d.category)
        a.dueDate = d.dueDate
        a.completed = d.completed
        a.completedAt = d.completedAt
        a.notes = d.notes
        a.createdAt = d.createdAt
        return a
    }

    static func makeStreak(from d: LearningStreakDTO) -> LearningStreak {
        let s = LearningStreak(module: d.module)
        s.currentStreak = d.currentStreak
        s.longestStreak = d.longestStreak
        s.lastCompletedDate = d.lastCompletedDate
        s.totalMinutesAllTime = d.totalMinutesAllTime
        return s
    }

    static func makeCharacterLog(from d: CharacterStateLogDTO) -> CharacterStateLog {
        let state = CharacterState(rawValue: d.stateRaw) ?? .neutral
        let log = CharacterStateLog(timestamp: d.timestamp, state: state, triggerReason: d.triggerReason)
        log.durationSeconds = d.durationSeconds
        return log
    }
}
