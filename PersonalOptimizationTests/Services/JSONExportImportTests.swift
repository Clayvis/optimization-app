import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class JSONExportImportTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
    }

    override func tearDown() async throws {
        context = nil
        container = nil
        try await super.tearDown()
    }

    func test_export_emptyStore_produces_valid_JSON_with_currentVersion() throws {
        let data = try JSONExportService.export(modelContext: context)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(ExportPayload.self, from: data)
        XCTAssertEqual(payload.version, 2, "M3.7 bumps export to version 2")
        XCTAssertNil(payload.userProfile)
        XCTAssertTrue(payload.scheduleBlocks.isEmpty)
        XCTAssertTrue(payload.dailyLogs.isEmpty)
        XCTAssertTrue((payload.activityArchives ?? []).isEmpty, "Empty store has no archives")
        // Current exports always write the coverage-pass keys, empty or not, so
        // a restore of this file replaces those types.
        XCTAssertEqual(payload.foodEntries, [])
        XCTAssertEqual(payload.userPersonas, [])
        XCTAssertEqual(payload.streakCounters, [])
    }

    func test_roundtrip_preserves_M3_7_entities() throws {
        let day = Calendar(identifier: .gregorian).startOfDay(for: Date())

        let archive = ActivityArchive(date: day)
        archive.workoutVolumeTotal = 12_400
        archive.workoutCount = 1
        archive.fastingHours = 16
        archive.hydrationOz = 100
        archive.learningMinutes = 45
        archive.dominantMascotState = "proud"
        archive.masterMetric = 0.85
        archive.stepsHK = 9_000
        context.insert(archive)

        let pattern = DetectedPattern(
            detectedAt: day,
            patternType: .volumeDecline,
            confidence: 0.65,
            summary: "Lift volume down 35% vs prior week.",
            detail: "Last 7d: 200 lb/day. Prior 7d: 1000 lb/day.",
            actionableSuggestion: "Deload."
        )
        context.insert(pattern)

        let prescribed = PrescribedWorkout(
            generatedAt: Date(),
            forDate: day,
            workoutType: .liftA,
            template: "{\"sets\":[{\"name\":\"Squat\",\"reps\":5,\"weight\":225}]}",
            rationale: "You hit a fresh PR last week — push.",
            tokenUsage: 800
        )
        prescribed.statusRaw = PrescribedWorkoutStatus.suggested.rawValue
        context.insert(prescribed)

        let suggestion = ScheduleSuggestion(
            generatedAt: Date(),
            summary: "Shift Wed lift to Thu.",
            detail: "Pattern shows you've moved the lift 4 weeks running.",
            changeType: .shiftBlock,
            changePayload: "{\"from\":3,\"to\":4}",
            rationaleData: "schedule_drift confidence 0.8"
        )
        context.insert(suggestion)

        let weekly = WeeklyProgram(
            weekStartDate: day,
            generatedAt: Date(),
            programJSON: "{\"mon\":\"lift_a\",\"tue\":\"basketball\"}",
            coachNarrative: "Build a strength base this week.",
            tokenUsage: 1200
        )
        context.insert(weekly)

        let profile = UserProfile(name: "Clay")
        profile.mascotVariant = "ninja_male"
        profile.primaryGoal = "build muscle"
        profile.equipmentAccess = "gym"
        profile.weeklyTrainingTargetSessions = 5
        context.insert(profile)
        try context.save()

        let data = try JSONExportService.export(modelContext: context)
        try JSONImportService.restore(data: data, modelContext: context)

        let archives = try context.fetch(FetchDescriptor<ActivityArchive>())
        XCTAssertEqual(archives.count, 1)
        XCTAssertEqual(archives.first?.dominantMascotState, "proud")
        XCTAssertEqual(archives.first?.masterMetric ?? 0, 0.85, accuracy: 0.001)

        let patterns = try context.fetch(FetchDescriptor<DetectedPattern>())
        XCTAssertEqual(patterns.count, 1)
        XCTAssertEqual(patterns.first?.patternType, .volumeDecline)

        let pws = try context.fetch(FetchDescriptor<PrescribedWorkout>())
        XCTAssertEqual(pws.count, 1)
        XCTAssertEqual(pws.first?.workoutType, .liftA)
        XCTAssertEqual(pws.first?.tokenUsage, 800)

        let suggestions = try context.fetch(FetchDescriptor<ScheduleSuggestion>())
        XCTAssertEqual(suggestions.count, 1)
        XCTAssertEqual(suggestions.first?.changeType, .shiftBlock)

        let weeklies = try context.fetch(FetchDescriptor<WeeklyProgram>())
        XCTAssertEqual(weeklies.count, 1)
        XCTAssertEqual(weeklies.first?.tokenUsage, 1200)

        let profiles = try context.fetch(FetchDescriptor<UserProfile>())
        XCTAssertEqual(profiles.first?.mascotVariant, "ninja_male")
        XCTAssertEqual(profiles.first?.primaryGoal, "build muscle")
        XCTAssertEqual(profiles.first?.weeklyTrainingTargetSessions, 5)
    }

    func test_roundtrip_preservesUserProfileScheduleAndDailyLog() throws {
        // Seed
        let profile = UserProfile(name: "Clay", dob: Date(timeIntervalSince1970: 764985600), sex: "male")
        profile.timezone = "Asia/Tokyo"
        profile.bottleSizeOz = 28
        context.insert(profile)

        try ScheduleSeed.seedIfNeeded(modelContext: context, bundle: ScheduleSeedTests.resourceBundle())

        let log = DailyLog(date: Date(timeIntervalSince1970: 1_762_300_000))
        log.waterOz = 96
        log.electrolyteSessions = 2
        log.japaneseMinutes = 30
        log.subjectiveEnergy = 8
        context.insert(log)

        try context.save()

        let exported = try JSONExportService.export(modelContext: context)

        // Wipe + restore using import
        try JSONImportService.restore(data: exported, modelContext: context)

        let profiles = try context.fetch(FetchDescriptor<UserProfile>())
        XCTAssertEqual(profiles.count, 1)
        XCTAssertEqual(profiles.first?.name, "Clay")
        XCTAssertEqual(profiles.first?.bottleSizeOz, 28)

        let blocks = try context.fetch(FetchDescriptor<ScheduleBlock>())
        XCTAssertEqual(blocks.count, 39)

        let logs = try context.fetch(FetchDescriptor<DailyLog>())
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.waterOz, 96)
        XCTAssertEqual(logs.first?.subjectiveEnergy, 8)
    }

    func test_roundtrip_preservesLiftSessionWithExercisesAndSets() throws {
        let session = LiftSession(date: Date(timeIntervalSince1970: 1_762_300_000), template: "Lift A")
        session.totalVolumeLbs = 12500
        session.durationMinutes = 75
        let squat = LiftExercise(name: "Squat", orderIndex: 0)
        squat.rpe = 8
        squat.sets = [
            LiftSet(weightLbs: 225, reps: 5, orderIndex: 0),
            LiftSet(weightLbs: 245, reps: 3, orderIndex: 1)
        ]
        session.exercises = [squat]
        context.insert(session)
        try context.save()

        let data = try JSONExportService.export(modelContext: context)
        try JSONImportService.restore(data: data, modelContext: context)

        let restored = try context.fetch(FetchDescriptor<LiftSession>())
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.totalVolumeLbs, 12500)
        XCTAssertEqual(restored.first?.exercises?.count, 1)
        XCTAssertEqual(restored.first?.exercises?.first?.sets?.count, 2)
        let sets = (restored.first?.exercises?.first?.sets ?? []).sorted { $0.orderIndex < $1.orderIndex }
        XCTAssertEqual(sets.first?.weightLbs, 225)
        XCTAssertEqual(sets.first?.reps, 5)
        XCTAssertEqual(sets.last?.weightLbs, 245)
    }

    func test_roundtrip_preservesLabDrawValuesDictionary() throws {
        let lab = LabDraw(date: Date(timeIntervalSince1970: 1_762_300_000),
                          values: ["glucose": 100, "tsh": 0.425, "creatinine": 1.15])
        lab.sourcePdfFilename = "DOD-Q4-2025.pdf"
        context.insert(lab)
        try context.save()

        let data = try JSONExportService.export(modelContext: context)
        try JSONImportService.restore(data: data, modelContext: context)

        let restored = try context.fetch(FetchDescriptor<LabDraw>())
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.values["glucose"], 100)
        XCTAssertEqual(restored.first?.values["tsh"], 0.425)
        XCTAssertEqual(restored.first?.values["creatinine"], 1.15)
        XCTAssertEqual(restored.first?.sourcePdfFilename, "DOD-Q4-2025.pdf")
    }

    // MARK: - SchemaV14 effort records

    private func makeEffortRecord(start: Date, origin: WorkoutEffortOrigin) -> WorkoutEffortRecord {
        let record = WorkoutEffortRecord(activity: .basketball, origin: origin, startDate: start,
                                         endDate: start.addingTimeInterval(3600), title: "Pickup",
                                         createdAt: start)
        record.sessionRef = "session-1"
        record.hkWorkoutUUID = UUID().uuidString
        record.activeKcal = 640
        record.avgHR = 151
        record.maxHR = 182
        record.zoneSeconds = [300, 600, 1200, 900, 600]
        record.userEffort = 8
        record.estimatedEffort = 7
        record.load = 480
        record.loadBasis = .userEffort
        return record
    }

    func test_roundtrip_preservesWorkoutEffortRecordsIncludingSuperseded() throws {
        let start = Date(timeIntervalSince1970: 1_765_670_400)
        let live = makeEffortRecord(start: start, origin: .watch)
        let superseded = makeEffortRecord(start: start, origin: .healthImport)
        superseded.supersededAt = start.addingTimeInterval(7200)
        context.insert(live)
        context.insert(superseded)
        try context.save()
        let liveID = live.id

        let data = try JSONExportService.export(modelContext: context)
        try JSONImportService.restore(data: data, modelContext: context)

        let restored = try context.fetch(FetchDescriptor<WorkoutEffortRecord>())
        XCTAssertEqual(restored.count, 2, "Superseded rows are part of a lossless backup")
        let kept = try XCTUnwrap(restored.first { $0.id == liveID })
        XCTAssertEqual(kept.origin, .watch)
        XCTAssertEqual(kept.activity, .basketball)
        XCTAssertEqual(kept.title, "Pickup")
        XCTAssertEqual(kept.sessionRef, "session-1")
        XCTAssertEqual(kept.activeKcal, 640)
        XCTAssertEqual(kept.avgHR, 151)
        XCTAssertEqual(kept.maxHR, 182)
        XCTAssertEqual(kept.zoneSeconds, [300, 600, 1200, 900, 600])
        XCTAssertEqual(kept.userEffort, 8)
        XCTAssertEqual(kept.estimatedEffort, 7)
        XCTAssertEqual(kept.load, 480)
        XCTAssertEqual(kept.loadBasis, .userEffort)
        XCTAssertEqual(kept.durationSeconds, 3600)
        XCTAssertNil(kept.supersededAt)
        XCTAssertEqual(restored.filter { $0.supersededAt != nil }.count, 1)
    }

    func test_import_olderBackupWithoutEffortRecordsStillRestores() throws {
        let start = Date(timeIntervalSince1970: 1_765_670_400)
        context.insert(UserProfile(name: "Before V14"))
        try context.save()
        let data = try JSONExportService.export(modelContext: context)
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(json["workoutEffortRecords"], "Current exports carry the key")
        json.removeValue(forKey: "workoutEffortRecords")
        let olderBackup = try JSONSerialization.data(withJSONObject: json)

        // A record logged after the backup was taken.
        context.insert(makeEffortRecord(start: start, origin: .phone))
        try context.save()

        try JSONImportService.restore(data: olderBackup, modelContext: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<UserProfile>()).first?.name, "Before V14")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEffortRecord>()), 1,
                       "A backup without the key leaves current effort records alone")
    }

    func test_import_unsupportedVersion_throws() throws {
        let bogus = #"{"version":99,"exportedAt":"2026-01-01T00:00:00Z","scheduleBlocks":[],"dailyLogs":[],"liftSessions":[],"basketballSessions":[],"swimSessions":[],"labDraws":[],"wearableEntries":[],"protocolEntries":[],"pomodoroSessions":[],"adminTasks":[],"learningStreaks":[],"characterStateLogs":[]}"#
        let data = bogus.data(using: .utf8)!
        XCTAssertThrowsError(try JSONImportService.restore(data: data, modelContext: context)) { error in
            guard case JSONImportError.unsupportedVersion(99) = error else {
                XCTFail("Expected unsupportedVersion(99), got \(error)")
                return
            }
        }
    }

    func test_import_malformedJSON_throwsDecodingFailed() throws {
        let bogus = "not json".data(using: .utf8)!
        XCTAssertThrowsError(try JSONImportService.restore(data: bogus, modelContext: context)) { error in
            guard case JSONImportError.decodingFailed = error else {
                XCTFail("Expected decodingFailed, got \(error)")
                return
            }
        }
    }

    // MARK: - Profile metadata

    /// The fasting plan and InBody focus live in UserProfile.metadataBlob;
    /// a backup used to drop them.
    func test_roundtrip_preservesProfileMetadataBlob() throws {
        let profile = UserProfile(name: "Metadata")
        let plan = FastingPlan(enabled: true, startMinute: 21 * 60 + 30, lengthMinutes: 18 * 60, trainsFasted: true)
        plan.write(to: profile)
        profile.setMetadata("inbody.focus", value: ["mode": "recomp"])
        context.insert(profile)
        try context.save()
        let blobBefore = try XCTUnwrap(profile.metadataBlob)

        let exported = try JSONExportService.export(modelContext: context)
        try JSONImportService.restore(data: exported, modelContext: context)

        let restored = try XCTUnwrap(try context.fetch(FetchDescriptor<UserProfile>()).first)
        XCTAssertEqual(restored.metadataBlob, blobBefore)
        XCTAssertEqual(FastingPlan.read(from: restored), plan)
        XCTAssertEqual(restored.metadata("inbody.focus", as: [String: String].self), ["mode": "recomp"])
    }

    func test_import_backupWithoutMetadataBlobStillRestores() throws {
        let profile = UserProfile(name: "No blob")
        profile.setMetadata("fasting.lengthMinutes", value: 18 * 60)
        context.insert(profile)
        try context.save()
        let data = try JSONExportService.export(modelContext: context)
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var profileJSON = try XCTUnwrap(json["userProfile"] as? [String: Any])
        XCTAssertNotNil(profileJSON["metadataBlob"], "Current exports carry the blob")
        profileJSON.removeValue(forKey: "metadataBlob")
        json["userProfile"] = profileJSON
        let olderBackup = try JSONSerialization.data(withJSONObject: json)

        try JSONImportService.restore(data: olderBackup, modelContext: context)
        let restored = try XCTUnwrap(try context.fetch(FetchDescriptor<UserProfile>()).first)
        XCTAssertEqual(restored.name, "No blob")
        XCTAssertNil(restored.metadataBlob)
    }

    // MARK: - Export coverage

    /// Every model in the current schema is either in the JSON export or
    /// listed below as deliberately not exported, with the reason. A new
    /// model fails this test until someone decides. Rows of models on the
    /// second list are not in a backup, so restoring onto a fresh device, or
    /// after DataResetService (whose pre-reset backup is this export), does
    /// not bring them back.
    func test_everySchemaModelIsExportedOrListedAsNotExported() {
        let exported: [any PersistentModel.Type] = [
            UserProfile.self, ScheduleBlock.self, DailyLog.self,
            LiftSession.self, LiftExercise.self, LiftSet.self, // exercises and sets nest in LiftSessionDTO
            BasketballSession.self, SwimSession.self, LabDraw.self, WearableEntry.self,
            ProtocolEntry.self, PomodoroSession.self, AdminTask.self, LearningStreak.self,
            CharacterStateLog.self, ActivityArchive.self, DetectedPattern.self,
            PrescribedWorkout.self, ScheduleSuggestion.self, WeeklyProgram.self,
            InBodyScan.self, SavedMeal.self, SavedMealItem.self, // items nest in SavedNutritionMealDTO
            WorkoutEffortRecord.self,
            // 2026-12-17 coverage pass
            StreakCounter.self, WorkoutEvent.self, CompletionHistory.self, FreezeApplication.self,
            HydrationEntry.self, CoachInsight.self,
            CustomActivityTemplate.self, CustomActivitySession.self,
            ImplementationIntention.self, WeeklyReflection.self,
            CoachMemory.self, LapseEvent.self, MilestoneUnlock.self,
            Achievement.self, UserPersona.self, ScheduleGenerationRun.self,
            TokenUsageEntry.self,
            FoodItem.self, FoodEntry.self, NutritionTargets.self
        ]
        // Deliberately not exported. Both are per-device diagnostics: a
        // restored row would describe a sync or a background run on another
        // device, and an unresolved HealthKitWriteFailure would put a stale
        // warning banner on TodayView that the new device cannot clear by
        // retrying.
        let notExported: [any PersistentModel.Type] = [
            HealthKitWriteFailure.self, BackgroundTaskLog.self
        ]
        let exportedIDs = Set(exported.map { ObjectIdentifier($0) })
        let skippedIDs = Set(notExported.map { ObjectIdentifier($0) })
        let schemaIDs = Set(AppSchema.current.models.map { ObjectIdentifier($0) })

        XCTAssertTrue(exportedIDs.isDisjoint(with: skippedIDs), "A model is on both lists")
        XCTAssertEqual(exportedIDs.count, exported.count, "A model is listed twice")
        for model in AppSchema.current.models {
            let id = ObjectIdentifier(model)
            XCTAssertTrue(exportedIDs.contains(id) || skippedIDs.contains(id),
                          "\(model) is neither exported nor listed in notExported")
        }
        for model in exported + notExported {
            XCTAssertTrue(schemaIDs.contains(ObjectIdentifier(model)), "\(model) is not in the current schema")
        }
        XCTAssertEqual(exportedIDs.union(skippedIDs), schemaIDs)
    }

    /// Exported means the payload actually carries a row: one seeded row of
    /// every top-level exported model shows up in its key.
    func test_export_carriesARowForEveryExportedModel() throws {
        seedOneOfEveryCoveragePassModel()
        let profile = UserProfile(name: "Coverage")
        context.insert(profile)
        context.insert(ScheduleBlock(dayOfWeek: 1, startTime: "06:00", endTime: "07:00",
                                     activity: "Lift", type: .training))
        context.insert(DailyLog(date: Date(timeIntervalSince1970: 1_765_670_400)))
        let lift = LiftSession(date: Date(timeIntervalSince1970: 1_765_670_400), template: "Lift A")
        let squat = LiftExercise(name: "Squat", orderIndex: 0)
        squat.sets = [LiftSet(weightLbs: 225, reps: 5, orderIndex: 0)]
        lift.exercises = [squat]
        context.insert(lift)
        context.insert(BasketballSession(date: Date(timeIntervalSince1970: 1_765_670_400),
                                         startTime: Date(timeIntervalSince1970: 1_765_670_400),
                                         endTime: Date(timeIntervalSince1970: 1_765_674_000)))
        context.insert(SwimSession(date: Date(timeIntervalSince1970: 1_765_670_400)))
        context.insert(LabDraw(date: Date(timeIntervalSince1970: 1_765_670_400), values: ["glucose": 90]))
        context.insert(WearableEntry(date: Date(timeIntervalSince1970: 1_765_670_400), source: "oura"))
        context.insert(ProtocolEntry(date: Date(timeIntervalSince1970: 1_765_670_400),
                                     category: "supplement", title: "Creatine"))
        context.insert(PomodoroSession(date: Date(timeIntervalSince1970: 1_765_670_400), courseTag: "MGMT",
                                       workMinutes: 25, breakMinutes: 5))
        context.insert(AdminTask(title: "File", category: "admin"))
        context.insert(LearningStreak(module: "japanese"))
        context.insert(CharacterStateLog(timestamp: Date(timeIntervalSince1970: 1_765_670_400),
                                         state: .proud, triggerReason: "test"))
        context.insert(ActivityArchive(date: Date(timeIntervalSince1970: 1_765_670_400)))
        context.insert(DetectedPattern(detectedAt: Date(timeIntervalSince1970: 1_765_670_400),
                                       patternType: .volumeDecline, confidence: 0.5,
                                       summary: "s", detail: "d", actionableSuggestion: nil))
        context.insert(PrescribedWorkout(generatedAt: Date(timeIntervalSince1970: 1_765_670_400),
                                         forDate: Date(timeIntervalSince1970: 1_765_670_400),
                                         workoutType: .liftA, template: "{}", rationale: "r",
                                         tokenUsage: 1))
        context.insert(ScheduleSuggestion(generatedAt: Date(timeIntervalSince1970: 1_765_670_400),
                                          summary: "s", detail: "d", changeType: .shiftBlock,
                                          changePayload: "{}", rationaleData: "r"))
        context.insert(WeeklyProgram(weekStartDate: Date(timeIntervalSince1970: 1_765_670_400),
                                     generatedAt: Date(timeIntervalSince1970: 1_765_670_400),
                                     programJSON: "{}", coachNarrative: "n", tokenUsage: 1))
        context.insert(makeEffortRecord(start: Date(timeIntervalSince1970: 1_765_670_400), origin: .watch))
        context.insert(InBodyScan(values: InBodyValues()))
        let meal = SavedMeal(name: "Post-lift bowl", createdAt: Date(timeIntervalSince1970: 1_765_670_400))
        let mealFood = FoodItem(name: "Rice", calories: 200, protein: 4, carbs: 44, fat: 0.5)
        let mealItem = SavedMealItem(food: mealFood, servings: 1, orderIndex: 0)
        mealItem.meal = meal
        meal.items = [mealItem]
        context.insert(meal)
        try context.save()

        let payload = try decodePayload(try JSONExportService.export(modelContext: context))
        XCTAssertNotNil(payload.userProfile)
        XCTAssertEqual(payload.scheduleBlocks.count, 1)
        XCTAssertEqual(payload.dailyLogs.count, 1)
        XCTAssertEqual(payload.liftSessions.count, 1)
        XCTAssertEqual(payload.liftSessions.first?.exercises.first?.sets.count, 1)
        XCTAssertEqual(payload.basketballSessions.count, 1)
        XCTAssertEqual(payload.swimSessions.count, 1)
        XCTAssertEqual(payload.labDraws.count, 1)
        XCTAssertEqual(payload.wearableEntries.count, 1)
        XCTAssertEqual(payload.protocolEntries.count, 1)
        XCTAssertEqual(payload.pomodoroSessions.count, 1)
        XCTAssertEqual(payload.adminTasks.count, 1)
        XCTAssertEqual(payload.learningStreaks.count, 1)
        XCTAssertEqual(payload.characterStateLogs.count, 1)
        XCTAssertEqual(payload.activityArchives?.count, 1)
        XCTAssertEqual(payload.detectedPatterns?.count, 1)
        XCTAssertEqual(payload.prescribedWorkouts?.count, 1)
        XCTAssertEqual(payload.scheduleSuggestions?.count, 1)
        XCTAssertEqual(payload.weeklyPrograms?.count, 1)
        XCTAssertEqual(payload.workoutEffortRecords?.count, 1)
        XCTAssertEqual(payload.inBodyScans?.count, 1)
        XCTAssertEqual(payload.savedNutritionMeals?.count, 1)
        XCTAssertEqual(payload.savedNutritionMeals?.first?.items.count, 1)
        assertOneOfEveryCoveragePassKey(payload)
    }

    // MARK: - Coverage pass (2026-12-17)

    /// Every coverage-pass DTO survives export, restore and a second export
    /// unchanged. Dates are whole seconds because the export encodes ISO 8601
    /// without fractions.
    func test_roundtrip_coveragePassModels_areLossless() throws {
        seedOneOfEveryCoveragePassModel()
        try context.save()

        let first = try decodePayload(try JSONExportService.export(modelContext: context))
        assertOneOfEveryCoveragePassKey(first)
        try JSONImportService.restore(data: try JSONExportService.export(modelContext: context),
                                      modelContext: context)
        let second = try decodePayload(try JSONExportService.export(modelContext: context))

        XCTAssertEqual(second.streakCounters, first.streakCounters)
        XCTAssertEqual(second.workoutEvents, first.workoutEvents)
        XCTAssertEqual(second.completionHistory, first.completionHistory)
        XCTAssertEqual(second.freezeApplications, first.freezeApplications)
        XCTAssertEqual(second.hydrationEntries, first.hydrationEntries)
        XCTAssertEqual(second.coachInsights, first.coachInsights)
        XCTAssertEqual(second.customActivityTemplates, first.customActivityTemplates)
        XCTAssertEqual(second.customActivitySessions, first.customActivitySessions)
        XCTAssertEqual(second.implementationIntentions, first.implementationIntentions)
        XCTAssertEqual(second.weeklyReflections, first.weeklyReflections)
        XCTAssertEqual(second.coachMemories, first.coachMemories)
        XCTAssertEqual(second.lapseEvents, first.lapseEvents)
        XCTAssertEqual(second.milestoneUnlocks, first.milestoneUnlocks)
        XCTAssertEqual(second.achievements, first.achievements)
        XCTAssertEqual(second.userPersonas, first.userPersonas)
        XCTAssertEqual(second.scheduleGenerationRuns, first.scheduleGenerationRuns)
        XCTAssertEqual(second.tokenUsageEntries, first.tokenUsageEntries)
        XCTAssertEqual(second.foodItems, first.foodItems)
        XCTAssertEqual(second.foodEntries, first.foodEntries)
        XCTAssertEqual(second.nutritionTargets, first.nutritionTargets)
    }

    /// Food ids survive, so a logged entry still points at its catalog food
    /// and the snapshot is not re-derived from the catalog.
    func test_roundtrip_foodEntryKeepsItsFoodIDAndSnapshot() throws {
        let food = FoodItem(name: "Rice", servingSize: 150, servingUnit: "g",
                            calories: 195, protein: 4, carbs: 43, fat: 0.4,
                            createdAt: Date(timeIntervalSince1970: 1_765_670_400))
        food.useCount = 12
        food.isFavorite = true
        context.insert(food)
        let entry = FoodEntry(date: Date(timeIntervalSince1970: 1_765_670_400),
                              loggedAt: Date(timeIntervalSince1970: 1_765_713_600),
                              meal: .dinner, food: food, servings: 1.5)
        entry.healthKitSampleIDsCSV = UUID().uuidString
        context.insert(entry)
        // The catalog food changes after logging; the entry keeps its snapshot.
        food.calories = 999
        try context.save()
        let foodID = food.id
        let entryID = entry.id

        try JSONImportService.restore(data: try JSONExportService.export(modelContext: context),
                                      modelContext: context)

        let foods = try context.fetch(FetchDescriptor<FoodItem>())
        let entries = try context.fetch(FetchDescriptor<FoodEntry>())
        XCTAssertEqual(foods.count, 1)
        XCTAssertEqual(entries.count, 1)
        let restoredFood = try XCTUnwrap(foods.first)
        let restoredEntry = try XCTUnwrap(entries.first)
        XCTAssertEqual(restoredFood.id, foodID)
        XCTAssertEqual(restoredFood.useCount, 12)
        XCTAssertTrue(restoredFood.isFavorite)
        XCTAssertEqual(restoredEntry.id, entryID)
        XCTAssertEqual(restoredEntry.foodID, foodID)
        XCTAssertEqual(restoredEntry.mealSlot, .dinner)
        XCTAssertEqual(restoredEntry.servings, 1.5)
        XCTAssertEqual(restoredEntry.calories, 195, "Snapshot, not the edited catalog value")
        XCTAssertEqual(restoredEntry.healthKitSampleIDs.count, 1)
    }

    func test_roundtrip_streakCounterKeepsFreezeInventory() throws {
        let counter = StreakCounter(domain: .hydration)
        counter.currentStreak = 9
        counter.longestStreak = 41
        counter.freezesAvailable = 1
        counter.freezesUsedThisMonth = 1
        counter.freezeMonthAnchor = Date(timeIntervalSince1970: 1_764_547_200)
        context.insert(counter)
        try context.save()

        try JSONImportService.restore(data: try JSONExportService.export(modelContext: context),
                                      modelContext: context)

        let restored = try XCTUnwrap(try context.fetch(FetchDescriptor<StreakCounter>()).first)
        XCTAssertEqual(restored.domain, StreakDomain.hydration.rawValue)
        XCTAssertEqual(restored.currentStreak, 9)
        XCTAssertEqual(restored.longestStreak, 41)
        XCTAssertEqual(restored.freezesAvailable, 1)
        XCTAssertEqual(restored.freezesUsedThisMonth, 1)
        XCTAssertEqual(restored.freezeMonthAnchor, Date(timeIntervalSince1970: 1_764_547_200))
    }

    func test_roundtrip_userPersonaAndImplementationIntention() throws {
        let persona = UserPersona()
        persona.communicationStyleRaw = PersonaCommunicationStyle.direct.rawValue
        persona.identityAnchorsCSV = "competitor,teacher"
        persona.confidence = 40
        context.insert(persona)
        let blockID = UUID()
        let intention = ImplementationIntention(trigger: "After drop-off", triggerType: .afterBlock,
                                                action: "Drink 16 oz water", scheduleBlockID: blockID)
        intention.active = false
        context.insert(intention)
        try context.save()

        try JSONImportService.restore(data: try JSONExportService.export(modelContext: context),
                                      modelContext: context)

        let restoredPersona = try XCTUnwrap(try context.fetch(FetchDescriptor<UserPersona>()).first)
        XCTAssertEqual(restoredPersona.communicationStyleRaw, "direct")
        XCTAssertEqual(restoredPersona.identityAnchorsCSV, "competitor,teacher")
        XCTAssertEqual(restoredPersona.confidence, 40)
        let restoredIntention = try XCTUnwrap(try context.fetch(FetchDescriptor<ImplementationIntention>()).first)
        XCTAssertEqual(restoredIntention.triggerType, .afterBlock)
        XCTAssertEqual(restoredIntention.scheduleBlockID, blockID)
        XCTAssertFalse(restoredIntention.active)
    }

    /// A backup written before the coverage pass has none of its keys. It
    /// still imports, and rows of those types logged since are kept.
    func test_import_backupFromBeforeCoveragePassStillRestores() throws {
        context.insert(UserProfile(name: "Before coverage pass"))
        try context.save()
        let data = try JSONExportService.export(modelContext: context)
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in Self.coveragePassKeys {
            XCTAssertNotNil(json[key], "Current exports carry \(key)")
            json.removeValue(forKey: key)
        }
        let olderBackup = try JSONSerialization.data(withJSONObject: json)

        // Rows logged after the backup was taken.
        seedOneOfEveryCoveragePassModel()
        try context.save()

        try JSONImportService.restore(data: olderBackup, modelContext: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<UserProfile>()).first?.name, "Before coverage pass")
        assertOneOfEveryCoveragePassKey(try decodePayload(try JSONExportService.export(modelContext: context)))
    }

    /// The profile fields added in the coverage pass round-trip, and a
    /// profile from an older backup without them gets the model defaults.
    func test_roundtrip_userProfileCoveragePassFields() throws {
        let profile = UserProfile(name: "Fields")
        profile.onboardingCompleted = true
        profile.motivationStyle = "drill_sergeant"
        profile.sickDayActiveUntil = Date(timeIntervalSince1970: 1_765_670_400)
        profile.hydrationQuickPicksOzCSV = "8,16,32"
        profile.dailyTokenBudget = 0
        profile.apiKeyICloudSync = false
        profile.wakeHHMM = "05:30"
        profile.kidDropoffHHMM = "08:45"
        profile.preferredTrainingTimeOfDayRaw = "morning"
        profile.optimizationFocusesCSV = "strength,custom:sleep"
        profile.lastIntakeJSON = "{\"days\":5}"
        context.insert(profile)
        try context.save()

        let data = try JSONExportService.export(modelContext: context)
        try JSONImportService.restore(data: data, modelContext: context)
        let restored = try XCTUnwrap(try context.fetch(FetchDescriptor<UserProfile>()).first)
        XCTAssertTrue(restored.onboardingCompleted)
        XCTAssertEqual(restored.motivationStyle, "drill_sergeant")
        XCTAssertEqual(restored.sickDayActiveUntil, Date(timeIntervalSince1970: 1_765_670_400))
        XCTAssertEqual(restored.hydrationQuickPicksOzCSV, "8,16,32")
        XCTAssertEqual(restored.dailyTokenBudget, 0)
        XCTAssertFalse(restored.apiKeyICloudSync)
        XCTAssertEqual(restored.wakeHHMM, "05:30")
        XCTAssertEqual(restored.kidDropoffHHMM, "08:45")
        XCTAssertEqual(restored.preferredTrainingTimeOfDayRaw, "morning")
        XCTAssertEqual(restored.optimizationFocusesCSV, "strength,custom:sleep")
        XCTAssertEqual(restored.lastIntakeJSON, "{\"days\":5}")

        // Same file with the profile written before these fields existed.
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var profileJSON = try XCTUnwrap(json["userProfile"] as? [String: Any])
        for key in ["onboardingCompleted", "motivationStyle", "sickDayActiveUntil", "hydrationQuickPicksOzCSV",
                    "dailyTokenBudget", "apiKeyICloudSync", "wakeHHMM", "kidDropoffHHMM",
                    "preferredTrainingTimeOfDayRaw", "optimizationFocusesCSV", "lastIntakeJSON"] {
            XCTAssertNotNil(profileJSON[key], "Current exports carry \(key)")
            profileJSON.removeValue(forKey: key)
        }
        json["userProfile"] = profileJSON
        try JSONImportService.restore(data: try JSONSerialization.data(withJSONObject: json), modelContext: context)
        let older = try XCTUnwrap(try context.fetch(FetchDescriptor<UserProfile>()).first)
        let defaults = UserProfile()
        XCTAssertEqual(older.name, "Fields")
        XCTAssertEqual(older.onboardingCompleted, defaults.onboardingCompleted)
        XCTAssertEqual(older.motivationStyle, defaults.motivationStyle)
        XCTAssertNil(older.sickDayActiveUntil)
        XCTAssertEqual(older.dailyTokenBudget, defaults.dailyTokenBudget)
        XCTAssertEqual(older.wakeHHMM, defaults.wakeHHMM)
        XCTAssertNil(older.lastIntakeJSON)
    }

    /// DailyLog's HealthKit fields and its tombstone marker round-trip; a
    /// merged duplicate comes back as a tombstone, not as a live row.
    func test_roundtrip_dailyLogHealthFieldsAndTombstone() throws {
        let day = Date(timeIntervalSince1970: 1_765_670_400)
        let log = DailyLog(date: day)
        log.stepCount = 11_200
        log.activeEnergyBurnedKcal = 640
        log.musicMinutes = 20
        log.wristTemperatureCelsius = 0.3
        context.insert(log)
        let tombstone = DailyLog(date: day)
        tombstone.supersededAt = day.addingTimeInterval(3600)
        context.insert(tombstone)
        try context.save()

        try JSONImportService.restore(data: try JSONExportService.export(modelContext: context),
                                      modelContext: context)

        let logs = try context.fetch(FetchDescriptor<DailyLog>())
        XCTAssertEqual(logs.count, 2)
        let live = logs.filter { $0.supersededAt == nil }
        XCTAssertEqual(live.count, 1)
        XCTAssertEqual(live.first?.stepCount, 11_200)
        XCTAssertEqual(live.first?.activeEnergyBurnedKcal, 640)
        XCTAssertEqual(live.first?.musicMinutes, 20)
        XCTAssertEqual(live.first?.wristTemperatureCelsius, 0.3)
    }

    // MARK: - Coverage pass helpers

    private static let coveragePassKeys = [
        "streakCounters", "workoutEvents", "completionHistory", "freezeApplications",
        "hydrationEntries", "coachInsights", "customActivityTemplates", "customActivitySessions",
        "implementationIntentions", "weeklyReflections", "coachMemories", "lapseEvents",
        "milestoneUnlocks", "achievements", "userPersonas", "scheduleGenerationRuns",
        "tokenUsageEntries", "foodItems", "foodEntries", "nutritionTargets"
    ]

    private func decodePayload(_ data: Data) throws -> ExportPayload {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ExportPayload.self, from: data)
    }

    private func assertOneOfEveryCoveragePassKey(_ p: ExportPayload,
                                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(p.streakCounters?.count, 1, "streakCounters", file: file, line: line)
        XCTAssertEqual(p.workoutEvents?.count, 1, "workoutEvents", file: file, line: line)
        XCTAssertEqual(p.completionHistory?.count, 1, "completionHistory", file: file, line: line)
        XCTAssertEqual(p.freezeApplications?.count, 1, "freezeApplications", file: file, line: line)
        XCTAssertEqual(p.hydrationEntries?.count, 1, "hydrationEntries", file: file, line: line)
        XCTAssertEqual(p.coachInsights?.count, 1, "coachInsights", file: file, line: line)
        XCTAssertEqual(p.customActivityTemplates?.count, 1, "customActivityTemplates", file: file, line: line)
        XCTAssertEqual(p.customActivitySessions?.count, 1, "customActivitySessions", file: file, line: line)
        XCTAssertEqual(p.implementationIntentions?.count, 1, "implementationIntentions", file: file, line: line)
        XCTAssertEqual(p.weeklyReflections?.count, 1, "weeklyReflections", file: file, line: line)
        XCTAssertEqual(p.coachMemories?.count, 1, "coachMemories", file: file, line: line)
        XCTAssertEqual(p.lapseEvents?.count, 1, "lapseEvents", file: file, line: line)
        XCTAssertEqual(p.milestoneUnlocks?.count, 1, "milestoneUnlocks", file: file, line: line)
        XCTAssertEqual(p.achievements?.count, 1, "achievements", file: file, line: line)
        XCTAssertEqual(p.userPersonas?.count, 1, "userPersonas", file: file, line: line)
        XCTAssertEqual(p.scheduleGenerationRuns?.count, 1, "scheduleGenerationRuns", file: file, line: line)
        XCTAssertEqual(p.tokenUsageEntries?.count, 1, "tokenUsageEntries", file: file, line: line)
        XCTAssertEqual(p.foodItems?.count, 1, "foodItems", file: file, line: line)
        XCTAssertEqual(p.foodEntries?.count, 1, "foodEntries", file: file, line: line)
        XCTAssertEqual(p.nutritionTargets?.count, 1, "nutritionTargets", file: file, line: line)
    }

    /// One row of each coverage-pass model, every optional field set and every
    /// date on a whole second.
    private func seedOneOfEveryCoveragePassModel() {
        let t0 = Date(timeIntervalSince1970: 1_765_670_400)
        let t1 = t0.addingTimeInterval(3600)

        let counter = StreakCounter(domain: .workout)
        counter.currentStreak = 3
        counter.longestStreak = 12
        counter.lastCompletedDate = t0
        counter.freezeMonthAnchor = t0
        context.insert(counter)
        context.insert(WorkoutEvent(date: t0, completed: true, source: .custom,
                                    sourceID: UUID(), hkWorkoutUUID: UUID()))
        context.insert(CompletionHistory(domain: .fasting, timestamp: t1))
        context.insert(FreezeApplication(domain: .learning, date: t0))
        context.insert(HydrationEntry(date: t1, amountOz: 16, beverageType: .electrolyte, note: "post lift"))

        let insight = CoachInsight(generatedAt: t0, insightText: "Sleep drove HRV.",
                                   contextSummary: "ctx", tokenUsage: 420, refreshCount: 1)
        insight.userInteraction = .markedHelpful
        context.insert(insight)

        let template = CustomActivityTemplate(name: "Rucking", systemImageName: "figure.hiking",
                                              defaultDurationMinutes: 60, trackDistance: true, notes: "40 lb")
        template.createdAt = t0
        template.archived = true
        context.insert(template)
        let session = CustomActivitySession(date: t0, templateName: "Rucking", durationMinutes: 55,
                                            distanceMeters: 5_000, intensity: "hard", notes: "hills")
        session.avgHR = 141
        session.caloriesKcal = 520
        session.templateID = UUID()
        context.insert(session)

        let intention = ImplementationIntention(trigger: "At 05:30", triggerType: .time,
                                                action: "Lay out gym bag", scheduleBlockID: UUID(),
                                                triggerTimeMinutes: 330)
        intention.createdAt = t0
        intention.lastCompletedAt = t1
        context.insert(intention)

        context.insert(WeeklyReflection(weekStartDate: t0, generatedAt: t1, adherencePercent: 0.82,
                                        bestDomain: "fasting", weakestDomain: "learning", bestDayOfWeek: 3,
                                        workoutCount: 4, hydrationDaysMet: 6, fastingDaysCompleted: 7,
                                        learningMinutesTotal: 140, dominantMascotState: "proud",
                                        coachMessage: "You train like someone who means it.",
                                        userNote: "Good week"))

        let memory = CoachMemory(key: "achilles_flare", value: "Left Achilles sore", importance: 5, expiresAt: t1)
        memory.createdAt = t0
        context.insert(memory)

        let lapse = LapseEvent(startedAt: t0, detectedAt: t1, severity: .hard)
        lapse.resolvedAt = t1
        lapse.welcomeBackShown = true
        context.insert(lapse)

        let milestone = MilestoneUnlock(identifier: "streak_30", milestoneType: .streakDays, unlockedAt: t0)
        milestone.celebrationShown = true
        context.insert(milestone)
        let achievement = Achievement(identifier: "first_lift", unlockedAt: t0)
        achievement.celebrationShown = true
        context.insert(achievement)

        let persona = UserPersona()
        persona.motivationDriverRaw = PersonaMotivationDriver.mastery.rawValue
        persona.decisionStyleRaw = PersonaDecisionStyle.data.rawValue
        persona.historicalAttemptsCSV = "5am gym: kids sick"
        persona.goodWeekDescription = "Four lifts, no missed fasts"
        persona.idealCoachLine = "Stack the day."
        persona.confidence = 55
        persona.lastQuestionAskedAt = t0
        persona.answeredQuestionKeysCSV = "motivation,decision"
        context.insert(persona)

        context.insert(ScheduleGenerationRun(generatedAt: t0, modelUsed: "claude-sonnet-4-6",
                                             intakeJSON: "{}", proposalJSON: "{\"blocks\":[]}",
                                             status: .accepted, tokenUsage: 3_100, costEstimateCents: 4))
        context.insert(TokenUsageEntry(date: t0, inputTokens: 9_000, outputTokens: 1_200,
                                       callCount: 3, lastCallAt: t1))

        let food = FoodItem(name: "Natto", brand: "Mizkan", barcode: "4902105001", source: .openFoodFacts,
                            externalID: "off-1", servingSize: 45, servingUnit: "g", servingsPerContainer: 3,
                            calories: 90, protein: 7.4, carbs: 5.4, fat: 4.5, fiber: 3, sugar: 0.5,
                            createdAt: t0)
        food.isFavorite = true
        food.lastUsed = t1
        food.useCount = 8
        context.insert(food)
        let entry = FoodEntry(date: t0, loggedAt: t1, meal: .breakfast, food: food, servings: 2)
        entry.healthKitSampleIDsCSV = UUID().uuidString
        entry.healthKitSyncedAt = t1
        context.insert(entry)
        context.insert(NutritionTargets(effectiveFrom: t0,
                                        values: NutritionTargetValues(calories: 2_600, proteinGrams: 190,
                                                                      carbsGrams: 260, fatGrams: 80,
                                                                      eatBackExerciseCalories: true,
                                                                      exerciseEatBackPercent: 0.4),
                                        createdAt: t0))
    }
}
