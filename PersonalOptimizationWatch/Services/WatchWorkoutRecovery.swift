import Foundation
import SwiftData

/// Finds the unfinished session row behind a workout watchOS kept running
/// across a relaunch, so the same workout screen reopens.
@MainActor
enum WatchWorkoutRecovery {
    /// Rows starting within this many seconds of the saved start match.
    static let startTolerance: TimeInterval = 600

    static func destination(for context: LiveWorkoutContext, modelContext: ModelContext) -> WatchWorkoutRouter.Destination {
        switch context.kind {
        case .lift:
            let id: UUID? = context.workoutID
            let matches = modelContext.fetchOrEmpty(FetchDescriptor<LiftSession>(
                predicate: #Predicate { $0.sessionID == id && $0.durationMinutes == 0 }
            ))
            if let session = matches.first { return .lift(.resume(session)) }
        case .basketball:
            let rows = modelContext.fetchOrEmpty(recent(FetchDescriptor<BasketballSession>(
                sortBy: [SortDescriptor(\.startTime, order: .reverse)])))
            if let session = rows.first(where: { $0.startTime == $0.endTime && near($0.startTime, context.start) }) {
                return .basketball(resume: session)
            }
        case .swim:
            let rows = modelContext.fetchOrEmpty(recent(FetchDescriptor<SwimSession>(
                sortBy: [SortDescriptor(\.date, order: .reverse)])))
            if let session = rows.first(where: { $0.durationMinutes == 0 && near($0.date, context.start) }) {
                return .swim(resume: session)
            }
        case .custom:
            let name = context.title
            let rows = modelContext.fetchOrEmpty(recent(FetchDescriptor<CustomActivitySession>(
                sortBy: [SortDescriptor(\.date, order: .reverse)])))
            let templates = modelContext.fetchOrEmpty(FetchDescriptor<CustomActivityTemplate>(
                predicate: #Predicate { $0.name == name }))
            if let session = rows.first(where: { $0.durationMinutes == 0 && $0.templateName == name && near($0.date, context.start) }),
               let template = templates.first(where: { !$0.archived }) ?? templates.first {
                return .custom(template, resume: session)
            }
        }
        return .recovered(context)
    }

    private static func recent<T>(_ descriptor: FetchDescriptor<T>) -> FetchDescriptor<T> {
        var limited = descriptor
        limited.fetchLimit = 20
        return limited
    }

    private static func near(_ date: Date, _ start: Date) -> Bool {
        abs(date.timeIntervalSince(start)) <= startTolerance
    }
}
