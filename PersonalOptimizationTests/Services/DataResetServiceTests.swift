import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class DataResetServiceTests: XCTestCase {
    private var defaults: UserDefaults!
    private var shared: UserDefaults!
    private var suiteNames: [String] = []
    private var backupDirectory: URL!

    override func setUp() async throws {
        try await super.setUp()
        let main = "reset-main-\(UUID().uuidString)"
        let group = "reset-group-\(UUID().uuidString)"
        suiteNames = [main, group]
        defaults = UserDefaults(suiteName: main)
        shared = UserDefaults(suiteName: group)
        backupDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("reset-backups-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        for name in suiteNames { UserDefaults().removePersistentDomain(forName: name) }
        try? FileManager.default.removeItem(at: backupDirectory)  // MARK: try? justified - cleanup of a temp folder that may not exist.
        try await super.tearDown()
    }

    func test_resetEverything_erasesEveryRowAndReturnsToSetup() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = ProfileService.currentOrCreate(modelContext: context)
        profile.name = "Clay"
        profile.onboardingCompleted = true
        context.insert(LiftSession(date: Date(), template: "Lift A"))
        context.insert(ScheduleSuggestion(generatedAt: Date(), summary: "s", detail: "d", changeType: .shiftBlock))
        try context.save()

        let outcome = try DataResetService.resetEverything(modelContext: context, defaults: defaults,
                                                           sharedDefaults: shared, backupDirectory: backupDirectory)

        XCTAssertGreaterThanOrEqual(outcome.deletedRows, 3)
        XCTAssertTrue(try context.fetch(FetchDescriptor<UserProfile>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<LiftSession>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<ScheduleSuggestion>()).isEmpty)

        let fresh = ProfileService.currentOrCreate(modelContext: context)
        XCTAssertFalse(fresh.onboardingCompleted, "A new profile must go through setup.")
        XCTAssertEqual(fresh.name, "")
    }

    func test_resetEverything_savesABackupWithTheOldDataFirst() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = ProfileService.currentOrCreate(modelContext: context)
        profile.name = "Backup check"
        try context.save()

        let outcome = try DataResetService.resetEverything(modelContext: context, defaults: defaults,
                                                           sharedDefaults: shared, backupDirectory: backupDirectory)

        let url = try XCTUnwrap(outcome.backupURL)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("Backup check"))
    }

    func test_resetEverything_clearsAppSettingsAndMarksTheFreshStart() throws {
        let container = try InMemoryContainer.make()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        defaults.set(true, forKey: HabitReminderSettings.fastStartKey)
        shared.set("tired", forKey: "mascotWidget.state")

        _ = try DataResetService.resetEverything(modelContext: container.mainContext, defaults: defaults,
                                                 sharedDefaults: shared, backupDirectory: backupDirectory, now: start)

        XCTAssertNil(defaults.object(forKey: HabitReminderSettings.fastStartKey))
        XCTAssertNil(shared.object(forKey: "mascotWidget.state"))
        XCTAssertEqual(FreshStart.date(defaults: defaults), start)
    }
}
