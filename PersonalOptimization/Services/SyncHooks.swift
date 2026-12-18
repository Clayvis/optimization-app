import Foundation
import SwiftData

/// Where the app's services report each change they save, so the direct
/// iPhone and Watch sync can send it on. `recorder` is set only on the
/// Watch while direct sync is on. Everywhere else it is nil and every hook
/// does nothing, so the iPhone and the iCloud path behave as before.
@MainActor
enum SyncHooks {
    /// Receives each change after it is saved. Set by the Watch's sync
    /// coordinator; nil on the iPhone.
    static var recorder: ((WatchChange) -> Void)?

    /// True while the Watch is applying data from the iPhone, so the rows
    /// that writes are never sent straight back.
    static var isApplyingRemote = false

    /// Reports one saved change. The change is built only when a recorder
    /// is listening, so the hooks cost nothing on the iPhone.
    static func record(_ change: @autoclosure () -> WatchChange) {
        guard let recorder, !isApplyingRemote else { return }
        recorder(change())
    }

    /// Reports the fasting fields of a saved day.
    static func fast(_ log: DailyLog) {
        record(.fast(day: log.date,
                     start: log.fastStart,
                     end: log.fastEnd,
                     brokeEarly: log.fastBrokeEarly,
                     reason: log.fastBreakReason))
    }

    /// Reports minutes added to one of a day's practice fields.
    static func minutes(_ field: MinutesField, _ minutes: Int, at date: Date) {
        guard minutes != 0 else { return }
        record(.minutesAdded(field: field, minutes: minutes, at: date))
    }

    /// Reports a saved workout row, new or moved from planned to done.
    static func workout(_ event: WorkoutEvent) {
        record(.workoutEvent(WorkoutEventDTO(event)))
    }

    /// Reports a saved effort record, new or changed. The iPhone updates
    /// the record with the same id, so a later change replaces the first.
    static func effort(_ record: WorkoutEffortRecord) {
        Self.record(.effortRecord(WorkoutEffortRecordDTO(record)))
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
