import Foundation
import SwiftData
import ActivityKit

/// One schedule block, reduced to what the status line needs.
struct StatusBlock: Equatable, Sendable {
    let activity: String
    let startTime: String   // "HH:mm"
    let endTime: String
    let module: String?
    /// A suggested workout. It is a suggestion for the day, not an
    /// appointment, so it never gets a start time or a countdown.
    var isWorkout: Bool = false
}

/// What the Lock Screen says, and the moment it stops being true.
struct ActiveStatusContent: Equatable, Sendable {
    let message: String?
    let freshUntil: Date?
    /// The block under way, else the next one, for the island's countdown.
    var focusTitle: String? = nil
    var focusStart: Date? = nil
    var focusEnd: Date? = nil
}

/// The Lock Screen / Dynamic Island status that replaces habit reminders.
/// A snapshot of real progress, updated on foreground, confirmed logs and
/// Health deliveries. ActivityKit cannot run the app on a local reminder
/// schedule while it is suspended, so the content carries its own freshness
/// deadline and turns stale instead of showing an outdated schedule.
@MainActor
enum ActiveStatusService {
    static func refresh(context: ModelContext, startIfNeeded: Bool, asOf: Date = Date()) async {
        guard !ProcessInfo.processInfo.arguments.contains("--ui-testing"),
              !ProcessInfo.processInfo.arguments.contains("--unit-testing") else { return }
        let snapshot = ProtocolGoalSnapshot.make(modelContext: context, asOf: asOf)
        let calendar = UserCalendar.current(modelContext: context)
        let day = calendar.startOfDay(for: asOf)
        let log = context.fetchOrEmpty(FetchDescriptor<DailyLog>(predicate: #Predicate {
            $0.date == day && $0.supersededAt == nil
        })).first
        let blocks = ScheduleService(modelContext: context).todayBlocks(for: asOf).map {
            StatusBlock(activity: $0.activity, startTime: $0.startTime, endTime: $0.endTime, module: $0.module,
                        isWorkout: $0.type == .training)
        }
        let minutes: [LearningModule: Int] = [
            .japanese: log?.japaneseMinutes ?? 0,
            .guitar: log?.guitarMinutes ?? 0,
            .music: log?.musicMinutes ?? 0
        ]
        let content = compose(blocks: blocks, practiceMinutes: minutes,
                              moveKcal: log?.activeEnergyBurnedKcal,
                              workoutOpen: snapshot.openTracks.contains("Train"),
                              asOf: asOf, calendar: calendar)
        // One Piece skin: the captain's frame for the Lock Screen, published
        // to the App Group first so the status can read it. Nil with the
        // skin off.
        let spriteFile = GrandLineWidgetBridge.sync(modelContext: context)
        await DailyGoalLiveActivityController.shared.refreshInstance(
            completedDomains: snapshot.completedDomains, totalDomains: snapshot.totalDomains,
            streak: snapshot.streak, startIfNeeded: startIfNeeded,
            statusMessage: content.message, freshUntil: content.freshUntil,
            openTracks: snapshot.openTracks, focusTitle: content.focusTitle,
            focusStart: content.focusStart, focusEnd: content.focusEnd,
            spriteFile: spriteFile,
            asOf: asOf, calendar: calendar)
    }

    /// Pure. The schedule line is the block happening now, else the next one;
    /// the content is fresh only until that block changes. Practice lines come
    /// from the user's own schedule plus anything already logged today, never
    /// a fixed list, so a tester without Japanese or guitar blocks never sees
    /// those targets. A suggested workout is never "Now" or "Next" and never
    /// counted down to: while today's training is still open it shows by name
    /// only ("Suggested: Lift A"), with no hour.
    static func compose(blocks: [StatusBlock],
                        practiceMinutes: [LearningModule: Int],
                        moveKcal: Double?,
                        workoutOpen: Bool = false,
                        asOf: Date,
                        calendar: Calendar) -> ActiveStatusContent {
        let clock = calendar.dateComponents([.hour, .minute], from: asOf)
        let now = (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
        func moment(_ minutes: Int) -> Date? {
            calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: asOf)
        }
        let timed = blocks.compactMap { block -> (block: StatusBlock, start: Int, end: Int)? in
            guard let start = ScheduleService.parseTimeToMinutes(block.startTime),
                  let end = ScheduleService.parseTimeToMinutes(block.endTime) else { return nil }
            return (block, start, end)
        }.sorted { $0.start < $1.start }
        let fixed = timed.filter { !$0.block.isWorkout }

        var parts: [String] = []
        var freshUntil: Date?
        var focus: (title: String, start: Date?, end: Date?)?
        if let current = fixed.first(where: { now >= $0.start && now < $0.end }) {
            parts.append("Now: \(current.block.activity)")
            freshUntil = moment(current.end)
            focus = (current.block.activity, moment(current.start), moment(current.end))
        } else if let next = fixed.first(where: { $0.start > now }) {
            parts.append("Next: \(next.block.activity) at \(next.block.startTime)")
            freshUntil = moment(next.start)
            focus = (next.block.activity, moment(next.start), moment(next.end))
        }
        if workoutOpen, let workout = blocks.first(where: \.isWorkout) {
            parts.append("Suggested: \(workout.activity)")
        }

        var modules: [LearningModule] = []
        for entry in timed {
            if let raw = entry.block.module, let module = LearningModule(rawValue: raw), !modules.contains(module) {
                modules.append(module)
            }
        }
        for module in LearningModule.allCases where (practiceMinutes[module] ?? 0) > 0 && !modules.contains(module) {
            modules.append(module)
        }
        for module in modules {
            parts.append("\(module.displayName) \(practiceMinutes[module] ?? 0)/\(module.defaultDailyTargetMinutes) min")
        }
        if let kcal = moveKcal, kcal.isFinite {
            parts.append("Move \(Int(kcal.rounded())) kcal")
        }
        return ActiveStatusContent(message: parts.isEmpty ? nil : parts.joined(separator: " · "),
                                   freshUntil: freshUntil, focusTitle: focus?.title,
                                   focusStart: focus?.start, focusEnd: focus?.end)
    }
}

