import Foundation
import Observation

/// How a lift workout begins on the watch.
enum LiftWatchStart {
    /// Today's coach plan (a lift PrescribedWorkout).
    case plan(PrescribedWorkout)
    /// An empty workout; exercises are added as the user trains.
    case freestyle
    /// The same exercises as a finished workout.
    case repeating(LiftSession)
    /// An unfinished workout reopened after a relaunch.
    case resume(LiftSession)
}

/// The one workout screen shown at a time. While a destination is set the
/// watch shows that workout full screen in place of the page carousel, so a
/// running workout can't be left behind by swiping back or paging away; it
/// closes only after End (and the effort screen) or Discard.
@Observable
@MainActor
final class WatchWorkoutRouter {
    static let shared = WatchWorkoutRouter()

    enum Destination {
        case lift(LiftWatchStart)
        /// `resume`: the unfinished session of a workout watchOS kept running.
        case basketball(resume: BasketballSession?)
        case swim(resume: SwimSession?)
        case custom(CustomActivityTemplate, resume: CustomActivitySession?)
        /// A workout watchOS kept running whose session row is gone: only its
        /// Health workout and effort record can be saved.
        case recovered(LiveWorkoutContext)
    }

    private(set) var destination: Destination?
    /// Changes with every destination so the workout screen starts fresh.
    private(set) var token = UUID()

    /// Opens a workout unless one is already showing.
    func open(_ destination: Destination) {
        guard self.destination == nil else { return }
        self.destination = destination
        token = UUID()
    }

    func close() {
        destination = nil
    }

    /// True while a workout screen is open, or a workout watchOS kept
    /// running (or one that ended but was not saved yet) waits to reopen.
    /// The iPhone's snapshot and history wait then, because the workout
    /// screen holds the rows they replace.
    var isWorkoutOpen: Bool {
        let live = LiveWorkoutSessionService.shared
        return destination != nil || live.hasAttachableWorkout || live.recoveredContext != nil
    }
}
