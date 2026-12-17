import AppIntents
import Foundation
import SwiftData
import os

struct StartCurrentBlockWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Start workout for current block"
    static let description = IntentDescription("Reads the current scheduled block and starts the matching workout (Lift, Basketball, or Swim).")

    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let module = WorkoutIntentRouter.currentBlockModule()
        let summary = module.map { "Starting \($0.replacingOccurrences(of: "_", with: " "))" } ?? "No workout block right now"
        return .result(dialog: IntentDialog(stringLiteral: summary))
    }
}

/// Resolves the current ScheduleBlock module so intents and watch UI agree.
@MainActor
enum WorkoutIntentRouter {
    static func currentBlockModule(now: Date = Date()) -> String? {
        guard let wrapper = ModelContainerWrapper.shared else { return nil }
        let service = ScheduleService(modelContext: wrapper.mainContext)
        return service.currentBlock(at: now)?.module
    }
}

/// Gives App Intents the same ModelContainer the host app uses
/// (`PersistenceBootstrap.shared()`, the App Group store). Before this the
/// wrapper built its own configuration without a URL, so intents opened a
/// second, CloudKit-mirrored default.store in the sandbox. Nil when the store
/// only opened in recovery mode (in-memory), so intents report the failure
/// instead of writing rows that would be lost.
@MainActor
final class ModelContainerWrapper {
    static let shared: ModelContainerWrapper? = ModelContainerWrapper()

    let container: ModelContainer

    private init?() {
        let bootstrap = PersistenceBootstrap.shared()
        guard bootstrap.mode.isDurable else {
            Logger.persistence.error("App Intents: the store opened in recovery mode, so intents will not write.")
            return nil
        }
        self.container = bootstrap.container
    }

    var mainContext: ModelContext { container.mainContext }
}
