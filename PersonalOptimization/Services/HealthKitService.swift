import Foundation
import HealthKit
import os

protocol HealthKitServiceProtocol: AnyObject, Sendable {
    func requestAuthorization() async throws -> Bool
    /// Saves a workout this app logged. Returns the saved workout (nil when
    /// HealthKit did not hand it back) so samples such as the user's effort
    /// rating can be related to it.
    @discardableResult
    func saveWorkout(activityType: HKWorkoutActivityType,
                     start: Date,
                     end: Date,
                     totalEnergyBurnedKcal: Double?,
                     totalDistanceMeters: Double?) async throws -> HKWorkout?

    // M4.2 — Fetch surface. Returns nil when unauthorized or no samples.
    // Never throws on missing data; only on HealthKit framework errors.
    func fetchLatestQuantity(_ identifier: HKQuantityTypeIdentifier,
                             unit: HKUnit,
                             on date: Date) async throws -> Double?
    func fetchSumQuantity(_ identifier: HKQuantityTypeIdentifier,
                          unit: HKUnit,
                          for date: Date) async throws -> Double?
    func fetchSleepHours(for date: Date) async throws -> Double?
    func fetchMindfulMinutes(for date: Date) async throws -> Double?
    func fetchWorkouts(in range: DateInterval) async throws -> [HKWorkout]

    // Live-session surface — arbitrary interval instead of day bounds, so
    // active workouts can show energy/distance/HR accumulated since start.
    // Defaulted (returns nil) in a protocol extension so existing fakes and
    // any future conformers stay source-compatible.
    func fetchSumQuantity(_ identifier: HKQuantityTypeIdentifier,
                          unit: HKUnit,
                          in interval: DateInterval) async throws -> Double?
    func fetchLatestQuantity(_ identifier: HKQuantityTypeIdentifier,
                             unit: HKUnit,
                             in interval: DateInterval) async throws -> Double?

    // Nutrition surface (Nutrition module, Phase 1). Meals are written as one
    // HKCorrelation(.food) of dietary samples tagged with the FoodEntry id so
    // an edit or delete can remove them before rewriting. Defaulted in the
    // protocol extension so existing conformers and fakes stay
    // source-compatible.
    func nutritionAuthorizationStatus() -> HKAuthorizationStatus
    func requestNutritionAuthorization() async throws -> Bool
    /// Returns the UUIDs of every object written (samples plus the correlation).
    func saveNutrition(_ sample: NutritionSample) async throws -> [UUID]
    /// Removes everything this app wrote for `entryID`, by tag and by the
    /// stored `sampleIDs`. Nothing to remove is not an error.
    func deleteNutrition(entryID: UUID, sampleIDs: [UUID]) async throws

    // Effort surface (SchemaV14 WorkoutEffortRecord). Per-workout heart rate,
    // energy and Apple workout effort scores (iOS 18 / watchOS 11 APIs, the
    // deployment targets). Defaulted in the protocol extension so fakes and
    // any future conformers stay source-compatible.
    /// Average and max heart rate plus the time-ordered readings in `interval`.
    /// No readings is not an error: the summary comes back empty.
    func heartRateSummary(in interval: DateInterval) async throws -> HeartRateSummary
    /// Duration, active energy and heart-rate average/max from the workout's
    /// own statistics.
    func workoutStatistics(for workout: HKWorkout) async throws -> WorkoutStatisticsSummary
    /// The user's effort rating and Apple's estimate related to `workout`.
    func effortScores(for workout: HKWorkout) async throws -> WorkoutEffortScores
    /// Saves a 1-10 workout effort score and relates it to `workout`.
    /// - Throws: `HealthKitError.invalidEffortScore` outside 1-10, HealthKit
    ///   errors when unauthorized or the relationship fails.
    func saveEffortScore(_ score: Double, relatedTo workout: HKWorkout) async throws
    /// Date of birth from Health, nil when unset or unauthorized.
    func fetchDateOfBirth() async -> Date?

