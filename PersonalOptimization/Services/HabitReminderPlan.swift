import Foundation

/// The reminders the user turned on in Settings, worked out ahead of time.
/// Pure: every input is a value, so the schedule can be tested without
/// SwiftData or UserNotifications. `HabitReminderInstaller` gathers the
/// inputs and hands the result to `NotificationService`.
///
/// Five reminders, each one per day at most:
/// - fast start: when the scheduled fast window begins;
/// - fast end: when it ends, with where water stands against the day's pace;
/// - workout review: a set time after wake-up, to look over the workout of
///   the day before training;
/// - water check: halfway between wake-up and the water cutoff, and today
///   only when water is behind the day's pace. The end-of-fast reminder is
///   already a water check, so with that one on for someone who fasts, this
///   one stays silent: one nudge per behavior per day;
/// - practice: when the evening learning window starts, skipped today once
///   practice is logged.
struct HabitReminderPlan: Equatable, Sendable {

    enum Kind: String, Sendable, CaseIterable {
        case fastStart = "fast.start"
        case fastEnd = "fast.end"
        case workoutReview = "workout"
        case waterCheck = "water"
        case practice = "practice"
    }

    struct Reminder: Equatable, Sendable {
        let kind: Kind
        let fireDate: Date
        let title: String
        let body: String
        /// Same hosts as the `personaloptimization://` deep links.
        let route: String

        /// "reminder.<kind>.<yyyy-MM-dd>": stable per behavior per day, so a
        /// refresh replaces a reminder instead of stacking a second one.
        func identifier(timezone: TimeZone) -> String {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = timezone
            let c = cal.dateComponents([.year, .month, .day], from: fireDate)
            let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            return "\(HabitReminderPlan.identifierPrefix)\(kind.rawValue).\(day)"
        }
    }

    struct Settings: Equatable, Sendable {
        var fastStart: Bool
        var fastEnd: Bool
        var workoutReview: Bool
        var workoutReviewMinutesAfterWake: Int
        var waterCheck = false
        var practice = false

        var anyEnabled: Bool { fastStart || fastEnd || workoutReview || waterCheck || practice }
    }

    /// One scheduled fast window, with what the user has already done about it.
    struct FastDay: Equatable, Sendable {
        let start: Date
        let end: Date
        /// Today's water target floor, for the pace line.
        let waterTargetOz: Double
    }

    struct Inputs: Sendable {
        let now: Date
        let timezone: TimeZone
        let settings: Settings
        /// Scheduled windows, one per day, starting with the one that covers
        /// or follows `now`. Past starts and ends are skipped.
        let fastDays: [FastDay]
        /// A fast is running now (scheduled or started by hand).
        let fastInProgress: Bool
        /// The current scheduled window was ended early or never ran.
        let currentFastAlreadyEnded: Bool
        /// Water logged so far today.
        let waterLoggedTodayOz: Double
        /// A workout is already logged today.
        let trainedToday: Bool
        let wakeHHMM: String
        let waterCutoffHHMM: String
        let days: Int
        /// Water target floors for today and the days after it, one per day.
        /// A day with no entry gets no water check.
        var waterTargetsOz: [Double] = []
        /// Practice is already logged today.
        var practicedToday = false
        /// When the evening learning window starts, from Time anchors.
        var practiceHHMM = "19:00"
    }

    static let identifierPrefix = "reminder."
    /// Under this many ounces behind, the fast-end reminder only asks for a log.
    static let behindThresholdOz = 8.0

    let reminders: [Reminder]

