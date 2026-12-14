import Foundation

/// Builds today's workout from the user's own data, with no network and no
/// API key. Pure and deterministic: the same input always gives the same plan.
///
/// Order of decisions:
/// 1. Today's scheduled training block picks the activity (lift, basketball,
///    swim or a cardio activity). With nothing scheduled: an easy walk after
///    a load spike or a heavy day, or once the week's training days are done;
///    otherwise a lift.
/// 2. A lift trains the most rested region (legs, back and arms, or chest and
///    shoulders), skipping groups trained in the last 2 days, adds InBody
///    focus groups that are short of their weekly sets, then the next region
///    and core while the time budget allows. Exercises come from the user's
///    history first (loads from ProgressionEngine), else the built-in catalog.
/// 3. PrescriptionGuard applies the recovery verdict and Achilles limits.
enum LocalWorkoutPlanner {
    struct ScheduledBlock: Equatable, Sendable {
        /// ScheduleBlock.module ("lift_a", "basketball", "swim", "cycling", ...).
        var module: String
        var activity: String
        var minutes: Int?

        init(module: String, activity: String = "", minutes: Int? = nil) {
            self.module = module
            self.activity = activity
            self.minutes = minutes
        }
    }

    struct HistoryExercise: Equatable, Sendable {
        var name: String
        var plannedSets: Int
        var repsMin: Int
        var repsMax: Int
        var sets: [ProgressionEngine.LoggedSet]

        init(name: String, plannedSets: Int = 3, repsMin: Int = 8, repsMax: Int = 12,
             sets: [ProgressionEngine.LoggedSet]) {
            self.name = name
            self.plannedSets = plannedSets
            self.repsMin = repsMin
            self.repsMax = repsMax
            self.sets = sets
        }
    }

    /// One finished lifting session.
    struct HistorySession: Equatable, Sendable {
        var date: Date
        var title: String
        var exercises: [HistoryExercise]
        var minutes: Int?
        var averageHeartRate: Int?
        /// Started from a plan lightened for a downgrade day: not a baseline.
        var lightened: Bool

        init(date: Date, title: String, exercises: [HistoryExercise], minutes: Int? = nil,
             averageHeartRate: Int? = nil, lightened: Bool = false) {
            self.date = date
            self.title = title
            self.exercises = exercises
            self.minutes = minutes
            self.averageHeartRate = averageHeartRate
            self.lightened = lightened
        }
    }

    struct LoadFlags: Equatable, Sendable {
        var spike = false
        var heavyYesterday = false
        var detraining = false

        init(spike: Bool = false, heavyYesterday: Bool = false, detraining: Bool = false) {
            self.spike = spike
            self.heavyYesterday = heavyYesterday
            self.detraining = detraining
        }
    }

    struct Input: Sendable {
        var date: Date
        var calendar: Calendar
        var scheduled: ScheduledBlock?
        var readiness: TrainingReadiness = .normal
        var readinessReason: String = ""
        var load = LoadFlags()
        var timeBudgetMinutes: Int
        /// Finished lifting sessions, any order; the planner uses the last 6 weeks.
        var history: [HistorySession] = []
        var trainingDaysThisWeek = 0
        var weeklyTargetDays = 3
        /// InBody focus areas when the focus is on ("Thighs", "Calves", "Forearms").
        var focusAreas: [String] = []
        var achillesRestricted = false
        var achillesPain: Int?

        init(date: Date, calendar: Calendar, scheduled: ScheduledBlock? = nil, timeBudgetMinutes: Int) {
            self.date = date
            self.calendar = calendar
            self.scheduled = scheduled
            self.timeBudgetMinutes = timeBudgetMinutes
        }

        var guardContext: PrescriptionGuard.Context {
            PrescriptionGuard.Context(readiness: readiness, readinessReason: readinessReason,
                                      achillesRestricted: achillesRestricted, achillesPain: achillesPain)
        }
    }

    static let source = "local-rules"
    /// Muscle recency window for rotation, in days.
    static let recencyDays = 14
    /// History window for loads, in days.
    static let historyDays = 42
    /// Days a muscle group rests after it was trained.
    static let recoveryDays = 2
    static let maxExercises = 8
    /// Shortest budget that still gets a lift; less becomes a walk.
    static let minimumLiftMinutes = 10