    /// False until the person has answered the Apple Health permission sheet,
    /// and on devices without Health. Callers skip reads and writes quietly
    /// then: before the sheet, HealthKit answers every query with an
    /// "authorization not determined" error that is not a sync failure.
    /// Defaulted to true in the extension so fakes keep syncing.
    func healthAccessRequested() async -> Bool
    /// True when Health accepts workouts from this app. Writes wait for it
    /// instead of failing and retrying. Defaulted to true for fakes.
    func canSaveWorkouts() async -> Bool
}

extension HealthKitServiceProtocol {
    func fetchSumQuantity(_ identifier: HKQuantityTypeIdentifier,
                          unit: HKUnit,
                          in interval: DateInterval) async throws -> Double? { nil }
    func fetchLatestQuantity(_ identifier: HKQuantityTypeIdentifier,
                             unit: HKUnit,
                             in interval: DateInterval) async throws -> Double? { nil }
    func nutritionAuthorizationStatus() -> HKAuthorizationStatus { .notDetermined }
    func requestNutritionAuthorization() async throws -> Bool { false }
    func saveNutrition(_ sample: NutritionSample) async throws -> [UUID] { [] }
    func deleteNutrition(entryID: UUID, sampleIDs: [UUID]) async throws {}
    func heartRateSummary(in interval: DateInterval) async throws -> HeartRateSummary { .empty }
    func workoutStatistics(for workout: HKWorkout) async throws -> WorkoutStatisticsSummary {
        WorkoutStatisticsSummary(durationSeconds: workout.duration)
    }
    func effortScores(for workout: HKWorkout) async throws -> WorkoutEffortScores { .none }
    /// A conformer that cannot store the rating says so instead of dropping it.
    func saveEffortScore(_ score: Double, relatedTo workout: HKWorkout) async throws {
        throw HealthKitError.dataNotAvailable
    }
    func fetchDateOfBirth() async -> Date? { nil }
    func healthAccessRequested() async -> Bool { true }
    func canSaveWorkouts() async -> Bool { true }
}

/// Heart rate over an interval: HealthKit's average and max plus the
/// individual readings that zone time is built from.
struct HeartRateSummary: Sendable, Equatable {
    var average: Double?
    var maximum: Double?
    var samples: [TrainingLoad.HeartRateSample]

    init(average: Double? = nil, maximum: Double? = nil, samples: [TrainingLoad.HeartRateSample] = []) {
        self.average = average
        self.maximum = maximum
        self.samples = samples
    }

    static let empty = HeartRateSummary()
}

/// A workout's own statistics as HealthKit computed them.
struct WorkoutStatisticsSummary: Sendable, Equatable {
    var durationSeconds: Double
    var activeKcal: Double?
    var averageHR: Double?
    var maxHR: Double?

    init(durationSeconds: Double, activeKcal: Double? = nil, averageHR: Double? = nil, maxHR: Double? = nil) {
        self.durationSeconds = durationSeconds
        self.activeKcal = activeKcal
        self.averageHR = averageHR
        self.maxHR = maxHR
    }
}

/// Apple workout effort scores related to one workout, on the 1-10 scale.
struct WorkoutEffortScores: Sendable, Equatable {
    /// `workoutEffortScore`: the user's rating (entered here, on the watch or in Fitness).
    var user: Double?
    /// `estimatedWorkoutEffortScore`: Apple's estimate.
    var estimated: Double?

    init(user: Double? = nil, estimated: Double? = nil) {
        self.user = user
        self.estimated = estimated
    }

    static let none = WorkoutEffortScores()
}

/// A logged meal's nutrition as HealthKit will see it. A value so the write
/// can leave the main actor and so fakes can record exactly what was sent.
struct NutritionSample: Sendable, Equatable {
    let entryID: UUID
    let name: String
    let date: Date
    let calories: Double
    let protein: Double
    let carbs: Double
    let fat: Double
    let fiber: Double?
    let sugar: Double?

    init(entryID: UUID, name: String, date: Date, calories: Double, protein: Double,
         carbs: Double, fat: Double, fiber: Double? = nil, sugar: Double? = nil) {
        self.entryID = entryID
        self.name = name
        self.date = date
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.fiber = fiber
        self.sugar = sugar
    }
}

