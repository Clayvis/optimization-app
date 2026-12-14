import SwiftUI
import SwiftData

/// Watch root. Vertical-page TabView so the user thumbs from idle home down
/// through hydration, training, learning, schedule. Idle home is page 0 — the
/// glance most opens land on.
///
/// While a workout runs it replaces the pages (so it cannot be left behind),
/// including one watchOS kept running across a relaunch. When the store could
/// not open (recovery mode) logging is blocked: writes would not persist.
struct ContentView: View {
    let persistenceMode: PersistenceMode
    @Environment(\.modelContext) private var modelContext
    @State private var router = WatchWorkoutRouter.shared
    @State private var live = LiveWorkoutSessionService.shared
    @State private var page = 0

    init(persistenceMode: PersistenceMode = .full) {
        self.persistenceMode = persistenceMode
    }

    var body: some View {
        Group {
            if case .recovery = persistenceMode {
                WatchStorageUnavailableView()
            } else if let destination = router.destination {
                NavigationStack {
                    WorkoutHostView(destination: destination, onClose: { router.close() })
                }
                .id(router.token)
            } else {
                TabView(selection: $page) {
                    IdleHomeWatchView(syncPaused: isLocalOnly)
                        .tag(0)
                    HydrationWatchView()
                        .tag(1)
                    TrainingWatchView()
                        .tag(2)
                    LearningWatchView()
                        .tag(3)
                    ScheduleWatchView()
                        .tag(4)
                }
                .tabViewStyle(.verticalPage)
            }
        }
        .onAppear(perform: openRecoveredWorkout)
        .onChange(of: live.recoveredContext) { _, _ in openRecoveredWorkout() }
    }

    private var isLocalOnly: Bool {
        if case .localOnly = persistenceMode { return true }
        return false
    }

    /// Reopens the screen of a workout watchOS kept running across a
    /// relaunch, or of one that ended but was never saved (its result was
    /// kept, so End saves it). An ended workout whose session row is gone
    /// (ended or discarded on the phone meanwhile) has nothing left to save.
    private func openRecoveredWorkout() {
        guard persistenceMode.isDurable, router.destination == nil else { return }
        if live.recoveredContext == nil { live.restorePendingResult() }
        guard let context = live.recoveredContext else { return }
        let destination = WatchWorkoutRecovery.destination(for: context, modelContext: modelContext)
        if case .recovered = destination, !live.isActive {
            live.clearContext()
            return
        }
        router.open(destination)
    }
}

/// Shown when the watch's store could not open. Logging is off so nothing is
/// entered into a store that would not keep it. A workout watchOS kept
/// running across the relaunch can still be ended here: Health keeps it with
/// its heart rate (the session cannot be written to this store). Its result
/// and context stay stored, so the next launch with a working store reopens
/// the workout's screen attached to that result and End saves the session;
/// when its session row is gone, the next launch clears the result.
struct WatchStorageUnavailableView: View {
    @State private var live = LiveWorkoutSessionService.shared
    @State private var ending = false

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.title2)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text("Can't open your data")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Logging is off on this watch so nothing is lost. Restart the app to try again. Your iPhone still has your data.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if live.isActive {
                    Text("A workout is still recording. End it to save it to Health.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                    Button {
                        ending = true
                        Task {
                            _ = await live.end()
                            ending = false
                        }
                    } label: {
                        Label("End workout", systemImage: "stop.circle.fill")
                    }
                    .tint(.red)
                    .disabled(ending)
                    .accessibilityHint("Ends the workout and saves it to Health")
                }
            }
            .padding(.horizontal, 4)
        }
        .accessibilityElement(children: .contain)
    }
}

struct ScheduleWatchView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var now: Date = Date()

    private var service: ScheduleService {
        ScheduleService(modelContext: modelContext)
    }

    var body: some View {
        NavigationStack {
            List {
                if let current = service.currentBlock(at: now) {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("NOW")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(current.activity)
                                .font(.headline)
                            Text("\(current.startTime) – \(current.endTime)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let interval = service.timeUntilNextTransition(from: now) {
                                Text(formattedInterval(interval) + " left")
                                    .font(.caption2)
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                } else if let next = service.nextBlock(after: now) {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("NEXT")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(next.activity).font(.headline)
                            Text("\(next.startTime)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Today") {
                    let upcoming = remainingBlocks
                    if upcoming.isEmpty {
                        Text("Day complete.").foregroundStyle(.secondary)
                    } else {
                        ForEach(upcoming) { block in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(block.activity).font(.body)
                                Text("\(block.startTime) – \(block.endTime)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle(weekdayShort)
        }
        .onAppear { now = Date() }
    }

    private var remainingBlocks: [ScheduleBlock] {
        let blocks = service.todayBlocks(for: now)
        let nowMinutes = service.minutesFromMidnight(at: now)
        return blocks.filter { block in
            guard let end = ScheduleService.parseTimeToMinutes(block.endTime) else { return false }
            return end > nowMinutes
        }
    }

    private var weekdayShort: String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "EEE d"
        return formatter.string(from: now)
    }

    private func formattedInterval(_ interval: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: interval) ?? "—"
    }
}