    /// The plan for `input`, already checked by PrescriptionGuard.
    static func plan(_ input: Input) -> WorkoutPlan {
        var plan = PrescriptionGuard.apply(basePlan(input), context: input.guardContext)
        plan.template.source = source
        return plan
    }

    // MARK: - Activity

    private enum Activity: Equatable {
        case lift(WorkoutPlan.Kind)
        case basketball
        case swim
        case cardio(String)
        case activeRecovery
    }

    /// Schedule modules that map to a custom activity by name.
    static let cardioActivities: [String: String] = [
        "running": "Running", "cycling": "Cycling", "walking": "Walking", "hiit": "HIIT",
        "yoga": "Yoga", "hiking": "Hiking", "cardio": "Cycling"
    ]

    private static func basePlan(_ input: Input) -> WorkoutPlan {
        let budget = max(1, input.timeBudgetMinutes)
        let (activity, why) = chooseActivity(input)
        switch activity {
        case .lift(let kind):
            guard budget >= minimumLiftMinutes else {
                return session(.custom, title: "Short Walk", activityName: "Walking", zone: "z2", minutes: max(5, budget),
                               rationale: "A short walk fits the time you have today.",
                               reasons: [why, "\(budget) min fits a short walk today"])
            }
            return liftPlan(kind: kind, input: input, scheduleReason: why)
        case .basketball:
            let minutes = sessionMinutes(scheduled: input.scheduled?.minutes, fallback: 60, budget: budget)
            return session(.basketball, title: "Court Session", activityName: nil, zone: "z3-z4", minutes: minutes,
                           rationale: "Play your scheduled game at a steady effort.",
                           reasons: [why, timeReason(minutes: minutes, budget: budget)])
        case .swim:
            let minutes = sessionMinutes(scheduled: input.scheduled?.minutes, fallback: 40, budget: budget)
            return session(.swim, title: "Pool Session", activityName: nil, zone: "z2-z3", minutes: minutes,
                           rationale: "Steady laps on your scheduled swim day.",
                           reasons: [why, timeReason(minutes: minutes, budget: budget)])
        case .cardio(let name):
            let minutes = sessionMinutes(scheduled: input.scheduled?.minutes, fallback: 30, budget: budget)
            return session(.custom, title: "\(name) Session", activityName: name, zone: "z2", minutes: minutes,
                           rationale: "Your scheduled cardio at a steady, conversational pace.",
                           reasons: [why, timeReason(minutes: minutes, budget: budget)])
        case .activeRecovery:
            let minutes = min(30, max(10, budget))
            return session(.custom, title: "Easy Walk", activityName: "Walking", zone: "z1-z2", minutes: minutes,
                           rationale: "An easy walk keeps you moving while you recover.",
                           reasons: [why, "Easy movement helps you recover"])
        }
    }

    private static func chooseActivity(_ input: Input) -> (Activity, String) {
        let day = weekdayName(input.date, calendar: input.calendar)
        if let block = input.scheduled {
            let module = block.module.lowercased()
            switch module {
            case "lift_a", "lift", "strength": return (.lift(.liftA), "\(day) is a lift day on your schedule")
            case "lift_b": return (.lift(.liftB), "\(day) is a lift day on your schedule")
            case "basketball": return (.basketball, "Basketball is on your schedule today")
            case "swim": return (.swim, "A swim is on your schedule today")
            default:
                if let name = cardioActivities[module] { return (.cardio(name), "\(name) is on your schedule today") }
            }
        }
        let target = min(7, max(1, input.weeklyTargetDays))
        let week = "\(input.trainingDaysThisWeek) of \(target) training days done this week"
        if input.load.spike { return (.activeRecovery, "Training load is above your usual") }
        if input.load.heavyYesterday { return (.activeRecovery, "Yesterday was heavier than usual") }
        if input.trainingDaysThisWeek >= target { return (.activeRecovery, week) }
        return (.lift(.liftA), week)
    }

    private static func sessionMinutes(scheduled: Int?, fallback: Int, budget: Int) -> Int {
        max(10, min(scheduled ?? fallback, budget))
    }

    private static func timeReason(minutes: Int, budget: Int) -> String {
        minutes < budget ? "About \(minutes) min" : "Fits your \(budget) min"
    }

