import Foundation
import ActivityKit
import os

/// Live activity facade for the fasting feature. The static methods are
/// the production callsites' surface; internally they delegate to
/// `FastingLiveActivityController.shared`, a closure-injectable class
/// that tests can replace via `init(start:endAll:)` to assert side
/// effects without touching ActivityKit (which is not available in
/// xctest).
@MainActor
final class FastingLiveActivityController {

    typealias StartActivity = @MainActor (FastingActivityAttributes, FastingActivityAttributes.State, Date?) async throws -> String?
    typealias EndAllActivities = @MainActor () async -> Void
    /// The fasting activities on the Lock Screen now (active or stale).
    typealias RunningActivities = @MainActor () -> [FastingActivityAttributes]
    /// Whether the user allows Live Activities for the app.
    typealias ActivitiesEnabled = @MainActor () -> Bool

    /// What a tap on "Pin to Lock Screen" did.
    enum PinOutcome: Equatable {
        /// A new activity for this fast is on the Lock Screen.
        case pinned
        /// This fast was already pinned; nothing new was added.
        case alreadyPinned
        /// Live Activities are turned off for the app in Settings.
        case disabled
        /// The system refused the request.
        case failed
    }

    static let shared = FastingLiveActivityController()

    private let _start: StartActivity
    private let _endAll: EndAllActivities
    private let _running: RunningActivities
    private let _enabled: ActivitiesEnabled
    /// IDs of currently-running fasting activities tracked by this
    /// controller. Lets tests assert idempotent end-on-stop and lets the
    /// live path mirror ActivityKit's own activity registry.
    private var activeIDs: [String] = []

    init(
        start: @escaping StartActivity = FastingLiveActivityController.liveStart,
        endAll: @escaping EndAllActivities = FastingLiveActivityController.liveEndAll,
        running: @escaping RunningActivities = FastingLiveActivityController.liveRunning,
        enabled: @escaping ActivitiesEnabled = FastingLiveActivityController.liveEnabled
    ) {
        self._start = start
        self._endAll = endAll
        self._running = running
        self._enabled = enabled
    }

    // MARK: - Instance API (testable)

    @discardableResult
    func startInstance(window: FastWindow) async -> String? {
        let attributes = FastingActivityAttributes(
            windowLabel: window.label,
            startDate: window.start,
            endDate: window.end
        )
        let initialState = FastingActivityAttributes.State(isFasting: true)
        let stale = window.end.addingTimeInterval(60)
        do {
            if let id = try await _start(attributes, initialState, stale) {
                activeIDs.append(id)
                return id
            }
            return nil
        } catch {
            Logger.app.error("Failed to start live activity: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// True when an activity for exactly this fast is on the Lock Screen.
    func isPinnedInstance(window: FastWindow) -> Bool {
        _running().contains { Self.matches($0, window) }
    }

    /// Pins `window` to the Lock Screen once. Each tap used to request a new
    /// activity, so repeated taps stacked duplicates. Now an activity for the
    /// same fast is reused; one for a different fast (or a duplicate) is
    /// ended first, since an activity's dates cannot change once started.
    func pinInstance(window: FastWindow) async -> PinOutcome {
        guard _enabled() else { return .disabled }
        let running = _running()
        if running.count == 1, let only = running.first, Self.matches(only, window) {
            return .alreadyPinned
        }
        if !running.isEmpty {
            await endAllInstance()
        }
        return await startInstance(window: window) == nil ? .failed : .pinned
    }

    private static func matches(_ attributes: FastingActivityAttributes, _ window: FastWindow) -> Bool {
        attributes.startDate == window.start && attributes.endDate == window.end && attributes.windowLabel == window.label
    }

    func endAllInstance() async {
        await _endAll()
        activeIDs.removeAll()
    }

    var trackedActivityCount: Int { activeIDs.count }

    // MARK: - Static facade (preserves the existing call surface)

    @discardableResult
    static func start(window: FastWindow) async -> String? {
        await shared.startInstance(window: window)
    }

    static func pin(window: FastWindow) async -> PinOutcome {
        await shared.pinInstance(window: window)
    }

    static func isPinned(window: FastWindow) -> Bool {
        shared.isPinnedInstance(window: window)
    }

    static func endAll() async {
        await shared.endAllInstance()
    }

    /// Synchronous dismissal helper for service callers. Schedules an end call on
    /// the main actor and returns immediately so the caller's path is never blocked.
    static func dismissAllSync() {
        Task { @MainActor in await FastingLiveActivityController.endAll() }
    }

    // MARK: - Live implementations (default closures)

    private static let liveStart: StartActivity = { attributes, state, stale in
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            Logger.app.info("Live activities disabled by system")
            return nil
        }
        let content = ActivityContent(state: state, staleDate: stale)
        let activity = try Activity.request(
            attributes: attributes,
            content: content,
            pushType: nil
        )
        Logger.app.info("Started fast live activity \(activity.id, privacy: .public)")
        return activity.id
    }

    private static let liveRunning: RunningActivities = {
        Activity<FastingActivityAttributes>.activities
            .filter { $0.activityState == .active || $0.activityState == .stale }
            .map(\.attributes)
    }

    private static let liveEnabled: ActivitiesEnabled = {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    private static let liveEndAll: EndAllActivities = {
        for activity in Activity<FastingActivityAttributes>.activities {
            let finalState = FastingActivityAttributes.State(isFasting: false)
            let content = ActivityContent(state: finalState, staleDate: nil)
            await activity.end(content, dismissalPolicy: .immediate)
        }
    }
}
