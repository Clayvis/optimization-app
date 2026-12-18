import Foundation
import SwiftData

/// How the phone and the Watch recognize the same row without a shared ID
/// column (adding one would need a schema change). Timestamps match within a
/// second, because a Date can lose sub-second precision on its way through
/// another store or encoder.
@MainActor
enum SyncKeys {
    static let dateTolerance: TimeInterval = 1

    static func sameMoment(_ a: Date, _ b: Date) -> Bool {
        abs(a.timeIntervalSince(b)) <= dateTolerance
    }

    // MARK: - Hydration

    static func matches(_ entry: HydrationEntry, _ dto: HydrationEntryDTO) -> Bool {
        sameMoment(entry.date, dto.date)
            && abs(entry.amountOz - dto.amountOz) < 0.001
            && entry.beverageTypeRaw == dto.beverageTypeRaw
    }

    static func hydrationEntry(matching dto: HydrationEntryDTO, in context: ModelContext) throws -> HydrationEntry? {
        let (lo, hi) = bounds(dto.date)
        let rows = try context.fetch(FetchDescriptor<HydrationEntry>(
            predicate: #Predicate<HydrationEntry> { $0.date >= lo && $0.date <= hi }
        ))
        return rows.first { matches($0, dto) }
    }

    // MARK: - Completions

    static func completion(matching dto: CompletionHistoryDTO, in context: ModelContext) throws -> CompletionHistory? {
        let (lo, hi) = bounds(dto.timestamp)
        let domain = dto.domain
        let rows = try context.fetch(FetchDescriptor<CompletionHistory>(
            predicate: #Predicate<CompletionHistory> { $0.domain == domain && $0.timestamp >= lo && $0.timestamp <= hi }
        ))
        return rows.first
    }

    // MARK: - Workout events

    /// sourceID first, then the HealthKit workout, then the day and kind for
    /// old rows that carry neither.
    static func workoutEvent(matching dto: WorkoutEventDTO, in context: ModelContext) throws -> WorkoutEvent? {
        if dto.sourceID != nil {
            // Optional on both sides so the predicate compares like types.
            let id: UUID? = dto.sourceID
            let rows = try context.fetch(FetchDescriptor<WorkoutEvent>(
                predicate: #Predicate<WorkoutEvent> { $0.sourceID == id }
            ))
            if let row = rows.first { return row }
        }
        if dto.hkWorkoutUUID != nil {
            let hk: UUID? = dto.hkWorkoutUUID
            let rows = try context.fetch(FetchDescriptor<WorkoutEvent>(
                predicate: #Predicate<WorkoutEvent> { $0.hkWorkoutUUID == hk }
            ))
            if let row = rows.first { return row }
        }
        guard dto.sourceID == nil, dto.hkWorkoutUUID == nil else { return nil }
        let (lo, hi) = bounds(dto.date)
        let source = dto.source
        let rows = try context.fetch(FetchDescriptor<WorkoutEvent>(
            predicate: #Predicate<WorkoutEvent> { $0.source == source && $0.date >= lo && $0.date <= hi }
        ))
        return rows.first { $0.sourceID == nil && $0.hkWorkoutUUID == nil && $0.completed == dto.completed }
    }

    // MARK: - Effort records

    static func effortRecord(id: UUID, in context: ModelContext) throws -> WorkoutEffortRecord? {
        try context.fetch(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate<WorkoutEffortRecord> { $0.id == id }
        )).first
    }

    // MARK: - Sessions

    static func liftSession(matching dto: LiftSessionDTO, in context: ModelContext) throws -> LiftSession? {
        if dto.sessionID != nil {
            let id: UUID? = dto.sessionID
            let rows = try context.fetch(FetchDescriptor<LiftSession>(
                predicate: #Predicate<LiftSession> { $0.sessionID == id }
            ))
            return rows.first
        }
        let (lo, hi) = bounds(dto.date)
        let template = dto.template
        return try context.fetch(FetchDescriptor<LiftSession>(
            predicate: #Predicate<LiftSession> { $0.template == template && $0.date >= lo && $0.date <= hi }
        )).first
    }

    static func swimSession(matching dto: SwimSessionDTO, in context: ModelContext) throws -> SwimSession? {
        let (lo, hi) = bounds(dto.date)
        return try context.fetch(FetchDescriptor<SwimSession>(
            predicate: #Predicate<SwimSession> { $0.date >= lo && $0.date <= hi }
        )).first
    }

    static func basketballSession(matching dto: BasketballSessionDTO, in context: ModelContext) throws -> BasketballSession? {
        let (lo, hi) = bounds(dto.startTime)
        return try context.fetch(FetchDescriptor<BasketballSession>(
            predicate: #Predicate<BasketballSession> { $0.startTime >= lo && $0.startTime <= hi }
        )).first
    }

    static func customSession(matching dto: CustomActivitySessionDTO, in context: ModelContext) throws -> CustomActivitySession? {
        let (lo, hi) = bounds(dto.date)
        let name = dto.templateName
        return try context.fetch(FetchDescriptor<CustomActivitySession>(
            predicate: #Predicate<CustomActivitySession> { $0.templateName == name && $0.date >= lo && $0.date <= hi }
        )).first
    }

    // MARK: - Helpers

    private static func bounds(_ date: Date) -> (Date, Date) {
        (date.addingTimeInterval(-dateTolerance), date.addingTimeInterval(dateTolerance))
    }
}