enum HealthKitError: LocalizedError {
    case dataNotAvailable
    case authorizationDenied
    case invalidEffortScore(Double)

    var errorDescription: String? {
        switch self {
        case .dataNotAvailable: return "HealthKit not available on this device"
        case .authorizationDenied: return "HealthKit authorization was denied"
        case .invalidEffortScore: return "Effort must be from 1 to 10"
        }
    }
}

final class LiveHealthKitService: HealthKitServiceProtocol, @unchecked Sendable {

    static let shared = LiveHealthKitService()

    private let store = HKHealthStore()
    private let logger = Logger.healthkit

    private init() {}

    func healthAccessRequested() async -> Bool {
        guard let status = await Self.workoutShareStatus() else { return false }
        return status != .notDetermined
    }

    func canSaveWorkouts() async -> Bool {
        await Self.workoutShareStatus() == .sharingAuthorized
    }

    /// Workout share status, nil without Health on this device. The
    /// synchronous status query can wait on the Health daemon, so it runs
    /// off the caller's actor. Workouts were in the very first permission
    /// request, so `.notDetermined` means the sheet was never answered.
    private static func workoutShareStatus() async -> HKAuthorizationStatus? {
        await Task.detached(priority: .utility) { () -> HKAuthorizationStatus? in
            guard HKHealthStore.isHealthDataAvailable() else { return nil }
            return HKHealthStore().authorizationStatus(for: HKObjectType.workoutType())
        }.value
    }

