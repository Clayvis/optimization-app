import Foundation
import SwiftData
import HealthKit
import os

enum NutritionError: LocalizedError {
    case emptyName
    case invalidServings
    case invalidTargets
    case invalidNumber
    case emptyMeal

    var errorDescription: String? {
        switch self {
        case .emptyMeal: return "Choose a meal with at least one food."
        case .emptyName: return "Give the food a name."
        case .invalidServings: return "Servings must be more than zero."
        case .invalidTargets: return "Set at least one target above zero."
        case .invalidNumber: return String(localized: "Enter valid numbers for the serving size, calories, and macros.")
        }
    }
}

/// Nutrition module service: targets with history, the user's foods, the
/// day's entries, and the HealthKit mirror of every entry. Same shape as
/// HydrationService. Day boundaries come from the injected calendar
/// (UserCalendar in production, an explicit JST calendar in tests), never
/// from a hardcoded timezone.
///
/// HealthKit writes leave the logging path immediately (detached task, three
/// attempts, exhausted failures persisted as HealthKitWriteFailure) so a slow
/// or denied Health store never delays the visible log. See decision 020.
@MainActor
final class NutritionService {
    nonisolated static let maxHealthKitAttempts = 3

    // Different sheets create different service instances. Serialize Health
    // operations for the same entry across all of them, while letting unrelated
    // foods sync independently. The latest task removes its completed queue.
    private static var healthKitOperations: [UUID: (token: UUID, task: Task<Void, Never>)] = [:]

    private let modelContext: ModelContext
    private let calendar: Calendar
    private let healthKit: HealthKitServiceProtocol?
    private let logger = Logger.app

    /// The most recent HealthKit dispatch. Tests await it; production ignores it.
    private(set) var lastHealthKitTask: Task<Void, Never>?

    init(modelContext: ModelContext, calendar: Calendar, healthKit: HealthKitServiceProtocol? = nil) {
        self.modelContext = modelContext
        self.calendar = calendar
        self.healthKit = healthKit
    }

    /// Production factory: the user's calendar and the live Health store.
    static func forUser(modelContext: ModelContext,
                        healthKit: HealthKitServiceProtocol? = LiveHealthKitService.shared) -> NutritionService {
        NutritionService(modelContext: modelContext,
                         calendar: UserCalendar.current(modelContext: modelContext),
                         healthKit: healthKit)
    }

