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
    /// listed below as not exported yet. A new model fails this test until
    /// someone decides. Rows of models on the second list are not in a
    /// backup, so restoring onto a fresh device, or after DataResetService
    /// (whose pre-reset backup is this export), does not bring them back.
    func test_everySchemaModelIsExportedOrListedAsNotYetExported() {
        let exported: [any PersistentModel.Type] = [
            UserProfile.self, ScheduleBlock.self, DailyLog.self,
            LiftSession.self, LiftExercise.self, LiftSet.self, // exercises and sets nest in LiftSessionDTO
            BasketballSession.self, SwimSession.self, LabDraw.self, WearableEntry.self,
            ProtocolEntry.self, PomodoroSession.self, AdminTask.self, LearningStreak.self,
            CharacterStateLog.self, ActivityArchive.self, DetectedPattern.self,
            PrescribedWorkout.self, ScheduleSuggestion.self, WeeklyProgram.self,
            InBodyScan.self, SavedMeal.self, SavedMealItem.self, // items nest in SavedNutritionMealDTO
            WorkoutEffortRecord.self
        ]
        // Not in the export yet (no DTO). Each needs a DTO, an import factory
        // and a wipe decision before it can move to the list above.
        let notYetExported: [any PersistentModel.Type] = [
            StreakCounter.self, WorkoutEvent.self, CompletionHistory.self, FreezeApplication.self,
            HealthKitWriteFailure.self, HydrationEntry.self, CoachInsight.self,
            CustomActivityTemplate.self, CustomActivitySession.self,
            ImplementationIntention.self, WeeklyReflection.self,
            CoachMemory.self, LapseEvent.self, MilestoneUnlock.self,
            Achievement.self, UserPersona.self, ScheduleGenerationRun.self,
            TokenUsageEntry.self, BackgroundTaskLog.self,
            FoodItem.self, FoodEntry.self, NutritionTargets.self
        ]
        let exportedIDs = Set(exported.map { ObjectIdentifier($0) })
        let pendingIDs = Set(notYetExported.map { ObjectIdentifier($0) })
        let schemaIDs = Set(AppSchema.current.models.map { ObjectIdentifier($0) })

        XCTAssertTrue(exportedIDs.isDisjoint(with: pendingIDs), "A model is on both lists")
        for model in AppSchema.current.models {
            let id = ObjectIdentifier(model)
            XCTAssertTrue(exportedIDs.contains(id) || pendingIDs.contains(id),
                          "\(model) is neither exported nor listed in notYetExported")
        }
        for model in exported + notYetExported {
            XCTAssertTrue(schemaIDs.contains(ObjectIdentifier(model)), "\(model) is not in the current schema")
        }
    }
}
