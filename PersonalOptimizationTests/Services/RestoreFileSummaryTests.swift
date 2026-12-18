import XCTest
import SwiftData
@testable import PersonalOptimization

/// The summary the restore screen shows before it asks to replace data.
@MainActor
final class RestoreFileSummaryTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
    }

    override func tearDown() async throws {
        context = nil
        container = nil
        try await super.tearDown()
    }

    func test_emptyStoreExport_hasNoLinesAndKeepsNothing() throws {
        let exportedAt = Date(timeIntervalSince1970: 1_766_000_000)
        let data = try JSONExportService.export(modelContext: context, exportedAt: exportedAt)

        let summary = try RestoreFileSummary.read(data)

        XCTAssertEqual(summary.version, 2)
        XCTAssertEqual(summary.exportedAt, exportedAt)
        XCTAssertTrue(summary.isSupportedVersion)
        XCTAssertFalse(summary.hasProfile)
        XCTAssertTrue(summary.showsSetupAfterRestore, "No profile in the file, so setup shows")
        XCTAssertTrue(summary.lines.isEmpty)
        XCTAssertEqual(summary.totalRecords, 0)
        XCTAssertTrue(summary.keptTypes.isEmpty, "A current export carries every key")
    }

    func test_countsPerTypeAndProfile() throws {
        let profile = UserProfile(name: "Summary")
        profile.onboardingCompleted = true
        context.insert(profile)
        context.insert(DailyLog(date: Date(timeIntervalSince1970: 1_765_900_000)))
        context.insert(DailyLog(date: Date(timeIntervalSince1970: 1_766_000_000)))
        try context.save()
        let data = try JSONExportService.export(modelContext: context)

        let summary = try RestoreFileSummary.read(data)

        XCTAssertTrue(summary.hasProfile)
        XCTAssertFalse(summary.showsSetupAfterRestore)
        XCTAssertEqual(summary.lines.first { $0.label == "Daily logs" }?.count, 2)
        XCTAssertNil(summary.lines.first { $0.label == "Schedule blocks" }, "Empty types are left out")
        XCTAssertEqual(summary.totalRecords, summary.lines.reduce(0) { $0 + $1.count })
    }

    func test_olderBackup_listsTheTypesRestoreKeeps() throws {
        context.insert(UserProfile(name: "Older"))
        try context.save()
        let data = try JSONExportService.export(modelContext: context)
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "foodEntries")
        json.removeValue(forKey: "inBodyScans")
        if var profileJSON = json["userProfile"] as? [String: Any] {
            profileJSON.removeValue(forKey: "onboardingCompleted")
            json["userProfile"] = profileJSON
        }
        let olderBackup = try JSONSerialization.data(withJSONObject: json)

        let summary = try RestoreFileSummary.read(olderBackup)

        XCTAssertEqual(summary.keptTypes, ["InBody scans", "Food log entries"])
        XCTAssertTrue(summary.hasProfile)
        XCTAssertTrue(summary.showsSetupAfterRestore, "No onboarding flag, so the restored profile starts unset")
    }

    func test_unsupportedVersion_readsButIsNotRestorable() throws {
        let json = #"{"version":99,"exportedAt":"2026-01-01T00:00:00Z","scheduleBlocks":[],"dailyLogs":[],"liftSessions":[],"basketballSessions":[],"swimSessions":[],"labDraws":[],"wearableEntries":[],"protocolEntries":[],"pomodoroSessions":[],"adminTasks":[],"learningStreaks":[],"characterStateLogs":[]}"#

        let summary = try RestoreFileSummary.read(Data(json.utf8))

        XCTAssertEqual(summary.version, 99)
        XCTAssertFalse(summary.isSupportedVersion)
        XCTAssertTrue(RestoreFileSummary.plainMessage(for: JSONImportError.unsupportedVersion(99)).contains("99"))
    }

    func test_malformedFile_throwsDecodingFailedWithPlainMessage() {
        XCTAssertThrowsError(try RestoreFileSummary.read(Data("not json".utf8))) { error in
            guard case JSONImportError.decodingFailed = error else {
                XCTFail("Expected decodingFailed, got \(error)")
                return
            }
            XCTAssertEqual(RestoreFileSummary.plainMessage(for: error),
                           "This file is not an export from this app, or it is damaged.")
        }
    }

    func test_supportedVersionsMatchWhatExportWrites() throws {
        let data = try JSONExportService.export(modelContext: context)
        let summary = try RestoreFileSummary.read(data)
        XCTAssertTrue(JSONImportService.supportedVersions.contains(summary.version))
        XCTAssertTrue(JSONImportService.supportedVersions.contains(1), "Version 1 backups still restore")
    }
}
