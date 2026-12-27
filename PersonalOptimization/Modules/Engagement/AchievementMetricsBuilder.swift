import Foundation
import SwiftData

/// Reads stored data once and measures every `AchievementMetric`. Read only:
/// it never writes or deletes a row. Day math runs in the user calendar
/// (`UserCalendar`), so a day here is the same day the streak engine counts.
enum AchievementMetricsBuilder {

    /// Workout sources that are real sessions (not a freeze, travel or sick-day bridge).
    static let realWorkoutSources: Set<String> = [
        WorkoutEventSource.lift.rawValue, WorkoutEventSource.basketball.rawValue,
        WorkoutEventSource.swim.rawValue, WorkoutEventSource.custom.rawValue
    ]

    /// Hour (local) before which a drink counts toward the morning water achievement.
    static let morningCutoffHour = 10

    @MainActor
    static func build(modelContext: ModelContext, calendar: Calendar) -> AchievementMetricValues {
        let logs = modelContext.fetchOrEmpty(FetchDescriptor<DailyLog>()).filter { $0.supersededAt == nil }
        let hydration = modelContext.fetchOrEmpty(FetchDescriptor<HydrationEntry>())
        let workouts = modelContext.fetchOrEmpty(FetchDescriptor<WorkoutEvent>())
        let lifts = modelContext.fetchOrEmpty(FetchDescriptor<LiftSession>())
        let bball = modelContext.fetchOrEmpty(FetchDescriptor<BasketballSession>())
        let swims = modelContext.fetchOrEmpty(FetchDescriptor<SwimSession>())
        let customs = modelContext.fetchOrEmpty(FetchDescriptor<CustomActivitySession>())
        let foods = modelContext.fetchOrEmpty(FetchDescriptor<FoodEntry>())
        let scans = modelContext.fetchOrEmpty(FetchDescriptor<InBodyScan>())
        let labs = modelContext.fetchOrEmpty(FetchDescriptor<LabDraw>())
        let archives = modelContext.fetchOrEmpty(FetchDescriptor<ActivityArchive>())
        let counters = modelContext.fetchOrEmpty(FetchDescriptor<StreakCounter>())

        var v = AchievementMetricValues()
        let day: (Date) -> Date = { calendar.startOfDay(for: $0) }

        // Streaks
        func counter(_ domain: StreakDomain) -> StreakCounter? {
            counters.first { $0.domain == domain.rawValue }
        }
        let streakMetrics: [(StreakDomain, AchievementMetric, AchievementMetric)] = [
            (.hydration, .hydrationStreakBest, .hydrationStreakCurrent),
            (.workout, .workoutStreakBest, .workoutStreakCurrent),
            (.fasting, .fastingStreakBest, .fastingStreakCurrent),
            (.learning, .learningStreakBest, .learningStreakCurrent)
        ]
        for (domain, best, current) in streakMetrics {
            let row = counter(domain)
            let now = row?.currentStreak ?? 0
            v[current] = Double(now)
            v[best] = Double(max(now, row?.longestStreak ?? 0))
        }

        // Hydration
        v[.waterTotalOz] = logs.reduce(0) { $0 + max($1.waterOz, 0) }
        let drinkDays = Set(hydration.map { day($0.date) })
        v[.waterLoggedDays] = Double(drinkDays.count)
        let morningDays = Set(hydration
            .filter { calendar.component(.hour, from: $0.date) < morningCutoffHour }
            .map { day($0.date) })
        v[.morningWaterDays] = Double(morningDays.count)

        // Training
        let realWorkouts = workouts.filter { $0.completed && realWorkoutSources.contains($0.source) }
        let workoutDays = Set(realWorkouts.map { day($0.date) })
        v[.totalWorkouts] = Double(workouts.filter(\.completed).count)
        v[.liftVolumeLbs] = lifts.reduce(0) { $0 + $1.totalVolumeLbs }
        v[.workoutTypesUsed] = Double([lifts.count, bball.count, swims.count, customs.count].filter { $0 > 0 }.count)
        v[.basketballSessions] = Double(bball.count)
        v[.swimSessions] = Double(swims.count)
        v[.swimMeters] = swims.reduce(0) { $0 + $1.totalMeters }
        v[.bestThreeAWeekRun] = Double(longestWeekRun(eventDates: realWorkouts.map(\.date),
                                                      perWeek: 3, calendar: calendar))
        v[.comebacks] = Double(comebackCount(days: workoutDays, minimumGapDays: 7, calendar: calendar))
        v[.weekendWorkoutDays] = Double(workoutDays.filter {
            ProtocolRules.isoWeekday(for: $0, calendar: calendar) >= 6
        }.count)

        // Health-synced daily values
        func days(where predicate: (DailyLog) -> Bool) -> Set<Date> {
            Set(logs.filter(predicate).map { day($0.date) })
        }
        let exerciseDays = days { ($0.appleExerciseMinutes ?? 0) >= 30 }
        v[.bestExercise30Run] = Double(longestRun(of: exerciseDays, calendar: calendar))
        let stepDays = days { ($0.stepCount ?? 0) >= 10_000 }
        v[.steps10kDays] = Double(stepDays.count)
        v[.bestSteps10kRun] = Double(longestRun(of: stepDays, calendar: calendar))
        v[.totalSteps] = Double(logs.reduce(0) { $0 + max($1.stepCount ?? 0, 0) })

        let sleepNights = days { ($0.sleepHours ?? 0) > 0 }
        v[.sleepLoggedNights] = Double(sleepNights.count)
        let restedNights = days { ($0.sleepHours ?? 0) >= 7 }
        v[.sleep7hNights] = Double(restedNights.count)
        v[.bestSleep7hRun] = Double(longestRun(of: restedNights, calendar: calendar))
        v[.mindfulMinutes] = Double(logs.reduce(0) { $0 + max($1.mindfulMinutes ?? 0, 0) })
        v[.daylight30Days] = Double(days { ($0.timeInDaylightMinutes ?? 0) >= 30 }.count)
        v[.stand12Days] = Double(days { ($0.appleStandHours ?? 0) >= 12 }.count)

        // Nutrition and body
        let foodDays = Set(foods.map { day($0.date) })
        v[.foodLoggedDays] = Double(foodDays.count)
        v[.bestFoodLoggedRun] = Double(longestRun(of: foodDays, calendar: calendar))
        let fastHours = logs.compactMap { log -> Double? in
            guard let start = log.fastStart, let end = log.fastEnd, end > start else { return nil }
            return end.timeIntervalSince(start) / 3600
        }
        v[.fastsCompleted] = Double(logs.filter { $0.fastEnd != nil }.count)
        v[.fasts16h] = Double(fastHours.filter { $0 >= 16 }.count)
        v[.fasts18h] = Double(fastHours.filter { $0 >= 18 }.count)
        v[.weighInDays] = Double(days { $0.weightLbs != nil }.count)
        v[.inBodyScans] = Double(scans.count)
        v[.labDraws] = Double(labs.count)

        // Learning
        v[.learningMinutes] = Double(logs.reduce(0) { $0 + ProtocolRules.learningMinutes(log: $1) })
        let tracks: [(DailyLog) -> Int] = [{ $0.japaneseMinutes }, { $0.guitarMinutes },
                                           { $0.courseworkMinutes }, { $0.musicMinutes }]
        v[.learningTracksUsed] = Double(tracks.filter { minutes in logs.contains { minutes($0) > 0 } }.count)

        // Showing up: a day the user logged something themselves. Health
        // syncs (sleep, steps) do not count, the app has to be used.
        var active = drinkDays.union(foodDays).union(workoutDays)
        active.formUnion(days { $0.fastEnd != nil || ProtocolRules.learningMinutes(log: $0) > 0 })
        v[.activeDays] = Double(active.count)
        v[.bestActiveRun] = Double(longestRun(of: active, calendar: calendar))
        v[.perfectDays] = Double(archives.filter { $0.masterMetric >= 0.999 }.count)

        return v
    }

