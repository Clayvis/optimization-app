import Foundation
import SwiftData

/// One pass over local history. A weekly day can count for several tracks,
/// but only once in each track, even after a second workout or meal.
struct AchievementProgress: Sendable {
    var totals: [AchievementMetric: Int] = [:]
    var daysThisWeek: [WeeklyGoal: Int] = [:]
    var trainingGoal = 3
    var week: [Date] = []
    var voyage = GrandLineInputs()

    func value(for definition: AchievementDefinition) -> Int {
        max(0, totals[definition.metric] ?? 0)
    }

    /// Only the next threshold per metric. Don't fill the first screen with
    /// several versions of the same goal. The user's pin takes priority.
    func next(earned: Set<String>, pin: String?, limit: Int = 4) -> [AchievementDefinition] {
        let locked = AchievementRegistry.allAchievements.filter { !earned.contains($0.id) }
        let ordered = locked.sorted { a, b in
            if a.id == pin || b.id == pin { return a.id == pin && b.id != pin }
            let left = Double(value(for: a)) / Double(a.target)
            let right = Double(value(for: b)) / Double(b.target)
            if left != right { return left > right }
            return a.target < b.target
        }
        var seen = Set<AchievementMetric>()
        return Array(ordered.filter { seen.insert($0.metric).inserted }.prefix(limit))
    }

    /// Capture preferences and the calendar once on the UI actor. A history
    /// scan passes values between actors, never live SwiftData objects.
    struct Request: Sendable {
        let calendar: Calendar
        let date: Date
        let trainingGoal: Int
        let targets: HydrationTargetsOz?
        let dailyOz: Double?

        @MainActor
        init(context: ModelContext, date: Date, timezone: TimeZone) throws {
            var calendar = UserCalendar.current(modelContext: context)
            calendar.timeZone = timezone
            self.calendar = calendar
            self.date = date
            let profile = try context.fetch(FetchDescriptor<UserProfile>()).first
            let localGoal = UserDefaults.standard.object(forKey: WeeklyWorkoutGoal.key) as? Int
            trainingGoal = WeeklyWorkoutGoal.clamped(profile?.metadata(WeeklyWorkoutGoal.key, as: Int.self)
                ?? localGoal ?? profile?.weeklyTrainingTargetSessions ?? 3)
            // MARK: try? justified - ProtocolRules supplies the fallback for unavailable bundled targets.
            targets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz
            dailyOz = profile.flatMap { HydrationGoal.dailyOz(for: $0) }
        }
    }

    /// Serialize overlapping board and Today scans. Each read gets its own
    /// context so it sees saves made since the previous visit.
    actor HistoryReader {
        static let shared = HistoryReader()

        func read(container: ModelContainer, request: Request) throws -> AchievementProgress {
            try Task.checkCancellation()
            return try AchievementProgress.read(from: ModelContext(container), request: request)
        }
    }