/// Coalesces Lock Screen and reminder refreshes. Launch, foreground, a
/// confirmed log, a recompute and HealthKit observer deliveries can all ask
/// within the same moment (a water log alone posts more than one
/// notification), and each used to run its own refresh in its own Task, so
/// Live Activity updates and pending reminder rewrites could interleave. Here
/// one refresh runs at a time; a request that arrives while one is running
/// marks the coordinator dirty, and exactly one more refresh runs afterwards.
/// `startIfNeeded` and `reminders` from every request folded into that next
/// run are OR-ed, so a foreground request is never lost to a concurrent log
/// or Health delivery.
@MainActor
final class StatusRefreshCoordinator {
    /// One refresh pass. Receives the model context of the latest request,
    /// whether the Live Activity may be started, and whether the habit
    /// reminders are rewritten too.
    typealias Refresh = @MainActor (_ context: ModelContext, _ startIfNeeded: Bool, _ reminders: Bool) async -> Void

    /// The app's coordinator: the Lock Screen status first, then the habit
    /// reminders, the order RootView has always used.
    static let shared = StatusRefreshCoordinator { context, startIfNeeded, reminders in
        await ActiveStatusService.refresh(context: context, startIfNeeded: startIfNeeded)
        // A water log or a fast change rewrites the fast-end line. A pass made
        // only of Health deliveries skips it: those never rewrote reminders,
        // and they arrive often, in background launches too.
        if reminders {
            await HabitReminderInstaller.refresh(context: context)
        }
    }

    /// A caller waiting for the pass numbered `pass` to finish.
    private struct Waiter {
        let pass: Int
        let continuation: CheckedContinuation<Void, Never>
    }

    private let refresh: Refresh
    private var isRunning = false
    private var isDirty = false
    private var pendingStart = false
    private var pendingReminders = false
    private var pendingContext: ModelContext?
    /// Passes started and finished since launch. A Health delivery that folds
    /// into a running refresh waits for the next pass, numbered
    /// `passesStarted + 1` at the time it folds.
    private var passesStarted = 0
    private var passesFinished = 0
    private var waiters: [Waiter] = []

    /// Callers parked until their pass finishes. Test visibility only.
    var waitingCount: Int { waiters.count }

    /// Test seam: inject the refresh pass.
    init(refresh: @escaping Refresh) {
        self.refresh = refresh
    }

    /// Lock Screen status and habit reminders. Runs a refresh now, or folds
    /// this request into the one queued behind the refresh already running.
    /// Returns at once in the second case; the caller that started the run
    /// awaits every pass it drains.
    func request(context: ModelContext, startIfNeeded: Bool) async {
        await enqueue(context: context, startIfNeeded: startIfNeeded, reminders: true, waitsForPass: false)
    }

    /// Lock Screen status only, for a HealthKit observer delivery. Coalesced
    /// with every other request like `request`, but it never returns before a
    /// pass that started after this call has finished (its own pass, or the
    /// one it folded into), so the observer calls HealthKit's completion
    /// handler after the refresh, as HKObserverQuery requires. Never starts
    /// the Live Activity, as before.
    func requestAfterHealthDelivery(context: ModelContext) async {
        await enqueue(context: context, startIfNeeded: false, reminders: false, waitsForPass: true)
    }

    private func enqueue(context: ModelContext, startIfNeeded: Bool, reminders: Bool, waitsForPass: Bool) async {
        pendingContext = context
        pendingStart = pendingStart || startIfNeeded
        pendingReminders = pendingReminders || reminders
        if isRunning {
            isDirty = true
            guard waitsForPass else { return }
            // The running pass is `passesStarted`; isDirty guarantees one more.
            let pass = passesStarted + 1
            await withCheckedContinuation { waiters.append(Waiter(pass: pass, continuation: $0)) }
            return
        }
        isRunning = true
        defer {
            isRunning = false
            // Nothing should still wait once the drain ends; release any
            // waiter anyway so an observer delivery is never left unanswered.
            resumeWaiters(throughPass: Int.max)
        }
        repeat {
            isDirty = false
            let start = pendingStart
            let withReminders = pendingReminders
            pendingStart = false
            pendingReminders = false
            guard let target = pendingContext else { break }
            pendingContext = nil
            passesStarted += 1
            await refresh(target, start, withReminders)
            passesFinished += 1
            resumeWaiters(throughPass: passesFinished)
        } while isDirty
    }

    private func resumeWaiters(throughPass pass: Int) {
        guard !waiters.isEmpty else { return }
        var remaining: [Waiter] = []
        for waiter in waiters {
            if waiter.pass <= pass {
                waiter.continuation.resume()
            } else {
                remaining.append(waiter)
            }
        }
        waiters = remaining
    }
}
