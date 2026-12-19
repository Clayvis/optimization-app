import Foundation
import SwiftData
import os

/// Runs the iPhone side of the direct iPhone and Watch sync: applies the
/// Watch's changes, brings streaks and day totals up to date, and sends
/// the Watch a fresh snapshot (which also confirms the changes it applied)
/// and, now and then, the longer workout history.
///
/// The app starts one at launch against its durable store (`startShared`)
/// and keeps it in `shared`. Tests drive their own with closures in place
/// of WatchConnectivity.
@MainActor
final class PhoneSyncCoordinator {
    /// The coordinator the iPhone app runs. Nil in tests, in UI tests, in
    /// recovery mode and on the Watch, where the calls through it do nothing.
    static var shared: PhoneSyncCoordinator?

    /// Creates, keeps and starts the app's coordinator. Call once at launch,
    /// after asking WatchConnectivity to activate, with the durable store
    /// only. Sends made before activation finishes go again once it does.
    static func startShared(container: ModelContainer) {
        guard shared == nil else { return }
        let coordinator = PhoneSyncCoordinator(container: container)
        shared = coordinator
        coordinator.start()
    }

    private let container: ModelContainer
    private let ledgerStore: SyncLedgerStore
    private let sendSnapshot: (Data) -> Void
    private let sendHistory: (Data) -> Void
    private let historyInterval: TimeInterval
    private let pushDelay: Duration
    private var listenTask: Task<Void, Never>?
    private var pushTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var lastHistoryPush: Date?

    init(container: ModelContainer,
         ledgerStore: SyncLedgerStore = SyncLedgerStore(),
         historyInterval: TimeInterval = 6 * 3600,
         pushDelay: Duration = .seconds(2),
         sendSnapshot: @escaping (Data) -> Void = { WatchConnectivityService.shared.sendSnapshot($0) },
         sendHistory: @escaping (Data) -> Void = { WatchConnectivityService.shared.sendHistory($0) }) {
        self.container = container
        self.ledgerStore = ledgerStore
        self.historyInterval = historyInterval
        self.pushDelay = pushDelay
        self.sendSnapshot = sendSnapshot
        self.sendHistory = sendHistory
    }