    // MARK: - Pure helpers

    /// Longest run of consecutive calendar days in `days` (any time of day; each
    /// is reduced to its start of day first).
    static func longestRun(of days: Set<Date>, calendar: Calendar) -> Int {
        let sorted = Set(days.map { calendar.startOfDay(for: $0) }).sorted()
        var best = 0
        var run = 0
        var previous: Date?
        for current in sorted {
            if let previous, calendar.date(byAdding: .day, value: 1, to: previous) == current {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
            previous = current
        }
        return best
    }

    /// Longest run of consecutive weeks with at least `perWeek` events.
    static func longestWeekRun(eventDates: [Date], perWeek: Int, calendar: Calendar) -> Int {
        var counts: [Date: Int] = [:]
        for date in eventDates {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { continue }
            counts[start, default: 0] += 1
        }
        let qualifying = counts.filter { $0.value >= perWeek }.keys.sorted()
        var best = 0
        var run = 0
        var previous: Date?
        for week in qualifying {
            if let previous, calendar.date(byAdding: .weekOfYear, value: 1, to: previous) == week {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
            previous = week
        }
        return best
    }

    /// Times the user came back: a day in `days` that follows the previous one
    /// after at least `minimumGapDays` days without any.
    static func comebackCount(days: Set<Date>, minimumGapDays: Int, calendar: Calendar) -> Int {
        let sorted = Set(days.map { calendar.startOfDay(for: $0) }).sorted()
        var count = 0
        for (earlier, later) in zip(sorted, sorted.dropFirst()) {
            let gap = calendar.dateComponents([.day], from: earlier, to: later).day ?? 0
            if gap - 1 >= minimumGapDays { count += 1 }
        }
        return count
    }
}
