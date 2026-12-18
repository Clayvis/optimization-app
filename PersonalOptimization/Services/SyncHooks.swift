import Foundation
import SwiftData

/// A saved drink as it was, kept so a removal or an edit can name it after
/// the row has changed or gone.
struct SyncDrink: Sendable, Equatable {
    let date: Date
    let amountOz: Double
    let beverageTypeRaw: String
    let note: String?

    init(_ entry: HydrationEntry) {
        date = entry.date
        amountOz = entry.amountOz
        beverageTypeRaw = entry.beverageTypeRaw
        note = entry.note
    }
}

/// A change a service saved whose value before the save matters, so a
/// save observer can't see it alone.
enum SyncHookEvent: Sendable {
    case drinkAdded(SyncDrink)
    case drinkRemoved(SyncDrink)
    case fast(day: Date, start: Date?, end: Date?, brokeEarly: Bool, reason: String?)
    /// `field` is the DailyLog minutes field: japanese, guitar, music or coursework.
    case minutes(field: String, minutes: Int, at: Date)
}

/// Where the app's services report changes for the direct iPhone and Watch
/// sync. Uses model types only, so every target that builds the services
/// (the complications too) builds this. `listener` is set only on the Watch
/// while direct sync runs; everywhere else every hook does nothing.
@MainActor
enum SyncHooks {
    static var listener: ((SyncHookEvent) -> Void)?

    /// True while the Watch is applying data from the iPhone, so the rows
    /// that writes are never sent straight back.
    static var isApplyingRemote = false

    /// Reports one saved change. The event is built only when a listener
    /// is set, so the hooks cost nothing on the iPhone.
    static func report(_ event: @autoclosure () -> SyncHookEvent) {
        guard let listener, !isApplyingRemote else { return }
        listener(event())
    }

    /// Reports the fasting fields of a saved day.
    static func fast(_ log: DailyLog) {
        report(.fast(day: log.date,
                     start: log.fastStart,
                     end: log.fastEnd,
                     brokeEarly: log.fastBrokeEarly,
                     reason: log.fastBreakReason))
    }

    /// Reports minutes added to one of a day's practice fields.
    static func minutes(_ field: String, _ minutes: Int, at date: Date) {
        guard minutes != 0 else { return }
        report(.minutes(field: field, minutes: minutes, at: date))
    }
}