    static func make(_ input: Inputs) -> HabitReminderPlan {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = input.timezone
        let today = cal.startOfDay(for: input.now)
        var out: [Reminder] = []
        var passedNextStart = false

        for day in input.fastDays {
            let isCurrentWindow = day.start <= input.now && input.now < day.end
            if input.settings.fastStart, day.start > input.now {
                let isNextStart = !passedNextStart
                passedNextStart = true
                // A fast started by hand already covers the next scheduled start.
                if !(isNextStart && input.fastInProgress) {
                    out.append(Reminder(
                        kind: .fastStart, fireDate: day.start,
                        title: String(localized: "Time to start your fast"),
                        body: String(localized: "Your fast window starts now. Tap to start the timer."),
                        route: "fast"))
                }
            }
            if input.settings.fastEnd, day.end > input.now {
                if isCurrentWindow && input.currentFastAlreadyEnded { continue }
                let sameDay = cal.isDate(day.end, inSameDayAs: today)
                out.append(Reminder(
                    kind: .fastEnd, fireDate: day.end,
                    title: String(localized: "Fast complete"),
                    body: fastEndBody(at: day.end, targetOz: day.waterTargetOz,
                                      loggedOz: sameDay ? input.waterLoggedTodayOz : nil,
                                      wakeHHMM: input.wakeHHMM, cutoffHHMM: input.waterCutoffHHMM,
                                      timezone: input.timezone),
                    route: "water"))
            }
        }

        if input.settings.workoutReview {
            let minutes = max(0, input.settings.workoutReviewMinutesAfterWake)
            for offset in 0..<max(0, input.days) {
                guard let day = cal.date(byAdding: .day, value: offset, to: today),
                      let wake = time(input.wakeHHMM, on: day, calendar: cal),
                      let fire = cal.date(byAdding: .minute, value: minutes, to: wake),
                      fire > input.now else { continue }
                if offset == 0 && input.trainedToday { continue }
                out.append(Reminder(
                    kind: .workoutReview, fireDate: fire,
                    title: String(localized: "Workout of the day"),
                    body: String(localized: "Look over today's workout and adjust it before you train."),
                    route: "today"))
            }
        }

        // With the end-of-fast reminder on, a day that has a fast window
        // already has its water nudge.
        let fastEndCoversWater = input.settings.fastEnd && !input.fastDays.isEmpty
        if input.settings.waterCheck, !fastEndCoversWater,
           let middle = waterCheckMinutes(wakeHHMM: input.wakeHHMM, cutoffHHMM: input.waterCutoffHHMM) {
            for offset in 0..<max(0, input.days) where offset < input.waterTargetsOz.count {
                let target = input.waterTargetsOz[offset]
                guard target > 0,
                      let day = cal.date(byAdding: .day, value: offset, to: today),
                      let fire = cal.date(bySettingHour: middle / 60, minute: middle % 60, second: 0, of: day),
                      fire > input.now else { continue }
                let isToday = offset == 0
                // Today, someone on pace hears nothing.
                if isToday {
                    let pace = paceOz(at: fire, targetOz: target, wakeHHMM: input.wakeHHMM,
                                      cutoffHHMM: input.waterCutoffHHMM, timezone: input.timezone)
                    if pace - input.waterLoggedTodayOz < behindThresholdOz { continue }
                }
                out.append(Reminder(
                    kind: .waterCheck, fireDate: fire,
                    title: String(localized: "Water check"),
                    body: fastEndBody(at: fire, targetOz: target,
                                      loggedOz: isToday ? input.waterLoggedTodayOz : nil,
                                      wakeHHMM: input.wakeHHMM, cutoffHHMM: input.waterCutoffHHMM,
                                      timezone: input.timezone),
                    route: "water"))
            }
        }

        if input.settings.practice {
            for offset in 0..<max(0, input.days) {
                guard let day = cal.date(byAdding: .day, value: offset, to: today),
                      let fire = time(input.practiceHHMM, on: day, calendar: cal),
                      fire > input.now else { continue }
                if offset == 0 && input.practicedToday { continue }
                out.append(Reminder(
                    kind: .practice, fireDate: fire,
                    title: String(localized: "Practice time"),
                    body: String(localized: "Your practice window starts now. A short session counts."),
                    route: "dojo"))
            }
        }

        return HabitReminderPlan(reminders: out.sorted { $0.fireDate < $1.fireDate })
    }

    /// Minutes after midnight for the water check: halfway between wake-up
    /// and the water cutoff. Nil when either time does not read as a clock
    /// time or the cutoff is not after wake-up.
    static func waterCheckMinutes(wakeHHMM: String, cutoffHHMM: String) -> Int? {
        guard let wake = minutesAfterMidnight(wakeHHMM),
              let cutoff = minutesAfterMidnight(cutoffHHMM), cutoff > wake else { return nil }
        return (wake + cutoff) / 2
    }

    /// Ounces the day's pace expects by `date`: the target floor spread evenly
    /// from wake-up to the water cutoff.
    static func paceOz(at date: Date, targetOz: Double, wakeHHMM: String,
                       cutoffHHMM: String, timezone: TimeZone) -> Double {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        let day = cal.startOfDay(for: date)
        guard targetOz > 0,
              let wake = time(wakeHHMM, on: day, calendar: cal),
              let cutoff = time(cutoffHHMM, on: day, calendar: cal),
              cutoff > wake else { return 0 }
        let fraction = date.timeIntervalSince(wake) / cutoff.timeIntervalSince(wake)
        return targetOz * min(1, max(0, fraction))
    }

    /// `loggedOz` is nil when the window ends on a later day, where today's
    /// log says nothing yet.
    static func fastEndBody(at date: Date, targetOz: Double, loggedOz: Double?,
                            wakeHHMM: String, cutoffHHMM: String, timezone: TimeZone) -> String {
        let pace = paceOz(at: date, targetOz: targetOz, wakeHHMM: wakeHHMM,
                          cutoffHHMM: cutoffHHMM, timezone: timezone)
        if let loggedOz {
            let behind = pace - loggedOz
            if behind >= behindThresholdOz {
                return String(localized: "You're about \(Int(behind.rounded())) oz behind on water. Drink some now and log it.")
            }
            return String(localized: "Log the water you've had so far.")
        }
        if pace >= behindThresholdOz {
            return String(localized: "Pace is about \(Int(pace.rounded())) oz by now. Log the water you've had.")
        }
        return String(localized: "Log the water you've had so far.")
    }

    private static func time(_ hhmm: String, on day: Date, calendar: Calendar) -> Date? {
        guard let minutes = minutesAfterMidnight(hhmm) else { return nil }
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    /// Minutes after midnight for a stored "HH:MM" (or "H:MM") clock time,
    /// spaces around it ignored. Nil for anything else, which skips the
    /// reminder that needs it.
    static func minutesAfterMidnight(_ hhmm: String) -> Int? {
        let parts = hhmm.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }
}