    static func read(from context: ModelContext, request: Request) throws -> Self {
        let calendar = request.calendar
        let date = request.date
        var result = Self()
        result.trainingGoal = request.trainingGoal
        let calendarWeek = DailyWorkoutProgress(workoutDates: [], exerciseMinutes: 0, sessionMinutes: 0,
            goalMinutes: 1, weeklyGoal: result.trainingGoal, asOf: date, calendar: calendar)
        result.week = calendarWeek.weekDays

        let logs = try context.fetch(FetchDescriptor<DailyLog>(
            predicate: #Predicate { $0.supersededAt == nil && $0.date <= date }))
        let workouts = try context.fetch(FetchDescriptor<WorkoutEvent>(
            predicate: #Predicate { $0.completed && $0.date <= date }))
        let counters = try context.fetch(FetchDescriptor<StreakCounter>())
        let blocks = try context.fetch(FetchDescriptor<ScheduleBlock>())
        result.voyage = GrandLineSnapshot.activity(logs: logs, workouts: workouts, counters: counters,
                                                  calendar: calendar, asOf: date)
        let training = Set(workouts.filter { DailyWorkoutProgress.earnsWorkoutCredit(source: $0.source) }
            .map { calendar.startOfDay(for: $0.date) })
        let food = try context.fetch(FetchDescriptor<FoodEntry>(predicate: #Predicate { $0.date <= date }))
        let mealDays = Set(food.filter { $0.servings > 0 }.map { calendar.startOfDay(for: $0.date) })

        // Match the Water screen, including personal targets and recorded training.
        let targets = request.targets?.followingSchedule(blocks: blocks).personalized(dailyOz: request.dailyOz)
        let efforts = try context.fetch(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate { $0.supersededAt == nil && $0.startDate <= date && $0.createdAt <= date }))
        let adjustment = HydrationRules.dailyTrainingAdjustments(HydrationTrainingAdjustment.sessions(from: efforts),
                                                                 calendar: calendar)
        var days: [WeeklyGoal: Set<Date>] = [.training: training, .nutrition: mealDays]
        var minutes: [AchievementMetric: Int] = [:]
        for log in logs {
            let day = calendar.startOfDay(for: log.date)
            let minimum = ProtocolRules.hydrationTargetMin(for: day, targets: targets, calendar: calendar,
                                                         trainingAdjustmentOz: adjustment[day] ?? 0)
            if log.waterOz >= minimum { days[.water, default: []].insert(day) }
            if ProtocolRules.learningDone(log: log) { days[.study, default: []].insert(day) }
            let subjects: [(WeeklyGoal, AchievementMetric, Int)] = [
                (.japanese, .japanese, log.japaneseMinutes), (.guitar, .guitar, log.guitarMinutes),
                (.coursework, .coursework, log.courseworkMinutes), (.music, .music, log.musicMinutes)
            ]
            for (subject, metric, amount) in subjects where amount > 0 {
                minutes[metric, default: 0] += amount
                days[subject, default: []].insert(day)
            }
            if subjects.filter({ $0.2 > 0 }).count >= 2 { days[.multiStudy, default: []].insert(day) }
        }

        let water = days[.water] ?? []
        let study = days[.study] ?? []
        days[.trainStudy] = training.intersection(study)
        days[.trainWater] = training.intersection(water)
        let week = Set(result.week)
        result.daysThisWeek = days.mapValues { $0.intersection(week).count }

        func mondays(_ dates: Set<Date>) -> Set<Date> {
            Set(dates.compactMap { day in
                let offset = 1 - ProtocolRules.isoWeekday(for: day, calendar: calendar)
                return calendar.date(byAdding: .day, value: offset, to: day)
            })
        }
        let balanced = mondays(training).intersection(mondays(water)).intersection(mondays(study))
        var values = minutes
        values[.workouts] = result.voyage.workoutsCompleted
        values[.activeDays] = result.voyage.daysAtSea
        values[.fasts] = result.voyage.fastsCompleted
        values[.minutes] = result.voyage.learningMinutes
        values[.foodDays] = mealDays.count
        values[.waterDays] = water.count
        values[.studyDays] = study.count
        values[.trainStudy] = days[.trainStudy]?.count
        values[.trainWater] = days[.trainWater]?.count
        values[.multiStudy] = days[.multiStudy]?.count
        values[.balancedWeeks] = balanced.count
        values[.activities] = Set(workouts.map(\.source).filter(DailyWorkoutProgress.earnsWorkoutCredit)).count

        try Task.checkCancellation()
        let lifts = try context.fetch(FetchDescriptor<LiftSession>(predicate: #Predicate { $0.date <= date }))
        let swims = try context.fetch(FetchDescriptor<SwimSession>(predicate: #Predicate { $0.date <= date }))
        values[.lifts] = lifts.count
        values[.swims] = swims.count
        values[.games] = try context.fetchCount(FetchDescriptor<BasketballSession>(predicate: #Predicate { $0.date <= date }))
        values[.custom] = try context.fetchCount(FetchDescriptor<CustomActivitySession>(predicate: #Predicate { $0.date <= date }))
        let volume = lifts.reduce(0.0) { $0 + max(0, $1.totalVolumeLbs) }
        let meters = swims.reduce(0.0) { $0 + max(0, $1.totalMeters) }
        values[.volume] = Int(min(1_000_000, volume))
        values[.meters] = Int(min(25_000, meters))
        values[.waterEntries] = try context.fetchCount(FetchDescriptor<HydrationEntry>(
            predicate: #Predicate { $0.date <= date && $0.amountOz > 0 }))
        let intentions = try context.fetch(FetchDescriptor<ImplementationIntention>(
            predicate: #Predicate { $0.createdAt <= date }))
        values[.intentions] = intentions.count
        values[.activeIntentions] = intentions.filter(\.active).count
        values[.insights] = try context.fetchCount(FetchDescriptor<CoachInsight>(
            predicate: #Predicate { $0.generatedAt <= date }))
        values[.schedule] = blocks.filter(\.isCustom).count
        let states = try context.fetch(FetchDescriptor<CharacterStateLog>(
            predicate: #Predicate { $0.timestamp <= date }))
        values[.mascot] = Set(states.map(\.stateRaw)).count
        func streak(_ domain: StreakDomain) -> Int {
            counters.first { $0.domain == domain.rawValue }?.currentStreak ?? 0
        }
        values[.dualStreak] = min(streak(.workout), streak(.learning))
        values[.tripleStreak] = min(streak(.workout), streak(.learning), streak(.hydration))
        let archives = try context.fetch(FetchDescriptor<ActivityArchive>(predicate: #Predicate { $0.date <= date }))
        let perfect = Set(archives.filter { $0.masterMetric >= 0.999 }.map { calendar.startOfDay(for: $0.date) })
        let high = Set(archives.filter { $0.masterMetric >= 0.75 }.map { calendar.startOfDay(for: $0.date) })
        values[.perfect] = perfect.count
        values[.highRun] = Self.longestRun(high, calendar: calendar)

        try Task.checkCancellation()
        try addHealthAndHabits(to: &values, context: context, request: request, logs: logs,
                               counters: counters, days: (water: water, study: study, training: training,
                                                          meals: mealDays))
        result.totals = values
        return result
    }

    /// Best runs of days in a row, Health signals already synced into the
    /// daily log, fast lengths and comebacks (Dec 2026 expansion).
    private static func addHealthAndHabits(
        to values: inout [AchievementMetric: Int], context: ModelContext, request: Request,
        logs: [DailyLog], counters: [StreakCounter],
        days: (water: Set<Date>, study: Set<Date>, training: Set<Date>, meals: Set<Date>)
    ) throws {
        let calendar = request.calendar
        let date = request.date
        func counter(_ domain: StreakDomain) -> StreakCounter? {
            counters.first { $0.domain == domain.rawValue }
        }
        func best(_ domain: StreakDomain) -> Int {
            max(counter(domain)?.currentStreak ?? 0, counter(domain)?.longestStreak ?? 0)
        }
        func current(_ domain: StreakDomain) -> Int { counter(domain)?.currentStreak ?? 0 }
        func logDays(_ include: (DailyLog) -> Bool) -> Set<Date> {
            Set(logs.filter(include).map { calendar.startOfDay(for: $0.date) })
        }

        values[.waterRun] = longestRun(days.water, calendar: calendar)
        values[.studyRun] = longestRun(days.study, calendar: calendar)
        values[.foodRun] = longestRun(days.meals, calendar: calendar)
        // The streak engine bridges scheduled rest days, so training and
        // fasting runs read its best rather than raw days in a row.
        values[.workoutRun] = best(.workout)
        values[.fastingRun] = best(.fasting)
        values[.fourStreaks] = min(current(.workout), current(.fasting), current(.hydration), current(.learning))
        values[.waterWorkoutStreak] = min(current(.workout), current(.hydration))

        // Same days the Voyage counts: water, learning or a closed fast, or a credited workout.
        var active = logDays { log in
            log.waterOz > 0 || ProtocolRules.learningMinutes(log: log) > 0 || log.fastEnd.map { $0 <= date } == true
        }
        active.formUnion(days.training)
        values[.activeRun] = longestRun(active, calendar: calendar)

        let drinks = try context.fetch(FetchDescriptor<HydrationEntry>(
            predicate: #Predicate { $0.date <= date && $0.amountOz > 0 }))
        values[.morningWater] = Set(drinks
            .filter { calendar.component(.hour, from: $0.date) < morningCutoffHour }
            .map { calendar.startOfDay(for: $0.date) }).count

        let rested = logDays { ($0.sleepHours ?? 0) >= 7 }
        values[.sleepNights] = logDays { ($0.sleepHours ?? 0) > 0 }.count
        values[.restedNights] = rested.count
        values[.restedRun] = longestRun(rested, calendar: calendar)
        values[.restedWaterDays] = rested.intersection(days.water).count
        values[.mindful] = logs.reduce(0) { $0 + max(0, $1.mindfulMinutes ?? 0) }
        values[.daylightDays] = logDays { ($0.timeInDaylightMinutes ?? 0) >= 30 }.count
        values[.standDays] = logDays { ($0.appleStandHours ?? 0) >= 12 }.count
        let stepDays = logDays { ($0.stepCount ?? 0) >= 10_000 }
        values[.stepDays] = stepDays.count
        values[.stepRun] = longestRun(stepDays, calendar: calendar)
        values[.steps] = logs.reduce(0) { $0 + max(0, $1.stepCount ?? 0) }
        values[.exerciseRun] = longestRun(logDays { ($0.appleExerciseMinutes ?? 0) >= 30 }, calendar: calendar)
        values[.comebacks] = comebackCount(days.training, minimumGapDays: 7, calendar: calendar)
        values[.weekendDays] = days.training.filter { ProtocolRules.isoWeekday(for: $0, calendar: calendar) >= 6 }.count

        let fastHours = logs.compactMap { log -> Double? in
            guard let start = log.fastStart, let end = log.fastEnd, end > start, end <= date else { return nil }
            return end.timeIntervalSince(start) / 3600
        }
        values[.longFasts] = fastHours.filter { $0 >= 16 }.count
        values[.extraLongFasts] = fastHours.filter { $0 >= 18 }.count
        values[.weighIns] = logDays { $0.weightLbs != nil }.count
        values[.scans] = try context.fetchCount(FetchDescriptor<InBodyScan>(predicate: #Predicate { $0.date <= date }))
        values[.labs] = try context.fetchCount(FetchDescriptor<LabDraw>(predicate: #Predicate { $0.date <= date }))
    }

    /// Local hour before which a drink counts toward the morning water achievements.
    static let morningCutoffHour = 10

    /// Times the user came back: a day in `days` reached after at least
    /// `minimumGapDays` days with none. A first day is no comeback.
    static func comebackCount(_ days: Set<Date>, minimumGapDays: Int, calendar: Calendar) -> Int {
        let sorted = Set(days.map { calendar.startOfDay(for: $0) }).sorted()
        var count = 0
        for (earlier, later) in zip(sorted, sorted.dropFirst()) {
            let gap = calendar.dateComponents([.day], from: earlier, to: later).day ?? 0
            if gap - 1 >= minimumGapDays { count += 1 }
        }
        return count
    }

    static func longestRun(_ days: Set<Date>, calendar: Calendar) -> Int {
        var best = 0
        var current = 0
        for day in days.sorted() {
            let previous = calendar.date(byAdding: .day, value: -1, to: day)
            current = previous.map(days.contains) == true ? current + 1 : 1
            best = max(best, current)
        }
        return best
    }
}
