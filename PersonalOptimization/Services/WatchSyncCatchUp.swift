import Foundation
import SwiftData

/// One-time catch-up for the switch from iCloud to the direct sync.
///
/// Before the switch, iCloud carried the Watch's saves to the iPhone. A drink
/// or workout the Watch saved just before the update may not have reached the
/// iPhone yet, and the iPhone's first snapshot would then replace it on the
/// Watch. So the first time the Watch starts its sync, it queues its recent
/// rows as changes. The iPhone skips any it already has (matched by their
/// natural keys), so sending them again adds nothing twice.
///
/// Only row types the iPhone adds when missing go over. Minutes and fasting
/// changes are left out: minutes would add twice, and the iPhone's copy of a
/// day's fast is the one both devices already shared.
enum WatchSyncCatchUp {
    static let doneKey = "sync.watchCatchUp.v1"
    /// How far back to look. iCloud normally delivers within minutes, so a
    /// few days covers a Watch that was off or out of range for a while.
    static let lookback: TimeInterval = 3 * 86_400

    /// The recent Watch rows to send, oldest first within each type.
    static func changes(in context: ModelContext, now: Date) throws -> [WatchChange] {
        let since = now.addingTimeInterval(-lookback)
        var out: [WatchChange] = []
        out += try context.fetch(FetchDescriptor<HydrationEntry>(
            predicate: #Predicate<HydrationEntry> { $0.date >= since }, sortBy: [SortDescriptor(\.date)]
        )).map { .hydrationAdded(HydrationEntryDTO($0)) }
        out += try context.fetch(FetchDescriptor<CompletionHistory>(
            predicate: #Predicate<CompletionHistory> { $0.timestamp >= since }, sortBy: [SortDescriptor(\.timestamp)]
        )).map { .completion(CompletionHistoryDTO($0)) }
        // An event only moves from planned to done on the iPhone, so only
        // finished ones can add anything.
        out += try context.fetch(FetchDescriptor<WorkoutEvent>(
            predicate: #Predicate<WorkoutEvent> { $0.date >= since && $0.completed == true }, sortBy: [SortDescriptor(\.date)]
        )).map { .workoutEvent(WorkoutEventDTO($0)) }
        out += try context.fetch(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate<WorkoutEffortRecord> { $0.startDate >= since }, sortBy: [SortDescriptor(\.startDate)]
        )).map { .effortRecord(WorkoutEffortRecordDTO($0)) }
        out += try context.fetch(FetchDescriptor<LiftSession>(
            predicate: #Predicate<LiftSession> { $0.date >= since && $0.durationMinutes > 0 }
        )).map { .liftSession(LiftSessionDTO($0)) }
        out += try context.fetch(FetchDescriptor<SwimSession>(
            predicate: #Predicate<SwimSession> { $0.date >= since && $0.durationMinutes > 0 }
        )).map { .swimSession(SwimSessionDTO($0)) }
        out += try context.fetch(FetchDescriptor<BasketballSession>(
            predicate: #Predicate<BasketballSession> { $0.startTime >= since }
        )).filter { $0.endTime > $0.startTime }.map { .basketballSession(BasketballSessionDTO($0)) }
        out += try context.fetch(FetchDescriptor<CustomActivitySession>(
            predicate: #Predicate<CustomActivitySession> { $0.date >= since && $0.durationMinutes > 0 }
        )).map { .customSession(CustomActivitySessionDTO($0)) }
        return out
    }
}
