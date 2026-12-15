import Foundation

/// Why a workout session could not be discarded.
enum SessionDiscardError: LocalizedError, Equatable {
    /// The session already finished; finished sessions are kept (retention).
    case finished

    var errorDescription: String? {
        switch self {
        case .finished: return "This workout already finished, so it was kept."
        }
    }
}