    private static func session(_ kind: WorkoutPlan.Kind, title: String, activityName: String?, zone: String,
                                minutes: Int, rationale: String, reasons: [String]) -> WorkoutPlan {
        WorkoutPlan(kind: kind, title: title, rationale: rationale,
                    template: WorkoutPlan.Template(activityName: activityName, intensityZone: zone, durationMin: minutes,
                                                   reasons: reasons, estimatedMinutes: minutes))
    }

    // MARK: - Lifting

    /// Groups per region, larger muscles first.
    static let regionGroups: [MuscleGroup.Region: [MuscleGroup]] = [
        .lower: [.quads, .hamstrings, .glutes, .calves],
        .push: [.chest, .shoulders, .triceps],
        .pull: [.back, .biceps, .forearms]
    ]
    /// The groups whose last session dates a region.
    static let regionMajors: [MuscleGroup.Region: [MuscleGroup]] = [
        .lower: [.quads, .hamstrings], .push: [.chest, .shoulders], .pull: [.back]
    ]

    /// Weekly working sets for a focus area (HypertrophyRules' ranges).
    static func focusRange(_ area: String) -> ClosedRange<Int> {
        switch area.lowercased() {
        case "thighs": return 12...18
        case "calves": return 12...16
        default: return 8...15
        }
    }

    /// Weekly set ceiling for a group outside any focus area.
    static let weeklySetCap = 20

    private struct Recent {
        var lastTrained: [MuscleGroup: Date] = [:]
        var weeklySets: [MuscleGroup: Int] = [:]
        /// Exercise names per group, newest first, one spelling each.
        var vocabulary: [MuscleGroup: [String]] = [:]
        /// Per lowercased exercise name, newest first.
        var exerciseHistory: [String: [ProgressionEngine.ExerciseSession]] = [:]
    }

