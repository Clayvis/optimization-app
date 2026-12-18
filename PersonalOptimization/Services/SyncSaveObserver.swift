import Foundation
import SwiftData

/// Watches one context's saves on the Watch and reports the rows that can
/// be sent to the iPhone as they are: new drinks, completions, workout rows,
/// effort records, finished sessions and plan status changes. Changes that
/// need the value from before the save (a drink edited or removed, minutes
/// added, a fast) are reported by the services through `SyncHooks` instead,
/// and `WatchChange(_:)` turns those into changes.
///
/// The iPhone adds each of these only once (by time, id or session), so a
/// row reported twice is harmless.
@MainActor
final class SyncSaveObserver {
    private let context: ModelContext
    private let onChange: (WatchChange) -> Void
    private var token: NSObjectProtocol?

    init(context: ModelContext, onChange: @escaping (WatchChange) -> Void) {
        self.context = context
        self.onChange = onChange
    }

    /// Starts listening. The notification arrives on the thread that saved,
    /// and only saves of `context` (the main context) are observed.
    func start() {
        guard token == nil else { return }
        token = NotificationCenter.default.addObserver(forName: ModelContext.didSave,
                                                       object: context,
                                                       queue: nil) { [weak self] note in
            let inserted = Self.identifiers(note, .insertedIdentifiers)
            let updated = Self.identifiers(note, .updatedIdentifiers)
            guard !inserted.isEmpty || !updated.isEmpty else { return }
            MainActor.assumeIsolated {
                self?.report(inserted: inserted, updated: updated)
            }
        }
    }

    func stop() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
    }

    private nonisolated static func identifiers(_ note: Notification,
                                                _ key: ModelContext.NotificationKey) -> [PersistentIdentifier] {
        note.userInfo?[key.rawValue] as? [PersistentIdentifier] ?? []
    }

    /// Reports each saved row that the iPhone takes from the Watch.
    func report(inserted: [PersistentIdentifier], updated: [PersistentIdentifier]) {
        guard !SyncHooks.isApplyingRemote else { return }
        for id in inserted {
            let model = registered(id)
            if let entry = model as? HydrationEntry {
                onChange(.hydrationAdded(HydrationEntryDTO(entry)))
            } else if let completion = model as? CompletionHistory {
                onChange(.completion(CompletionHistoryDTO(completion)))
            } else {
                reportWorkoutRow(model)
            }
        }
        for id in updated {
            let model = registered(id)
            if let prescription = model as? PrescribedWorkout {
                onChange(.prescriptionStatus(forDate: prescription.forDate,
                                                     statusRaw: prescription.statusRaw,
                                                     sessionUUIDString: prescription.sessionUUIDString))
            } else {
                reportWorkoutRow(model)
            }
        }
    }

    /// Workout rows: events and effort records go over new or changed;
    /// sessions only once they are finished, because the iPhone keeps the
    /// first copy of a session it receives.
    private func reportWorkoutRow(_ model: any PersistentModel) {
        if let event = model as? WorkoutEvent {
            onChange(.workoutEvent(WorkoutEventDTO(event)))
        } else if let record = model as? WorkoutEffortRecord {
            onChange(.effortRecord(WorkoutEffortRecordDTO(record)))
        } else if let lift = model as? LiftSession, lift.durationMinutes > 0 {
            onChange(.liftSession(LiftSessionDTO(lift)))
        } else if let swim = model as? SwimSession, swim.durationMinutes > 0 {
            onChange(.swimSession(SwimSessionDTO(swim)))
        } else if let game = model as? BasketballSession, game.endTime > game.startTime {
            onChange(.basketballSession(BasketballSessionDTO(game)))
        } else if let custom = model as? CustomActivitySession, custom.durationMinutes > 0 {
            onChange(.customSession(CustomActivitySessionDTO(custom)))
        }
    }

    /// The saved row. Rows saved by this context are already registered in it.
    private func registered(_ id: PersistentIdentifier) -> any PersistentModel {
        context.model(for: id)
    }
}

extension WatchChange {
    /// The change to send for a service's hook event, or nil for a minutes
    /// field the iPhone doesn't know.
    init?(_ event: SyncHookEvent) {
        switch event {
        case .drinkAdded(let d):
            self = .hydrationAdded(HydrationEntryDTO(date: d.date, amountOz: d.amountOz,
                                                     beverageTypeRaw: d.beverageTypeRaw, note: d.note))
        case .drinkRemoved(let d):
            self = .hydrationDeleted(HydrationEntryDTO(date: d.date, amountOz: d.amountOz,
                                                       beverageTypeRaw: d.beverageTypeRaw, note: d.note))
        case .fast(let day, let start, let end, let brokeEarly, let reason):
            self = .fast(day: day, start: start, end: end, brokeEarly: brokeEarly, reason: reason)
        case .minutes(let field, let minutes, let at):
            guard let field = MinutesField(rawValue: field) else { return nil }
            self = .minutesAdded(field: field, minutes: minutes, at: at)
        }
    }
}

extension MinutesField {
    /// The practice field a learning module's minutes go into.
    init(_ module: LearningModule) {
        switch module {
        case .japanese: self = .japanese
        case .guitar:   self = .guitar
        case .music:    self = .music
        }
    }
}