    func requestAuthorization() async throws -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw HealthKitError.dataNotAvailable
        }

        // Workout metadata samples (energy + per-activity distance) need
        // their own share authorization or HKWorkoutBuilder.addSamples
        // throws and the workout lands in Health with no calories/distance.
        let writeTypes: Set<HKSampleType> = [
            HKObjectType.workoutType(),
            HKQuantityType(.dietaryWater),
            HKQuantityType(.bodyMass),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.distanceSwimming),
            HKQuantityType(.distanceCycling),
            // Effort ratings entered in the app, related to the workout.
            HKQuantityType(.workoutEffortScore)
        ]

        // M4.2 — expanded read scope. Each addition surfaces a specific
        // signal either to CoachContext (HR recovery, respiratory rate,
        // mindful min, time in daylight) or to TrendAnalyticsService
        // (body comp, dietary intake, ambient noise).
        var readTypes: Set<HKObjectType> = [
            HKObjectType.workoutType(),
            HKQuantityType(.heartRate),
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.walkingHeartRateAverage),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.basalEnergyBurned),
            HKQuantityType(.stepCount),
            HKQuantityType(.vo2Max),
            HKQuantityType(.bodyMass),
            HKQuantityType(.height),
            HKQuantityType(.distanceSwimming),
            HKQuantityType(.distanceCycling),
            HKCharacteristicType(.dateOfBirth),
            HKCharacteristicType(.biologicalSex),
            HKCategoryType(.sleepAnalysis),
            HKQuantityType(.respiratoryRate),
            HKQuantityType(.oxygenSaturation),
            HKQuantityType(.bodyFatPercentage),
            HKQuantityType(.leanBodyMass),
            HKQuantityType(.heartRateRecoveryOneMinute),
            HKQuantityType(.appleExerciseTime),
            HKQuantityType(.appleStandTime),
            HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.walkingSpeed),
            HKQuantityType(.environmentalAudioExposure),
            HKQuantityType(.headphoneAudioExposure),
            HKQuantityType(.dietaryEnergyConsumed),
            HKQuantityType(.dietaryProtein),
            HKQuantityType(.dietaryCarbohydrates),
            HKQuantityType(.dietaryFatTotal),
            HKQuantityType(.dietaryCaffeine),
            HKCategoryType(.appleStandHour),
            HKCategoryType(.mindfulSession),
            // Per-workout effort: the user's rating and Apple's estimate.
            HKQuantityType(.workoutEffortScore),
            HKQuantityType(.estimatedWorkoutEffortScore)
        ]
        if #available(iOS 17.0, *) {
            readTypes.insert(HKQuantityType(.timeInDaylight))
        }
        if #available(iOS 16.0, *) {
            readTypes.insert(HKQuantityType(.appleSleepingWristTemperature))
        }

        try await store.requestAuthorization(toShare: writeTypes, read: readTypes)
        let status = store.authorizationStatus(for: HKObjectType.workoutType())
        return status == .sharingAuthorized
    }

    @discardableResult
    func saveWorkout(activityType: HKWorkoutActivityType,
                     start: Date,
                     end: Date,
                     totalEnergyBurnedKcal: Double?,
                     totalDistanceMeters: Double?) async throws -> HKWorkout? {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activityType

        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: nil)
        try await builder.beginCollection(at: start)

        var samples: [HKSample] = []
        if let kcal = totalEnergyBurnedKcal {
            let energySample = HKQuantitySample(
                type: HKQuantityType(.activeEnergyBurned),
                quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal),
                start: start,
                end: end
            )
            samples.append(energySample)
        }
        // Distance samples must use the activity-appropriate type; writing
        // everything as swim meters put basketball/run distance in the wrong
        // Health category. Swimming → distanceSwimming, cycling →
        // distanceCycling, everything else → distanceWalkingRunning.
        if let meters = totalDistanceMeters {
            let distanceIdentifier: HKQuantityTypeIdentifier
            switch activityType {
            case .swimming:
                distanceIdentifier = .distanceSwimming
            case .cycling:
                distanceIdentifier = .distanceCycling
            default:
                distanceIdentifier = .distanceWalkingRunning
            }
            let distanceSample = HKQuantitySample(
                type: HKQuantityType(distanceIdentifier),
                quantity: HKQuantity(unit: .meter(), doubleValue: meters),
                start: start,
                end: end
            )
            samples.append(distanceSample)
        }
        if !samples.isEmpty {
            try await builder.addSamples(samples)
        }

        try await builder.endCollection(at: end)
        let workout = try await builder.finishWorkout()
        logger.info("Saved \(activityType.rawValue, privacy: .public) workout to HealthKit")
        return workout
    }

    // MARK: - Nutrition (Nutrition module, Phase 1)

    private static let nutritionShareTypes: [HKQuantityType] = [
        HKQuantityType(.dietaryEnergyConsumed),
        HKQuantityType(.dietaryProtein),
        HKQuantityType(.dietaryCarbohydrates),
        HKQuantityType(.dietaryFatTotal),
        HKQuantityType(.dietaryFiber),
        HKQuantityType(.dietarySugar)
    ]

    func nutritionAuthorizationStatus() -> HKAuthorizationStatus {
        guard HKHealthStore.isHealthDataAvailable() else { return .sharingDenied }
        return store.authorizationStatus(for: HKQuantityType(.dietaryEnergyConsumed))
    }

    /// Asks for the dietary types (share + read) plus the two reads the
    /// nutrition day needs: active energy for the exercise adjustment and
    /// body mass for the weight trend. Separate from `requestAuthorization`
    /// on purpose: the spec asks for this on first open of the nutrition
    /// surface, not at launch. Returns true when energy write is authorized.
    func requestNutritionAuthorization() async throws -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthKitError.dataNotAvailable }
        let share = Set<HKSampleType>(Self.nutritionShareTypes.map { $0 as HKSampleType })
        var read = Set<HKObjectType>(Self.nutritionShareTypes.map { $0 as HKObjectType })
        read.insert(HKQuantityType(.activeEnergyBurned))
        read.insert(HKQuantityType(.bodyMass))
        try await store.requestAuthorization(toShare: share, read: read)
        let status = store.authorizationStatus(for: HKQuantityType(.dietaryEnergyConsumed))
        logger.info("Nutrition authorization status=\(status.rawValue, privacy: .public)")
        return status == .sharingAuthorized
    }

    func saveNutrition(_ sample: NutritionSample) async throws -> [UUID] {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthKitError.dataNotAvailable }
        let metadata: [String: Any] = [
            HKMetadataKeyFoodType: sample.name,
            HKMetadataKeyExternalUUID: sample.entryID.uuidString
        ]
        var objects = Set<HKSample>()
        func add(_ identifier: HKQuantityTypeIdentifier, _ value: Double?, _ unit: HKUnit) {
            guard let value, value > 0 else { return }
            objects.insert(HKQuantitySample(type: HKQuantityType(identifier),
                                            quantity: HKQuantity(unit: unit, doubleValue: value),
                                            start: sample.date,
                                            end: sample.date,
                                            metadata: metadata))
        }
        add(.dietaryEnergyConsumed, sample.calories, .kilocalorie())
        add(.dietaryProtein, sample.protein, .gram())
        add(.dietaryCarbohydrates, sample.carbs, .gram())
        add(.dietaryFatTotal, sample.fat, .gram())
        add(.dietaryFiber, sample.fiber, .gram())
        add(.dietarySugar, sample.sugar, .gram())
        // An all-zero entry (say, water logged as a food) has nothing Health
        // can store; HKCorrelation refuses an empty object set.
        guard !objects.isEmpty else { return [] }
        let correlation = HKCorrelation(type: HKCorrelationType(.food),
                                        start: sample.date,
                                        end: sample.date,
                                        objects: objects,
                                        metadata: metadata)
        try await store.save(correlation)
        logger.info("Saved food correlation with \(objects.count, privacy: .public) samples to HealthKit")
        return objects.map(\.uuid) + [correlation.uuid]
    }

    func deleteNutrition(entryID: UUID, sampleIDs: [UUID]) async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthKitError.dataNotAvailable }
        var types: [HKObjectType] = Self.nutritionShareTypes
        types.append(HKCorrelationType(.food))
        var predicates = [HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID,
                                                      allowedValues: [entryID.uuidString])]
        if !sampleIDs.isEmpty {
            predicates.append(HKQuery.predicateForObjects(with: Set(sampleIDs)))
        }
        for type in types {
            for predicate in predicates {
                do {
                    _ = try await store.deleteObjects(of: type, predicate: predicate)
                } catch let error as HKError where error.code == .errorNoData {
                    // Nothing of this type was written for the entry (a food
                    // with no fiber figure, an entry never synced). Not a failure.
                    continue
                }
            }
        }
    }

    // MARK: - Fetch surface (M4.2)

    func fetchLatestQuantity(_ identifier: HKQuantityTypeIdentifier,
                             unit: HKUnit,
                             on date: Date) async throws -> Double? {
        let quantityType = HKQuantityType(identifier)
        let (start, end) = dayBounds(for: date)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)

        return try await withCheckedThrowingContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
            let query = HKSampleQuery(
                sampleType: quantityType,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let sample = samples?.first as? HKQuantitySample else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: sample.quantity.doubleValue(for: unit))
            }
            store.execute(query)
        }
    }

    func fetchSumQuantity(_ identifier: HKQuantityTypeIdentifier,
                          unit: HKUnit,
                          for date: Date) async throws -> Double? {
        let quantityType = HKQuantityType(identifier)
        let (start, end) = dayBounds(for: date)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: quantityType,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, statistics, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let sum = statistics?.sumQuantity() else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: sum.doubleValue(for: unit))
            }
            store.execute(query)
        }
    }

    /// Sum of sleep "asleep" hours for the night ending on the given day.
    /// Window: 16 hours before noon of `date` → noon of `date`.
    func fetchSleepHours(for date: Date) async throws -> Double? {
        let calendar = Calendar.current
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        let start = calendar.date(byAdding: .hour, value: -16, to: noon) ?? date
        let predicate = HKQuery.predicateForSamples(withStart: start, end: noon, options: .strictStartDate)

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKCategoryType(.sleepAnalysis),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let asleepRaw: Set<Int> = [
                    HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
                    HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                    HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                    HKCategoryValueSleepAnalysis.asleepREM.rawValue
                ]
                let categories = (samples as? [HKCategorySample]) ?? []
                let seconds = categories
                    .filter { asleepRaw.contains($0.value) }
                    .reduce(0.0) { $0 + $1.endDate.timeIntervalSince($1.startDate) }
                continuation.resume(returning: seconds == 0 ? nil : seconds / 3600.0)
            }
            store.execute(query)
        }
    }

    func fetchMindfulMinutes(for date: Date) async throws -> Double? {
        let (start, end) = dayBounds(for: date)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKCategoryType(.mindfulSession),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let seconds = (samples ?? []).reduce(0.0) {
                    $0 + $1.endDate.timeIntervalSince($1.startDate)
                }
                continuation.resume(returning: seconds == 0 ? nil : seconds / 60.0)
            }
            store.execute(query)
        }
    }

    func fetchWorkouts(in range: DateInterval) async throws -> [HKWorkout] {
        let predicate = HKQuery.predicateForSamples(withStart: range.start, end: range.end, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            store.execute(query)
        }
    }

    // MARK: - Live-session interval fetches

    func fetchSumQuantity(_ identifier: HKQuantityTypeIdentifier,
                          unit: HKUnit,
                          in interval: DateInterval) async throws -> Double? {
        let quantityType = HKQuantityType(identifier)
        let predicate = HKQuery.predicateForSamples(
            withStart: interval.start, end: interval.end, options: .strictStartDate
        )
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: quantityType,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, statistics, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let sum = statistics?.sumQuantity() else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: sum.doubleValue(for: unit))
            }
            store.execute(query)
        }
    }

    func fetchLatestQuantity(_ identifier: HKQuantityTypeIdentifier,
                             unit: HKUnit,
                             in interval: DateInterval) async throws -> Double? {
        let quantityType = HKQuantityType(identifier)
        let predicate = HKQuery.predicateForSamples(
            withStart: interval.start, end: interval.end, options: .strictStartDate
        )
        return try await withCheckedThrowingContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
            let query = HKSampleQuery(
                sampleType: quantityType,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let sample = samples?.first as? HKQuantitySample else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: sample.quantity.doubleValue(for: unit))
            }
            store.execute(query)
        }
    }

    // MARK: - Effort surface (SchemaV14)

    private static let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())
    /// Upper bound on readings returned for one interval (a 3-hour watch
    /// workout at one reading every 5 seconds is about 2,200).
    private static let heartRateSampleLimit = 10_000

    func heartRateSummary(in interval: DateInterval) async throws -> HeartRateSummary {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthKitError.dataNotAvailable }
        let type = HKQuantityType(.heartRate)
        let predicate = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end,
                                                    options: .strictStartDate)
        let statistics: HKStatistics?
        do {
            statistics = try await HKStatisticsQueryDescriptor(
                predicate: .quantitySample(type: type, predicate: predicate),
                options: [.discreteAverage, .discreteMax]
            ).result(for: store)
        } catch let error as HKError where error.code == .errorNoData {
            // No readings in the window (no watch worn): an empty summary, not a failure.
            return .empty
        }
        let samples = try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)],
            limit: Self.heartRateSampleLimit
        ).result(for: store)
        return HeartRateSummary(
            average: statistics?.averageQuantity()?.doubleValue(for: Self.beatsPerMinute),
            maximum: statistics?.maximumQuantity()?.doubleValue(for: Self.beatsPerMinute),
            samples: samples.map {
                TrainingLoad.HeartRateSample(date: $0.startDate, bpm: $0.quantity.doubleValue(for: Self.beatsPerMinute))
            }
        )
    }

    func workoutStatistics(for workout: HKWorkout) async throws -> WorkoutStatisticsSummary {
        let heartRate = workout.statistics(for: HKQuantityType(.heartRate))
        let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))
        return WorkoutStatisticsSummary(
            durationSeconds: workout.duration,
            activeKcal: energy?.sumQuantity()?.doubleValue(for: .kilocalorie()),
            averageHR: heartRate?.averageQuantity()?.doubleValue(for: Self.beatsPerMinute),
            maxHR: heartRate?.maximumQuantity()?.doubleValue(for: Self.beatsPerMinute)
        )
    }

    func effortScores(for workout: HKWorkout) async throws -> WorkoutEffortScores {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthKitError.dataNotAvailable }
        let related = HKQuery.predicateForWorkoutEffortSamplesRelated(workout: workout, activity: nil)
        let user = try await latestEffortScore(.workoutEffortScore, predicate: related)
        let estimated = try await latestEffortScore(.estimatedWorkoutEffortScore, predicate: related)
        return WorkoutEffortScores(user: user, estimated: estimated)
    }

    func saveEffortScore(_ score: Double, relatedTo workout: HKWorkout) async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthKitError.dataNotAvailable }
        guard score.isFinite, (1...10).contains(score) else { throw HealthKitError.invalidEffortScore(score) }
        let sample = HKQuantitySample(
            type: HKQuantityType(.workoutEffortScore),
            quantity: HKQuantity(unit: .appleEffortScore(), doubleValue: score),
            start: workout.startDate,
            end: workout.endDate
        )
        try await store.save(sample)
        _ = try await store.relateWorkoutEffortSample(sample, with: workout, activity: nil)
        logger.info("Saved workout effort \(score, privacy: .public) related to a workout")
    }

    func fetchDateOfBirth() async -> Date? {
        // MARK: try? justified - an unset or unauthorized characteristic means "unknown"; callers fall back to defaults.
        guard let components = try? store.dateOfBirthComponents() else { return nil }
        return Calendar.current.date(from: components)
    }

    private func latestEffortScore(_ identifier: HKQuantityTypeIdentifier,
                                   predicate: NSPredicate) async throws -> Double? {
        let samples = try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(identifier), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        ).result(for: store)
        return samples.first?.quantity.doubleValue(for: .appleEffortScore())
    }

    // MARK: - Body characteristics (onboarding prefill)

    /// Snapshot of the body data HealthKit already knows, used to prefill
    /// the body-info form instead of making the user type it twice.
    /// Every field is optional: characteristics the user never granted or
    /// never set simply come back nil.
    struct BodyProfileSnapshot: Sendable {
        var dateOfBirth: Date?
        var biologicalSex: String?   // "male" | "female" | nil for other/unset
        var weightLbs: Double?
        var heightInches: Double?
    }

    /// Reads DOB + biological sex characteristics and the most recent body
    /// mass / height samples. Characteristic reads throw when unauthorized;
    /// those are swallowed into nils because prefill is best-effort.
    func fetchBodyProfile() async -> BodyProfileSnapshot {
        var snapshot = BodyProfileSnapshot()

        // MARK: try? justified - characteristics are optional prefill; unauthorized or unset reads mean "no value".
        if let components = try? store.dateOfBirthComponents(),
           let date = Calendar.current.date(from: components) {
            snapshot.dateOfBirth = date
        }
        // MARK: try? justified - same best-effort prefill contract as above.
        if let sexObject = try? store.biologicalSex() {
            switch sexObject.biologicalSex {
            case .male:   snapshot.biologicalSex = "male"
            case .female: snapshot.biologicalSex = "female"
            default:      snapshot.biologicalSex = nil
            }
        }

        let now = Date()
        let lookback = DateInterval(
            start: Calendar.current.date(byAdding: .year, value: -5, to: now) ?? now,
            end: now
        )
        // MARK: try? justified - missing samples mean "no value"; prefill continues with typed defaults.
        if let lbs = try? await fetchLatestQuantity(.bodyMass, unit: .pound(), in: lookback) {
            snapshot.weightLbs = lbs
        }
        // MARK: try? justified - same best-effort prefill contract as above.
        if let inches = try? await fetchLatestQuantity(.height, unit: .inch(), in: lookback) {
            snapshot.heightInches = inches
        }
        return snapshot
    }

    /// Writes a body-mass sample so weight edits made in the app reach the
    /// rest of the Health ecosystem. Fire-and-forget from Settings.
    /// - Throws: HealthKit framework errors (unauthorized, store unavailable).
    func saveBodyMass(lbs: Double, at date: Date = Date()) async throws {
        let sample = HKQuantitySample(
            type: HKQuantityType(.bodyMass),
            quantity: HKQuantity(unit: .pound(), doubleValue: lbs),
            start: date,
            end: date
        )
        try await store.save(sample)
        logger.info("Saved body mass \(lbs, privacy: .private) lbs to HealthKit")
    }

    // MARK: - Helpers

    private func dayBounds(for date: Date) -> (Date, Date) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? date
        return (start, end)
    }
}