    private static func recent(_ input: Input) -> Recent {
        let calendar = input.calendar
        let today = calendar.startOfDay(for: input.date)
        let historyStart = calendar.date(byAdding: .day, value: -historyDays, to: today) ?? today
        let recencyStart = calendar.date(byAdding: .day, value: -recencyDays, to: today) ?? today
        let weekStart = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let sessions = input.history
            .filter { $0.date >= historyStart && $0.date <= input.date }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.title < $1.title }
        var result = Recent()
        var seenNames = Set<String>()
        for session in sessions {
            for exercise in session.exercises where !exercise.sets.isEmpty {
                let key = exercise.name.lowercased()
                result.exerciseHistory[key, default: []].append(ProgressionEngine.ExerciseSession(
                    date: session.date, sets: exercise.sets, plannedSets: exercise.plannedSets,
                    repsMin: exercise.repsMin, repsMax: exercise.repsMax, lightened: session.lightened))
                guard let group = MuscleGroup.classify(exercise.name) else { continue }
                if seenNames.insert(key).inserted { result.vocabulary[group, default: []].append(exercise.name) }
                if session.date >= recencyStart, result.lastTrained[group] == nil { result.lastTrained[group] = session.date }
                if session.date >= weekStart { result.weeklySets[group, default: 0] += exercise.sets.count }
            }
        }
        return result
    }

    private static func daysSince(_ date: Date?, input: Input) -> Int? {
        guard let date else { return nil }
        let calendar = input.calendar
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                       to: calendar.startOfDay(for: input.date)).day
    }

    private static func liftPlan(kind: WorkoutPlan.Kind, input: Input, scheduleReason: String) -> WorkoutPlan {
        let recent = recent(input)
        let budgetSeconds = max(minimumLiftMinutes, input.timeBudgetMinutes) * 60
        let focusGroups = input.focusAreas.flatMap(MuscleGroup.groups(forFocusArea:))
        let achillesLimited = input.guardContext.achillesLimited
        let skipCalves = (input.achillesPain ?? 0) >= 7

        func days(_ group: MuscleGroup) -> Int? { daysSince(recent.lastTrained[group], input: input) }
        func regionDays(_ region: MuscleGroup.Region) -> Int? {
            (regionMajors[region] ?? []).compactMap(days).min()
        }
        func areaSets(_ area: String) -> Int {
            MuscleGroup.allCases.filter { $0.focusArea == area }.reduce(0) { $0 + (recent.weeklySets[$1] ?? 0) }
        }
        func focusDeficit(_ group: MuscleGroup) -> Bool {
            guard focusGroups.contains(group), let area = group.focusArea else { return false }
            return areaSets(area) < focusRange(area).lowerBound
        }
        func underCap(_ group: MuscleGroup) -> Bool {
            if let area = group.focusArea, input.focusAreas.contains(where: { $0.caseInsensitiveCompare(area) == .orderedSame }) {
                return areaSets(area) < focusRange(area).upperBound
            }
            return (recent.weeklySets[group] ?? 0) < weeklySetCap
        }
        func rested(_ group: MuscleGroup) -> Bool { (days(group) ?? Int.max) >= recoveryDays }

        // Regions: focus regions first in ties, then legs, back, chest.
        var order: [MuscleGroup.Region] = []
        for region in focusGroups.map(\.region) + [.lower, .pull, .push] where !order.contains(region) && region != .core {
            order.append(region)
        }
        let restedRegions = order.filter { (regionDays($0) ?? Int.max) >= recoveryDays }
        let pool = restedRegions.isEmpty ? order : restedRegions
        func best(_ regions: [MuscleGroup.Region]) -> MuscleGroup.Region? {
            var choice: MuscleGroup.Region?
            var choiceDays = -1
            for region in regions {
                let value = regionDays(region) ?? 1_000
                if value > choiceDays { choice = region; choiceDays = value }
            }
            return choice
        }
        let primary = best(pool) ?? .lower
        let secondary = best(pool.filter { $0 != primary })

        // The region's main groups, then focus groups (inside the region, or
        // calves and forearms from elsewhere), the region's other groups, the
        // next region, core.
        let primaryGroups = regionGroups[primary] ?? []
        var candidates = regionMajors[primary] ?? []
        func add(_ groups: [MuscleGroup]) {
            for group in groups where !candidates.contains(group) { candidates.append(group) }
        }
        add(focusGroups.filter { primaryGroups.contains($0) || $0 == .calves || $0 == .forearms })
        add(primaryGroups)
        add(secondary.flatMap { regionGroups[$0] } ?? [])
        add([.core])
        if skipCalves { candidates.removeAll { $0 == .calves } }
        var groups = candidates.filter { rested($0) && underCap($0) }
        if groups.isEmpty {
            groups = (regionGroups[primary] ?? []).filter { underCap($0) && !(skipCalves && $0 == .calves) }
        }
        if groups.isEmpty { groups = (regionGroups[primary] ?? []).filter { !(skipCalves && $0 == .calves) } }

        let restCompound = input.timeBudgetMinutes <= 20 ? 60 : input.timeBudgetMinutes <= 30 ? 90 : 120
        let restIsolation = input.timeBudgetMinutes <= 30 ? 60 : 75
        var used = Set<String>()
        var exercises: [WorkoutPlan.Exercise] = []
        var increases: [(name: String, step: Double)] = []
        var seconds = WorkoutPlan.warmUpSeconds

        for group in groups where exercises.count < maxExercises {
            guard let pick = chooseExercise(for: group, recent: recent, used: used, achillesLimited: achillesLimited)
            else { continue }
            // The whole 6 weeks: the engine leaves lightened sessions out
            // before it keeps the newest few.
            let history = recent.exerciseHistory[pick.name.lowercased()] ?? []
            // Today's verdict holds an increase on a downgrade day (the guard
            // then lightens the load), so no "+5 lb" sits beside "Lighter today".
            let target = ProgressionEngine.nextTarget(history: history, muscleGroup: group, readiness: input.readiness)
            let compound = isCompound(pick.name, group: group)
            let rest = compound ? restCompound : ([.calves, .forearms, .core].contains(group) ? 60 : restIsolation)
            var exercise = WorkoutPlan.Exercise(
                name: pick.name, muscleGroup: group, sets: focusDeficit(group) ? 4 : 3,
                repsMin: target?.repsMin ?? pick.repsMin, repsMax: target?.repsMax ?? pick.repsMax, rir: 2,
                weightLbs: target.flatMap { $0.weightLbs > 0 ? $0.weightLbs : nil }, restSec: rest,
                note: target.flatMap { $0.decision == .repeatLast ? nil : $0.sourceText })
            if seconds + WorkoutPlan.seconds(for: exercise) > budgetSeconds {
                exercise.sets = 2
                if !exercises.isEmpty, seconds + WorkoutPlan.seconds(for: exercise) > budgetSeconds { break }
            }
            if case .increase(let step)? = target?.decision { increases.append((exercise.name, step)) }
            used.insert(exercise.name.lowercased())
            exercises.append(exercise)
            seconds += WorkoutPlan.seconds(for: exercise)
        }

        let minutes = WorkoutPlan.estimatedMinutes(for: exercises)
        var reasons = [scheduleReason]
        let primaryDays = regionDays(primary)
        reasons.append(primaryDays.map { "\(primary.displayName) last trained \(dayText($0))" }
                       ?? "No \(primary.displayName.lowercased()) training in the last 2 weeks")
        if achillesLimited, exercises.contains(where: { $0.muscleGroup == MuscleGroup.calves.rawValue }) {
            reasons.append("Seated calf work for your Achilles")
        }
        if let focus = exercises.lazy.compactMap({ MuscleGroup(rawValue: $0.muscleGroup ?? "") })
            .first(where: focusDeficit), let area = focus.focusArea {
            reasons.append("\(area) at \(areaSets(area)) of \(focusRange(area).lowerBound) weekly sets")
        }
        if let first = increases.first {
            reasons.append("\(first.name): +\(ProgressionEngine.poundsText(first.step)) lb from last time")
        }
        reasons.append(minutes <= input.timeBudgetMinutes ? "Fits your \(input.timeBudgetMinutes) min" : "About \(minutes) min")

        let title: String
        switch primary {
        case .lower: title = "Leg Day"
        case .push: title = "Push Day"
        case .pull: title = "Pull Day"
        case .core: title = "Full Body"
        }
        return WorkoutPlan(kind: kind, title: title,
                           rationale: "Built from your recent training, schedule and recovery.",
                           template: WorkoutPlan.Template(exercises: exercises, reasons: Array(reasons.prefix(4)),
                                                          estimatedMinutes: minutes))
    }

    private struct Pick {
        let name: String
        let repsMin: Int
        let repsMax: Int
    }

    private static func chooseExercise(for group: MuscleGroup, recent: Recent, used: Set<String>,
                                       achillesLimited: Bool) -> Pick? {
        func allowed(_ name: String) -> Bool {
            !used.contains(name.lowercased())
                && !(achillesLimited && (PrescriptionGuard.isImpact(name) || PrescriptionGuard.isStandingCalfWork(name)))
        }
        for name in recent.vocabulary[group] ?? [] where allowed(name) {
            let entry = ExerciseCatalog.entry(named: name)
            let compound = isCompound(name, group: group)
            return Pick(name: name, repsMin: entry?.repsMin ?? (compound ? 8 : 10),
                        repsMax: entry?.repsMax ?? (compound ? 12 : 15))
        }
        for entry in ExerciseCatalog.options(for: group, achillesRestricted: achillesLimited) where allowed(entry.name) {
            return Pick(name: entry.name, repsMin: entry.repsMin, repsMax: entry.repsMax)
        }
        return nil
    }

    private static let isolationWords: Set<String> = ["extension", "curl", "raise", "fly", "flye", "kickback",
                                                       "pushdown", "crossover", "shrug"]

    static func isCompound(_ name: String, group: MuscleGroup) -> Bool {
        if let entry = ExerciseCatalog.entry(named: name) { return entry.compound }
        guard [.quads, .hamstrings, .glutes, .chest, .back, .shoulders].contains(group) else { return false }
        return !MuscleGroup.tokens(name).contains { isolationWords.contains($0) }
    }

    // MARK: - Copy

    static func dayText(_ days: Int) -> String {
        switch days {
        case ..<1: return "today"
        case 1: return "yesterday"
        default: return "\(days) days ago"
        }
    }

    /// English weekday name ("Monday"), independent of the device language.
    static func weekdayName(_ date: Date, calendar: Calendar) -> String {
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let index = calendar.component(.weekday, from: date) - 1
        return names.indices.contains(index) ? names[index] : "Today"
    }
}