    func startOfDay(_ date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    // MARK: - Targets

    /// The targets in force on `date`: the latest row effective at or before
    /// that day. nil until the user sets targets for the first time.
    func targets(for date: Date) -> NutritionTargets? {
        let day = calendar.startOfDay(for: date)
        var descriptor = FetchDescriptor<NutritionTargets>(
            predicate: #Predicate<NutritionTargets> { $0.effectiveFrom <= day },
            sortBy: [SortDescriptor(\.effectiveFrom, order: .reverse),
                     SortDescriptor(\.createdAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return modelContext.fetchFirstOrNil(descriptor)
    }

    /// Saves targets effective from `date`'s day. A row that already starts
    /// that day is updated in place; otherwise a new row begins that day so
    /// earlier days keep the targets that applied to them.
    @discardableResult
    func setTargets(_ values: NutritionTargetValues, from date: Date = Date()) throws -> NutritionTargets {
        guard values.isFinite else { throw NutritionError.invalidNumber }
        let clean = values.sanitized()
        guard clean.isUsable else { throw NutritionError.invalidTargets }
        let day = calendar.startOfDay(for: date)
        if let current = targets(for: day), current.effectiveFrom == day {
            current.apply(clean)
            try modelContext.save()
            return current
        }
        let row = NutritionTargets(effectiveFrom: day, values: clean)
        modelContext.insert(row)
        try modelContext.save()
        logger.info("Nutrition targets set from \(day, privacy: .public): \(clean.calories, privacy: .public) kcal, \(clean.proteinGrams, privacy: .public) g protein")
        return row
    }

    // MARK: - Foods

    @discardableResult
    func createFood(name: String,
                    brand: String? = nil,
                    servingSize: Double,
                    servingUnit: String,
                    macros: MacroTotals,
                    source: FoodSource = .userCreated,
                    barcode: String? = nil,
                    externalID: String? = nil,
                    servingsPerContainer: Double? = nil) throws -> FoodItem {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw NutritionError.emptyName }
        guard macros.isFinite, servingSize.isFinite, servingsPerContainer?.isFinite != false else {
            throw NutritionError.invalidNumber
        }
        let food = FoodItem(
            name: trimmedName,
            brand: Self.blankToNil(brand),
            barcode: Self.blankToNil(barcode),
            source: source,
            externalID: Self.blankToNil(externalID),
            servingSize: servingSize > 0 ? servingSize : 1,
            servingUnit: Self.blankToNil(servingUnit) ?? "serving",
            servingsPerContainer: servingsPerContainer,
            calories: max(0, macros.calories),
            protein: max(0, macros.protein),
            carbs: max(0, macros.carbs),
            fat: max(0, macros.fat),
            fiber: macros.fiber.map { max(0, $0) },
            sugar: macros.sugar.map { max(0, $0) }
        )
        modelContext.insert(food)
        try modelContext.save()
        return food
    }

    /// Edits the food's facts. Existing entries keep their snapshot, so past
    /// days do not change; the next log uses the new numbers.
    func updateFood(_ food: FoodItem,
                    name: String,
                    brand: String?,
                    servingSize: Double,
                    servingUnit: String,
                    macros: MacroTotals) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw NutritionError.emptyName }
        guard macros.isFinite, servingSize.isFinite else { throw NutritionError.invalidNumber }
        food.name = trimmedName
        food.brand = Self.blankToNil(brand)
        food.servingSize = servingSize > 0 ? servingSize : food.servingSize
        food.servingUnit = Self.blankToNil(servingUnit) ?? food.servingUnit
        food.calories = max(0, macros.calories)
        food.protein = max(0, macros.protein)
        food.carbs = max(0, macros.carbs)
        food.fat = max(0, macros.fat)
        food.fiber = macros.fiber.map { max(0, $0) }
        food.sugar = macros.sugar.map { max(0, $0) }
        try modelContext.save()
    }

    func food(id: UUID) -> FoodItem? {
        modelContext.fetchFirstOrNil(FetchDescriptor<FoodItem>(predicate: #Predicate<FoodItem> { $0.id == id }))
    }

    /// The user's foods, most recently used first, then newest. Phase 1's
    /// "My foods" list; Phase 2 layers Recent / Frequent / Saved on top of
    /// the same `useCount` / `lastUsed` counters.
    ///
    /// The store narrows the rows first, so the whole food table is never
    /// loaded: with no query, the first `limit` by that order are among the
    /// `limit` most recently used foods and the `limit` newest never-used
    /// ones (two bounded fetches); with a query, a case- and
    /// diacritic-insensitive name match in the store plus the foods that have
    /// a brand, then the exact lowercase-contains test below, so the result is
    /// the same as before.
    func foods(matching query: String = "", limit: Int = 50) -> [FoodItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let candidates: [FoodItem]
        if needle.isEmpty {
            var used = FetchDescriptor<FoodItem>(predicate: #Predicate<FoodItem> { $0.lastUsed != nil },
                                                 sortBy: [SortDescriptor(\.lastUsed, order: .reverse)])
            used.fetchLimit = max(1, limit)
            var unused = FetchDescriptor<FoodItem>(predicate: #Predicate<FoodItem> { $0.lastUsed == nil },
                                                   sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            unused.fetchLimit = max(1, limit)
            candidates = modelContext.fetchOrEmpty(used) + modelContext.fetchOrEmpty(unused)
        } else {
            // The name match runs in the store. The brand is optional, and
            // SwiftData can't turn `(brand ?? "").localizedStandardContains`
            // into SQL (it throws an Objective-C exception at fetch time), so
            // the brand match reads only foods that have a brand.
            let byName = modelContext.fetchOrEmpty(FetchDescriptor<FoodItem>(
                predicate: #Predicate<FoodItem> { $0.name.localizedStandardContains(needle) }))
            let branded = modelContext.fetchOrEmpty(FetchDescriptor<FoodItem>(
                predicate: #Predicate<FoodItem> { $0.brand != nil }))
            var seen = Set<PersistentIdentifier>()
            candidates = (byName + branded).filter { food in
                guard seen.insert(food.persistentModelID).inserted else { return false }
                return food.name.lowercased().contains(needle) || (food.brand?.lowercased().contains(needle) ?? false)
            }
        }
        // Newest use first, falling back to creation; ties newest created first.
        let ordered = candidates.sorted { lhs, rhs in
            let left = lhs.lastUsed ?? lhs.createdAt
            let right = rhs.lastUsed ?? rhs.createdAt
            return left != right ? left > right : lhs.createdAt > rhs.createdAt
        }
        return Array(ordered.prefix(limit))
    }

    /// True when at least one food is stored (one-row fetch).
    func hasFoods() -> Bool {
        var descriptor = FetchDescriptor<FoodItem>()
        descriptor.fetchLimit = 1
        return modelContext.fetchFirstOrNil(descriptor) != nil
    }

    // MARK: - Repeat meals

    /// Cached use dates, bounded to fourteen local dates. Throws store fetch errors.
    func recentFoods(asOf: Date = Date(), limit: Int = 30) throws -> [FoodItem] {
        let start = calendar.date(byAdding: .day, value: -13, to: calendar.startOfDay(for: asOf)) ?? asOf
        let missing = Date.distantPast
        var query = FetchDescriptor<FoodItem>(
            predicate: #Predicate { ($0.lastUsed ?? missing) >= start && ($0.lastUsed ?? missing) <= asOf },
            sortBy: [SortDescriptor(\.lastUsed, order: .reverse)])
        query.fetchLimit = max(1, limit)
        return try modelContext.fetch(query)
    }

    /// Stored usage counts, excluding photo guesses. Throws store fetch errors.
    func frequentFoods(limit: Int = 30) throws -> [FoodItem] {
        let excluded = FoodSource.photoEstimate.rawValue
        var query = FetchDescriptor<FoodItem>(
            predicate: #Predicate { $0.useCount > 0 && $0.source != excluded },
            sortBy: [SortDescriptor(\.useCount, order: .reverse), SortDescriptor(\.lastUsed, order: .reverse)])
        query.fetchLimit = max(1, limit)
        return try modelContext.fetch(query)
    }

    /// Most recently used saved meals first. Throws store fetch errors.
    func savedMeals() throws -> [SavedMeal] {
        try modelContext.fetch(FetchDescriptor<SavedMeal>(sortBy: [
            SortDescriptor(\.lastUsed, order: .reverse), SortDescriptor(\.createdAt, order: .reverse)]))
    }

    /// Bounded to fourteen local dates. Whole meals retain their exact portions.
    func recentMeals(asOf: Date = Date()) throws -> [RecentNutritionMeal] {
        let start = calendar.date(byAdding: .day, value: -13, to: calendar.startOfDay(for: asOf)) ?? asOf
        let entries = try modelContext.fetch(FetchDescriptor<FoodEntry>(
            predicate: #Predicate { $0.date >= start && $0.loggedAt <= asOf },
            sortBy: [SortDescriptor(\.loggedAt, order: .reverse)]))
        let grouped = Dictionary(grouping: entries) { "\($0.date.timeIntervalSince1970)-\($0.meal)" }
        // Foods keep the order they were logged in, so a repeated meal reads
        // and copies the same way; the most recently touched meal leads.
        return grouped.map { key, rows in
            let ordered = rows.sorted { $0.loggedAt < $1.loggedAt }
            return RecentNutritionMeal(id: key, date: ordered[0].date, slot: ordered[0].mealSlot, entries: ordered)
        }.sorted { ($0.entries.last?.loggedAt ?? $0.date) > ($1.entries.last?.loggedAt ?? $1.date) }
    }

    /// Saves the selected meal's snapshots. Throws before mutation for invalid input.
    @discardableResult
    func saveMeal(name: String, entries: [FoodEntry]) throws -> SavedMeal {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw NutritionError.emptyName }
        let portions = entries.map(NutritionPortion.init)
        try validate(portions)
        let meal = SavedMeal(name: name)
        try modelContext.transaction {
            modelContext.insert(meal)
            meal.items = portions.enumerated().map { index, portion in
                let item = SavedMealItem(food: portion.foodSnapshot(), servings: portion.servings, orderIndex: index)
                item.foodID = portion.foodID
                item.meal = meal
                return item
            }
            try modelContext.save()
        }
        return meal
    }

    /// Appends a saved meal atomically; its snapshot remains stable if a food changes.
    @discardableResult
    func logSavedMeal(_ meal: SavedMeal, to slot: MealSlot, at date: Date = Date()) throws -> [FoodEntry] {
        try logPortions(meal.orderedItems.map(NutritionPortion.init), slots: nil,
                        to: slot, at: date, savedMeal: meal)
    }

    /// Explicit copy action. Source entries are untouched and Health IDs are fresh.
    @discardableResult
    func copyEntries(_ entries: [FoodEntry], to date: Date, meal: MealSlot? = nil) throws -> [FoodEntry] {
        try logPortions(entries.map(NutritionPortion.init), slots: meal == nil ? entries.map(\.mealSlot) : nil,
                        to: meal ?? .snack, at: date, savedMeal: nil)
    }

    private func validate(_ portions: [NutritionPortion]) throws {
        guard !portions.isEmpty else { throw NutritionError.emptyMeal }
        for portion in portions {
            guard portion.servings.isFinite, portion.servings > 0 else { throw NutritionError.invalidServings }
            guard portion.macros.scaled(by: portion.servings).isFinite,
                  portion.servingSize.isFinite, portion.servingSize > 0 else { throw NutritionError.invalidNumber }
        }
    }

    private func logPortions(_ portions: [NutritionPortion], slots: [MealSlot]?, to slot: MealSlot,
                             at date: Date, savedMeal: SavedMeal?) throws -> [FoodEntry] {
        try validate(portions)
        let foods = try modelContext.fetch(FetchDescriptor<FoodItem>())
        var result: [FoodEntry] = []
        let dayStart = calendar.startOfDay(for: date)
        try modelContext.transaction {
            for (index, portion) in portions.enumerated() {
                let targetSlot = slots?[index] ?? slot
                let slotTime = calendar.isDateInToday(date) ? date
                    : calendar.date(bySettingHour: targetSlot.defaultHour, minute: 0, second: 0, of: date) ?? date
                // Items would otherwise share one timestamp and the day list,
                // sorted by time, could show them in any order. The last item
                // lands exactly on the slot time; none precede the day.
                let stepBack = portions.count - 1 - index
                let timestamp = max(dayStart, calendar.date(byAdding: .second, value: -stepBack, to: slotTime) ?? slotTime)
                let entry = FoodEntry(date: dayStart, loggedAt: timestamp,
                                      meal: targetSlot, food: portion.foodSnapshot(), servings: portion.servings)
                entry.foodID = portion.foodID
                modelContext.insert(entry)
                if let food = foods.first(where: { $0.id == portion.foodID }) {
                    food.useCount += 1
                    food.lastUsed = max(food.lastUsed ?? .distantPast, timestamp)
                }
                result.append(entry)
            }
            if let savedMeal {
                savedMeal.useCount += 1
                savedMeal.lastUsed = max(savedMeal.lastUsed ?? .distantPast, date)
            }
            try modelContext.save()
        }
        var writes: [Task<Void, Never>] = []
        for entry in result {
            dispatchHealthKitWrite(for: entry, replacing: [])
            if let task = lastHealthKitTask { writes.append(task) }
        }
        lastHealthKitTask = Task { for write in writes { await write.value } }
        NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
        return result
    }

    // MARK: - Entries

    /// Logs `servings` of `food` to the day containing `loggedAt` (user
    /// calendar) and mirrors it to HealthKit off the main path.
    @discardableResult
    func logEntry(food: FoodItem, servings: Double, meal: MealSlot, at loggedAt: Date = Date()) throws -> FoodEntry {
        guard servings.isFinite, servings > 0 else { throw NutritionError.invalidServings }
        guard food.macros.scaled(by: servings).isFinite else { throw NutritionError.invalidNumber }
        let entry = FoodEntry(date: calendar.startOfDay(for: loggedAt),
                              loggedAt: loggedAt,
                              meal: meal,
                              food: food,
                              servings: servings)
        modelContext.insert(entry)
        food.useCount += 1
        food.lastUsed = max(food.lastUsed ?? .distantPast, loggedAt)
        try modelContext.save()
        logger.info("Logged \(food.name, privacy: .private) x\(servings, privacy: .public) as \(meal.rawValue, privacy: .public)")
        dispatchHealthKitWrite(for: entry, replacing: [])
        return entry
    }

    /// Changes servings or meal. HealthKit gets the old samples removed and
    /// the entry rewritten, so Apple Health never shows both versions.
    func updateEntry(_ entry: FoodEntry, servings: Double, meal: MealSlot) throws {
        guard servings.isFinite, servings > 0 else { throw NutritionError.invalidServings }
        guard entry.perServing.scaled(by: servings).isFinite else { throw NutritionError.invalidNumber }
        entry.servings = servings
        entry.mealSlot = meal
        let previous = entry.healthKitSampleIDs
        entry.healthKitSampleIDs = []
        entry.healthKitSyncedAt = nil
        try modelContext.save()
        dispatchHealthKitWrite(for: entry, replacing: previous)
    }

    /// Explicit user action (CLAUDE.md allowed-deletion list). Removes the
    /// HealthKit samples too so Apple Health matches the app.
    func deleteEntry(_ entry: FoodEntry) throws {
        let entryID = entry.id
        let previous = entry.healthKitSampleIDs
        let name = entry.name
        modelContext.delete(entry)
        try modelContext.save()
        dispatchHealthKitDelete(entryID: entryID, sampleIDs: previous, name: name)
    }

    func entries(for date: Date) -> [FoodEntry] {
        let day = calendar.startOfDay(for: date)
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return [] }
        return modelContext.fetchOrEmpty(
            FetchDescriptor<FoodEntry>(
                predicate: #Predicate<FoodEntry> { $0.date >= day && $0.date < next },
                sortBy: [SortDescriptor(\.loggedAt, order: .forward)]
            )
        )
    }

    func summary(for date: Date) -> NutritionDaySummary {
        let day = calendar.startOfDay(for: date)
        return Self.summary(date: day,
                            entries: entries(for: day),
                            targets: targets(for: day),
                            activeEnergyKcal: dailyLog(for: day)?.activeEnergyBurnedKcal)
    }

    /// Pure assembly shared with views that already hold @Query rows.
    static func summary(date: Date,
                        entries: [FoodEntry],
                        targets: NutritionTargets?,
                        activeEnergyKcal: Double?) -> NutritionDaySummary {
        NutritionDaySummary(date: date,
                            consumed: MacroTotals.sum(entries.map(\.totals)),
                            targets: targets?.values,
                            activeEnergyKcal: activeEnergyKcal,
                            entryCount: entries.count)
    }

    private func dailyLog(for day: Date) -> DailyLog? {
        modelContext.fetchFirstOrNil(
            FetchDescriptor<DailyLog>(predicate: #Predicate<DailyLog> { $0.date == day && $0.supersededAt == nil })
        )
    }

    // MARK: - HealthKit

    var nutritionAuthorizationStatus: HKAuthorizationStatus {
        get async {
            guard let healthKit else { return .notDetermined }
            return await Task.detached(priority: .utility) {
                healthKit.nutritionAuthorizationStatus()
            }.value
        }
    }

    /// First open of the nutrition surface asks once. Denied is a legitimate
    /// answer; logging keeps working locally either way.
    @discardableResult
    func requestNutritionAuthorizationIfNeeded() async -> HKAuthorizationStatus {
        guard let healthKit else { return .notDetermined }
        let status = await nutritionAuthorizationStatus
        guard status == .notDetermined else { return status }
        do {
            _ = try await healthKit.requestNutritionAuthorization()
        } catch {
            logger.warning("Nutrition authorization request failed: \(error.localizedDescription, privacy: .public)")
        }
        return await nutritionAuthorizationStatus
    }

    private func dispatchHealthKitWrite(for entry: FoodEntry, replacing previous: [UUID]) {
        guard let healthKit else { return }
        let sample = Self.nutritionSample(for: entry)
        let container = modelContext.container
        lastHealthKitTask = Self.enqueueHealthKitOperation(entryID: entry.id) {
            // Authorization is synchronous IPC too. Read it on this background
            // task, after earlier writes finish, so logging never waits on Health.
            guard healthKit.nutritionAuthorizationStatus() == .sharingAuthorized else { return }
            let outcome = await Self.withRetry {
                // Delete first so an edit never leaves both versions in Health.
                try await healthKit.deleteNutrition(entryID: sample.entryID, sampleIDs: previous)
                return try await healthKit.saveNutrition(sample)
            }
            switch outcome {
            case .success(let ids):
                await Self.markSynced(sample: sample, sampleIDs: ids, container: container)
            case .failure(let error, let attempts):
                await Self.persistFailure(description: "Nutrition write (\(sample.name)): \(error.localizedDescription)",
                                          date: sample.date,
                                          kcal: sample.calories,
                                          attempts: attempts,
                                          container: container)
            }
        }
    }

    private func dispatchHealthKitDelete(entryID: UUID, sampleIDs: [UUID], name: String) {
        guard let healthKit else { return }
        let container = modelContext.container
        lastHealthKitTask = Self.enqueueHealthKitOperation(entryID: entryID) {
            guard healthKit.nutritionAuthorizationStatus() == .sharingAuthorized else { return }
            let outcome = await Self.withRetry {
                try await healthKit.deleteNutrition(entryID: entryID, sampleIDs: sampleIDs)
                return []
            }
            if case .failure(let error, let attempts) = outcome {
                await Self.persistFailure(description: "Nutrition delete (\(name)): \(error.localizedDescription)",
                                          date: Date(),
                                          kcal: nil,
                                          attempts: attempts,
                                          container: container)
            }
        }
    }

    private static func enqueueHealthKitOperation(
        entryID: UUID,
        operation: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        let previous = healthKitOperations[entryID]?.task
        let token = UUID()
        let task = Task.detached(priority: .utility) {
            await previous?.value
            await operation()
            await removeFinishedHealthKitOperation(entryID: entryID, token: token)
        }
        healthKitOperations[entryID] = (token, task)
        return task
    }

    private static func removeFinishedHealthKitOperation(entryID: UUID, token: UUID) {
        guard healthKitOperations[entryID]?.token == token else { return }
        healthKitOperations.removeValue(forKey: entryID)
    }

    private static func nutritionSample(for entry: FoodEntry) -> NutritionSample {
        let totals = entry.totals
        return NutritionSample(entryID: entry.id, name: entry.name, date: entry.loggedAt,
                               calories: totals.calories, protein: totals.protein,
                               carbs: totals.carbs, fat: totals.fat, fiber: totals.fiber, sugar: totals.sugar)
    }

    private enum RetryOutcome {
        case success([UUID])
        case failure(any Error, Int)
    }

    /// Three attempts with 250 ms then 500 ms backoff, like
    /// SessionLifecycleService. Cancellation ends the loop early.
    nonisolated private static func withRetry(_ operation: @Sendable () async throws -> [UUID]) async -> RetryOutcome {
        var attempt = 0
        var lastError: (any Error)?
        while attempt < maxHealthKitAttempts {
            do {
                return .success(try await operation())
            } catch {
                attempt += 1
                lastError = error
                Logger.healthkit.warning(
                    "Nutrition HK attempt \(attempt, privacy: .public) failed: \(error.localizedDescription, privacy: .public)"
                )
                if attempt < maxHealthKitAttempts {
                    do {
                        try await Task.sleep(for: .milliseconds(250 * (1 << (attempt - 1))))
                    } catch {
                        break
                    }
                }
            }
        }
        return .failure(lastError ?? HealthKitError.dataNotAvailable, attempt)
    }

    private static func markSynced(sample: NutritionSample, sampleIDs: [UUID], container: ModelContainer) {
        let context = container.mainContext
        let entryID = sample.entryID
        // The entry may have been edited or deleted while the write was in
        // flight. Only the matching revision may mark the local row synced.
        guard let entry = context.fetchFirstOrNil(
            FetchDescriptor<FoodEntry>(predicate: #Predicate<FoodEntry> { $0.id == entryID })
        ), nutritionSample(for: entry) == sample else { return }
        entry.healthKitSampleIDs = sampleIDs
        entry.healthKitSyncedAt = Date()
        do {
            try context.save()
        } catch {
            Logger.healthkit.error("Could not record nutrition sample ids: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func persistFailure(description: String,
                                       date: Date,
                                       kcal: Double?,
                                       attempts: Int,
                                       container: ModelContainer) {
        let context = container.mainContext
        let failure = HealthKitWriteFailure(timestamp: Date(),
                                            activityTypeRaw: 0,
                                            startTime: date,
                                            endTime: date,
                                            totalEnergyKcal: kcal,
                                            totalDistanceMeters: nil,
                                            errorDescription: description,
                                            retryCount: attempts)
        context.insert(failure)
        do {
            try context.save()
        } catch {
            Logger.healthkit.error("Could not persist nutrition HK failure: \(error.localizedDescription, privacy: .public)")
        }
        Logger.healthkit.error("Nutrition HK write exhausted retries: \(description, privacy: .private)")
    }

    private static func blankToNil(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