    /// Starts applying the Watch's changes and keeping its copy current:
    /// after this phone's own saves and after background recomputes.
    func start(deliveries: AsyncStream<SyncDelivery> = WatchConnectivityService.shared.syncStream) {
        guard listenTask == nil else { return }
        listenTask = Task { [weak self] in
            for await delivery in deliveries {
                self?.handle(delivery)
            }
        }
        let center = NotificationCenter.default
        let schedule: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in self?.schedulePush() }
        }
        observers = [
            center.addObserver(forName: ModelContext.didSave, object: container.mainContext, queue: nil, using: schedule),
            center.addObserver(forName: .dailyLogsRecomputed, object: nil, queue: nil, using: schedule),
            center.addObserver(forName: .userStateChanged, object: nil, queue: nil, using: schedule),
        ]
        pushNow()
    }

    func stop() {
        listenTask?.cancel()
        listenTask = nil
        pushTask?.cancel()
        pushTask = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
    }

    func handle(_ delivery: SyncDelivery) {
        switch delivery {
        case .envelope(let data): applyEnvelope(data)
        case .snapshotRequested: pushNow()
        case .sessionActivated:
            // A push made before activation was dropped, history included.
            lastHistoryPush = nil
            pushNow()
        case .snapshot, .history: break
        }
    }

    /// Applies the Watch's changes, then repairs what they touch. A
    /// snapshot follows whenever the confirmed point moved, since the
    /// snapshot is what confirms the changes. Changes that were all here
    /// already move nothing, so a resend never starts a loop.
    func applyEnvelope(_ data: Data) {
        let context = container.mainContext
        let calendar = UserCalendar.current(modelContext: context)
        let before = ledgerStore.ledger
        do {
            let envelope = try SyncCodec.decode(WatchEnvelope.self, from: data)
            var ledger = before
            let outcome = try WatchChangeApplier.apply(envelope, ledger: &ledger, context: context, calendar: calendar)
            if ledger != before { try ledgerStore.save(ledger) }
            if outcome.applied > 0 { repair(after: outcome, context: context) }
            if outcome.rejected || ledger != before { schedulePush() }
        } catch {
            Logger.sync.error("Watch changes not applied: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The day totals, streaks and screens the iPhone keeps from its own
    /// data, brought up to date after the Watch's changes.
    private func repair(after outcome: WatchChangeApplier.Outcome, context: ModelContext) {
        HydrationSyncRepair.run(modelContext: context)
        #if !os(watchOS)
        let timezone = UserCalendar.timezone(modelContext: context)
        // MARK: - try? justified because the schedule file is bundled; nil falls back to the default water target.
        let targets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz.followingSchedule(modelContext: context)
        let streaks = StreakService(modelContext: context, timezone: timezone, hydrationTargets: targets)
        for domain in [StreakDomain.workout, .fasting, .hydration, .learning] {
            do {
                try streaks.recompute(domain: domain)
            } catch {
                Logger.sync.error("Streak not recomputed after Watch changes: \(error.localizedDescription, privacy: .public)")
            }
        }
        let learning = LearningService(modelContext: context, timezone: timezone)
        for module in LearningModule.allCases where outcome.touchedMinutes.contains(MinutesField(module)) {
            do {
                try learning.recomputeStreak(module: module)
            } catch {
                Logger.sync.error("Practice streak not recomputed: \(error.localizedDescription, privacy: .public)")
            }
        }
        if outcome.endedFast { endFastingActivityIfNoFast(context: context, timezone: timezone) }
        #endif
        NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
        NotificationCenter.default.post(name: .userStateChanged, object: nil)
    }

    #if !os(watchOS)
    /// A fast ended on the Watch reaches the phone as DailyLog fields, so
    /// FastingService's own dismissal never runs here. When the phone now
    /// shows no fast in progress, end the fasting Live Activity the same way
    /// ending the fast on the phone does; otherwise it keeps counting, then
    /// sits at zero.
    private func endFastingActivityIfNoFast(context: ModelContext, timezone: TimeZone) {
        guard let profile = context.fetchFirstOrNil(FetchDescriptor<UserProfile>()) else { return }
        let fasting = FastingService(modelContext: context, timezone: timezone)
        guard fasting.state(at: Date(), profile: profile) != .fasting else { return }
        FastingLiveActivityController.dismissAllSync()
    }
    #endif

    private func schedulePush() {
        guard pushTask == nil else { return }
        let delay = pushDelay
        pushTask = Task { [weak self] in
            // MARK: - try? justified because a cancelled wait only means stop() ran; nothing is sent then.
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.pushTask = nil
            self?.pushNow()
        }
    }

    /// Sends a fresh snapshot now, and the history when it is due.
    func pushNow(now: Date = Date()) {
        let context = container.mainContext
        let calendar = UserCalendar.current(modelContext: context)
        do {
            var ledger = ledgerStore.ledger
            let snapshot = try SnapshotBuilder.snapshot(ledger: ledger, context: context, calendar: calendar, now: now)
            let data = try SyncCodec.encode(snapshot)
            ledger.generation = snapshot.generation
            try ledgerStore.save(ledger)
            sendSnapshot(data)
            if lastHistoryPush.map({ now.timeIntervalSince($0) >= historyInterval }) ?? true {
                let history = try SnapshotBuilder.history(ledger: ledger, context: context, calendar: calendar, now: now)
                sendHistory(try SyncCodec.encode(history))
                lastHistoryPush = now
            }
        } catch {
            Logger.sync.error("Snapshot for the Watch not sent: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Starts a new epoch after this phone's data is reset or restored, so
    /// the Watch drops its copy and any change made before.
    func dataWasReplaced() {
        do {
            try ledgerStore.beginNewEpoch()
        } catch {
            Logger.sync.error("New sync epoch not saved: \(error.localizedDescription, privacy: .public)")
        }
        lastHistoryPush = nil
        pushNow()
    }
}
