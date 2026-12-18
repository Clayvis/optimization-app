import XCTest
import SwiftData
@testable import PersonalOptimization

/// Covers the non-destructive store-open recovery ladder that replaced the
/// launch-time `fatalError`. The contract under test: a store that cannot be
/// opened must degrade to a launchable container instead of crashing, and must
/// never delete on-disk data.
@MainActor
final class PersistenceBootstrapTests: XCTestCase {

    private let dob = Date(timeIntervalSince1970: 764_985_600)

    // MARK: - PersistenceMode

    func testDurabilityMapping() {
        XCTAssertTrue(PersistenceMode.full.isDurable)
        XCTAssertFalse(PersistenceMode.recovery(reason: "x").isDurable,
                       "Recovery is in-memory; writes must not be treated as durable.")
    }

    func testDiagnosticReportIncludesUnderlyingCodesWithoutRecordDetails() {
        let underlying = NSError(domain: NSCocoaErrorDomain, code: 134504,
                                 userInfo: [NSLocalizedDescriptionKey: "Private workout record"])
        let error = NSError(domain: "Store", code: 1,
                            userInfo: [NSUnderlyingErrorKey: underlying, "path": "/private/store"])
        let report = PersistenceBootstrap.diagnosticFailure(stage: "Local store", error: error)
        XCTAssertTrue(report.contains("134504"))
        XCTAssertTrue(report.contains("Local store"))
        XCTAssertFalse(report.contains("Private workout"))
        XCTAssertFalse(report.contains("/private"))
    }

    // MARK: - In-memory rung

    func testInMemoryContainerRoundTrips() throws {
        let container = PersistenceBootstrap.inMemory()
        let context = container.mainContext
        context.insert(UserProfile(name: "Test", dob: dob, sex: "male"))
        try context.save()

        let fetched = try context.fetch(FetchDescriptor<UserProfile>())
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched.first?.name, "Test")
    }

    // MARK: - Disk store

    /// The production store opens on disk with no CloudKit mirroring (health
    /// data stays on the device), and what it saves is there the next time
    /// it opens.
    func testDiskStoreOpensWithoutCloudKitAndKeepsItsRows() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PersistenceBootstrapTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: directory)  // MARK: try? justified - cleanup of a temp folder.
        }
        let url = directory.appendingPathComponent("store.sqlite")

        do {
            let first = PersistenceBootstrap.makeAppContainer(storeURL: url)
            XCTAssertEqual(first.mode, .full)
            XCTAssertTrue(first.diagnostics.isEmpty)
            XCTAssertFalse(first.container.configurations.isEmpty)
            for configuration in first.container.configurations {
                XCTAssertNil(configuration.cloudKitContainerIdentifier, "The store must not mirror to iCloud")
                XCTAssertFalse(configuration.isStoredInMemoryOnly)
            }
            first.container.mainContext.insert(UserProfile(name: "On disk", dob: dob, sex: "male"))
            try first.container.mainContext.save()
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let reopened = PersistenceBootstrap.makeAppContainer(storeURL: url)
        XCTAssertEqual(reopened.mode, .full)
        XCTAssertEqual(try reopened.container.mainContext.fetch(FetchDescriptor<UserProfile>()).map(\.name), ["On disk"])
    }

    // MARK: - Recovery ladder

    /// An on-disk store that cannot be created (path under /dev/null is not a
    /// directory) must NOT crash. The disk rung cannot run, so the ladder lands
    /// on the in-memory recovery rung, reports `.recovery`, and still hands back a
    /// usable container so the app can launch to a recovery screen.
    func testUnopenableStoreDegradesToRecoveryWithoutCrashing() throws {
        let unwritable = URL(fileURLWithPath: "/dev/null/PersonalOptimization/cannot.store")

        let bootstrap = PersistenceBootstrap.makeAppContainer(storeURL: unwritable)

        XCTAssertTrue(bootstrap.diagnostics.contains("Store directory:"))
        XCTAssertTrue(bootstrap.diagnostics.contains("App:"))
        XCTAssertFalse(bootstrap.diagnostics.contains("/dev/null"))
        XCTAssertFalse(bootstrap.mode.isDurable)
        guard case .recovery = bootstrap.mode else {
            return XCTFail("Expected .recovery, got \(bootstrap.mode)")
        }

        // Container is launchable: an in-memory write/read round-trips, proving
        // the app would reach UI rather than crash.
        let context = bootstrap.container.mainContext
        context.insert(UserProfile(name: "Recovery", dob: dob, sex: "male"))
        try context.save()
        XCTAssertEqual(try context.fetch(FetchDescriptor<UserProfile>()).count, 1)
    }
}
