import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class ReleasedStoreMigrationTests: XCTestCase {
    func test_upgradeFromReleasedNutritionPreservesWorkoutGraphAndDefaults() throws {
        try verifyLegacyUpgrade(from: ReleasedNutritionSchema.self, hasNutrition: true)
    }

    func test_upgradeFromReleasedPreNutritionPreservesWorkoutGraphAndDefaults() throws {
        try verifyLegacyUpgrade(from: ReleasedPreNutritionSchema.self, hasNutrition: false)
    }

    private func verifyLegacyUpgrade(from source: any VersionedSchema.Type, hasNutrition: Bool) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".store")
        defer { SchemaMigrationTestHarness.cleanup(at: url) }
        let healthIDs = [UUID(), UUID()]
        do {
            let schema = Schema(versionedSchema: source)
            let container = try ModelContainer(for: schema,
                configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let session = ReleasedNutritionSchema.LiftSession(date: Date(), template: "Preserve me")
            let exercise = ReleasedNutritionSchema.LiftExercise(name: "Calf raise", orderIndex: 0, isCustom: true)
            let set = ReleasedNutritionSchema.LiftSet(weightLbs: 80, reps: 12, orderIndex: 0)
            set.exercise = exercise; exercise.sets = [set]
            exercise.session = session; session.exercises = [exercise]
            container.mainContext.insert(session)
            container.mainContext.insert(UserProfile(name: "Upgrade fixture"))
            if hasNutrition { seedNutrition(context: container.mainContext, healthIDs: healthIDs) }
            try container.mainContext.save()
        }
        let current = AppSchema.schema()
        do {
            let migrated = try ModelContainer(for: current, migrationPlan: AppMigrationPlan.self,
                configurations: [ModelConfiguration(schema: current, url: url, cloudKitDatabase: .none)])
            let context = migrated.mainContext
            XCTAssertEqual(try context.fetch(FetchDescriptor<UserProfile>()).first?.name, "Upgrade fixture")
            if hasNutrition { try verifyNutrition(context: context, healthIDs: healthIDs) }
            let session = try XCTUnwrap(context.fetch(FetchDescriptor<LiftSession>()).first)
            XCTAssertEqual(session.template, "Preserve me")
            XCTAssertNil(session.sessionID, "Rows created before V13 have no session identity")
            let exercise = try XCTUnwrap(session.exercises?.first)
            XCTAssertEqual(exercise.name, "Calf raise")
            XCTAssertTrue(exercise.isCustom)
            XCTAssertEqual(exercise.session, session)
            XCTAssertEqual(exercise.progressionSets, 3)
            XCTAssertEqual(exercise.progressionLowerReps, 10)
            XCTAssertEqual(exercise.progressionUpperReps, 15)
            let set = try XCTUnwrap(exercise.sets?.first)
            XCTAssertEqual(set.exercise, exercise)
            XCTAssertEqual(set.weightLbs, 80)
            XCTAssertEqual(set.reps, 12)
            XCTAssertNil(set.repsInReserve)
            set.repsInReserve = 2
            exercise.progressionUpperReps = 20
            context.insert(LiftSession(date: Date(), template: "After upgrade"))
            try context.save()
        }
        // A second launch must recognize the migrated current schema, too.
        let reopened = try ModelContainer(for: current, migrationPlan: AppMigrationPlan.self,
            configurations: [ModelConfiguration(schema: current, url: url, cloudKitDatabase: .none)])
        XCTAssertEqual(try reopened.mainContext.fetch(FetchDescriptor<LiftSet>()).first?.repsInReserve, 2)
        XCTAssertEqual(try reopened.mainContext.fetch(FetchDescriptor<LiftExercise>()).first?.progressionUpperReps, 20)
        let sessions = try reopened.mainContext.fetch(FetchDescriptor<LiftSession>())
        XCTAssertNotNil(sessions.first { $0.template == "After upgrade" }?.sessionID, "New sessions get a stable identity")
        XCTAssertNil(sessions.first { $0.template == "Preserve me" }?.sessionID)
    }

    /// Released V12 (InBody) stores upgrade to V13 without losing fields.
    func test_upgradeFromReleasedInBodyStorePreservesFieldsAndAddsSessionIdentity() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".store")
        defer { SchemaMigrationTestHarness.cleanup(at: url) }
        let healthIDs = [UUID(), UUID()]
        do {
            let schema = Schema(versionedSchema: ReleasedInBodySchema.self)
            let original = try ModelContainer(for: schema,
                configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let session = ReleasedInBodySchema.LiftSession(date: Date(), template: "Current workout")
            let exercise = ReleasedInBodySchema.LiftExercise(name: "Calf raise", orderIndex: 0)
            exercise.progressionSets = 4
            exercise.progressionLowerReps = 12
            exercise.progressionUpperReps = 20
            let set = ReleasedInBodySchema.LiftSet(weightLbs: 100, reps: 16, orderIndex: 0)
            set.repsInReserve = 1
            set.exercise = exercise; exercise.sets = [set]
            exercise.session = session; session.exercises = [exercise]
            original.mainContext.insert(session)
            var values = InBodyValues()
            values.weightLb = 200
            original.mainContext.insert(InBodyScan(values: values))
            seedNutrition(context: original.mainContext, healthIDs: healthIDs)
            try original.mainContext.save()
        }
        let schema = AppSchema.schema()
        let reopened = try ModelContainer(for: schema, migrationPlan: AppMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
        let context = reopened.mainContext
        let exercise = try XCTUnwrap(context.fetch(FetchDescriptor<LiftExercise>()).first)
        XCTAssertEqual(exercise.progressionSets, 4)
        XCTAssertEqual(exercise.progressionLowerReps, 12)
        XCTAssertEqual(exercise.progressionUpperReps, 20)
        XCTAssertEqual(exercise.sets?.first?.repsInReserve, 1)
        XCTAssertEqual(exercise.session?.template, "Current workout")
        XCTAssertNil(exercise.session?.sessionID, "V12 sessions predate stable identity")
        XCTAssertEqual(try context.fetch(FetchDescriptor<InBodyScan>()).first?.weightLb, 200)
        try verifyNutrition(context: context, healthIDs: healthIDs)
        let linked = LiftSession(date: Date(), template: "Suggested after upgrade")
        context.insert(linked)
        try context.save()
        let id = try XCTUnwrap(linked.sessionID)
        // The next launch recognizes the upgraded V13 store and keeps the identity.
        let relaunched = try ModelContainer(for: schema, migrationPlan: AppMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
        XCTAssertEqual(try relaunched.mainContext.fetch(FetchDescriptor<LiftSession>())
            .first { $0.template == "Suggested after upgrade" }?.sessionID, id)
        XCTAssertEqual(try relaunched.mainContext.fetch(FetchDescriptor<LiftSet>()).first?.repsInReserve, 1)
    }

    /// Released V13 stores (suggestion-linked workouts) upgrade to V14 with
    /// every row intact and an empty effort table; an effort record saved
    /// after the upgrade survives the next launch. V14 changes no V13 model,
    /// so SchemaV13 itself is the released shape.
    func test_upgradeFromReleasedV13StoreAddsEmptyEffortTable() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".store")
        defer { SchemaMigrationTestHarness.cleanup(at: url) }
        let healthIDs = [UUID(), UUID()]
        let workoutUUID = UUID()
        let sessionID: UUID
        let sessionDate = Date(timeIntervalSince1970: 1_765_670_400)
        do {
            let schema = Schema(versionedSchema: SchemaV13.self)
            let original = try ModelContainer(for: schema,
                configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let session = LiftSession(date: sessionDate, template: "Linked workout")
            sessionID = try XCTUnwrap(session.sessionID)
            let exercise = LiftExercise(name: "Calf raise", orderIndex: 0)
            exercise.progressionSets = 4
            let set = LiftSet(weightLbs: 90, reps: 15, orderIndex: 0)
            set.repsInReserve = 2
            set.exercise = exercise; exercise.sets = [set]
            exercise.session = session; session.exercises = [exercise]
            original.mainContext.insert(session)
            original.mainContext.insert(WorkoutEvent(date: sessionDate, completed: true, source: .lift,
                                                     hkWorkoutUUID: workoutUUID))
            original.mainContext.insert(UserProfile(name: "V13 fixture"))
            var values = InBodyValues()
            values.weightLb = 205
            original.mainContext.insert(InBodyScan(values: values))
            seedNutrition(context: original.mainContext, healthIDs: healthIDs)
            try original.mainContext.save()
        }
        let schema = AppSchema.schema()
        let upgraded = try ModelContainer(for: schema, migrationPlan: AppMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
        let context = upgraded.mainContext
        let session = try XCTUnwrap(context.fetch(FetchDescriptor<LiftSession>()).first)
        XCTAssertEqual(session.template, "Linked workout")
        XCTAssertEqual(session.sessionID, sessionID)
        XCTAssertEqual(session.exercises?.first?.progressionSets, 4)
        XCTAssertEqual(session.exercises?.first?.sets?.first?.repsInReserve, 2)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutEvent>()).first?.hkWorkoutUUID, workoutUUID)
        XCTAssertEqual(try context.fetch(FetchDescriptor<UserProfile>()).first?.name, "V13 fixture")
        XCTAssertEqual(try context.fetch(FetchDescriptor<InBodyScan>()).first?.weightLb, 205)
        try verifyNutrition(context: context, healthIDs: healthIDs)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEffortRecord>()), 0, "V14 starts with no effort records")

        let effort = WorkoutEffortService(modelContext: context, calendar: Calendar(identifier: .gregorian))
        let record = try effort.record(WorkoutEffortService.SessionInput(
            activity: .lift, title: "Linked workout", origin: .phone,
            start: sessionDate, end: sessionDate.addingTimeInterval(2700),
            sessionRef: sessionID.uuidString, userEffort: 7))
        let recordID = record.id

        // The next launch recognizes the upgraded V14 store and keeps the record.
        let relaunched = try ModelContainer(for: schema, migrationPlan: AppMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
        let records = try relaunched.mainContext.fetch(FetchDescriptor<WorkoutEffortRecord>())
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.id, recordID)
        XCTAssertEqual(records.first?.sessionRef, sessionID.uuidString)
        XCTAssertEqual(records.first?.userEffort, 7)
        XCTAssertEqual(records.first?.load ?? 0, 7 * 45, accuracy: 1e-9)
        XCTAssertEqual(try relaunched.mainContext.fetch(FetchDescriptor<LiftSession>()).first?.sessionID, sessionID)
    }

    private func seedNutrition(context: ModelContext, healthIDs: [UUID]) {
        let food = FoodItem(name: "Preserved oats", calories: 150, protein: 5, carbs: 27, fat: 3)
        food.useCount = 8
        let entry = FoodEntry(date: .distantPast, loggedAt: .distantPast, meal: .breakfast, food: food, servings: 2)
        entry.healthKitSampleIDs = healthIDs
        entry.healthKitSyncedAt = .distantPast
        let meal = SavedMeal(name: "Preserved breakfast")
        let item = SavedMealItem(food: food, servings: 2, orderIndex: 0)
        item.meal = meal; meal.items = [item]
        context.insert(food)
        context.insert(entry)
        context.insert(meal)
        context.insert(NutritionTargets(effectiveFrom: .distantPast,
            values: NutritionTargetValues(calories: 2200, proteinGrams: 150, carbsGrams: 240, fatGrams: 70)))
    }

    private func verifyNutrition(context: ModelContext, healthIDs: [UUID]) throws {
        let food = try XCTUnwrap(context.fetch(FetchDescriptor<FoodItem>()).first)
        XCTAssertEqual(food.name, "Preserved oats")
        XCTAssertEqual(food.useCount, 8)
        let entry = try XCTUnwrap(context.fetch(FetchDescriptor<FoodEntry>()).first)
        XCTAssertEqual(entry.foodID, food.id)
        XCTAssertEqual(entry.totals.calories, 300)
        XCTAssertEqual(entry.healthKitSampleIDs, healthIDs)
        XCTAssertEqual(entry.healthKitSyncedAt, .distantPast)
        let meal = try XCTUnwrap(context.fetch(FetchDescriptor<SavedMeal>()).first)
        XCTAssertEqual(meal.name, "Preserved breakfast")
        XCTAssertEqual(meal.items?.first?.meal, meal)
        XCTAssertEqual(meal.items?.first?.foodID, food.id)
        XCTAssertEqual(meal.totals.calories, 300)
        XCTAssertEqual(try context.fetch(FetchDescriptor<NutritionTargets>()).first?.calories, 2200)
    }

}
