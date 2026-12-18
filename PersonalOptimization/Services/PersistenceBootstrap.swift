import Foundation
import SwiftData
import os

/// Degradation state after attempting to open the persistent store.
///
/// The app must never hard-crash at launch because a SwiftData migration,
/// store corruption, or a lost App Group entitlement failed to open the
/// on-disk store. `PersistenceBootstrap` walks a non-destructive recovery
/// ladder and reports which rung it landed on so the UI can tell the user
/// the truth.
///
/// Retention rule (CLAUDE.md): the on-disk store is NEVER deleted by this
/// ladder. Recovery degrades functionality, it does not destroy data.
enum PersistenceMode: Equatable, Sendable {
    /// The App Group store opened with schema migration. Full functionality.
    /// The store stays on this device; the iPhone and the Watch sync directly
    /// over WatchConnectivity, not through iCloud.
    case full

    /// The on-disk store could not be opened at all. The app launches against
    /// a throwaway in-memory store so the user reaches a recovery screen
    /// instead of a crash. The disk store is not reset.
    /// Writes in this mode are not persisted, so the UI must block data entry.
    case recovery(reason: String)

    /// True when the backing store is real and durable (writes persist). Used
    /// to gate the launch side-effect sequence: seeding, HealthKit sync, and
    /// the iPhone and Watch sync must not run against a throwaway store.
    var isDurable: Bool {
        switch self {
        case .full: return true
        case .recovery: return false
        }
    }
}

/// Opens the production `ModelContainer` behind a non-destructive recovery
/// ladder shared by every target (iOS app, Watch app). Replaces the bare
/// `fatalError` on store-open failure: a field build that previously launched
/// can hit a migration or corruption failure and this degrades to a recovery
/// launch instead of crashing.
struct PersistenceBootstrap {
    let container: ModelContainer
    let mode: PersistenceMode
    var diagnostics: String = ""

    /// Build the production container.
    ///
    /// Ladder (the second rung is tried only if the first one threw):
    /// 1. App Group store + migration, no CloudKit            -> `.full`
    /// 2. Throwaway in-memory store (on-disk store untouched) -> `.recovery`
    ///
    /// - Note: This ladder relies on `ModelContainer` surfacing open failures
    ///   as thrown errors (its documented behavior). The only `fatalError` in
    ///   this type lives in `inMemory(schema:logger:)` and is reachable solely
    ///   when the compiled `Schema` is structurally invalid: a build-time
    ///   programmer error that fails in dev/CI and cannot occur on a shipped
    ///   build that has launched before. No runtime data condition reaches it.
    @MainActor
    static func makeAppContainer(
        schema: Schema = AppSchema.schema(),
        migrationPlan: (any SchemaMigrationPlan.Type)? = AppSchema.migrationPlan,
        storeURL: URL? = AppGroupContainer.storeURL(),
        logger: Logger = Logger.persistence
    ) -> PersistenceBootstrap {
        let resolvedURL = storeURL
            ?? URL.applicationSupportDirectory.appending(path: "default.store")

        // The disk rung is attempted only when the store's parent directory
        // is usable; if it throws (or the directory is impossible) we fall
        // through to the in-memory recovery rung.
        var failures: [String] = []
        if ensureStoreDirectory(for: resolvedURL, logger: logger, failures: &failures),
           let disk = openDiskStore(
               schema: schema,
               migrationPlan: migrationPlan,
               url: resolvedURL,
               logger: logger,
               failures: &failures
           ) {
            return disk
        }

        // Rung 2: throwaway in-memory store. Do not delete or reset the
        // on-disk store, so a later build can recover it. Lets the app reach
        // a recovery screen instead of crashing.
        logger.fault("Launching in recovery mode (in-memory). On-disk store preserved, not opened.")
        let container = PersistenceBootstrap.inMemory(schema: schema, logger: logger)
        return PersistenceBootstrap(
            container: container,
            mode: .recovery(reason: String(localized: "The database could not be opened. The app has not erased or reset your saved data.")),
            diagnostics: diagnosticReport(failures: failures)
        )
    }

    /// The production store for this process, opened once.
    ///
    /// The iOS app, the Watch app and the App Intents compiled into both all
    /// read this one value, so a process never opens the store twice.
    /// Whichever caller comes first (the App's init, or an intent run before
    /// it) opens the store; later callers get the same container and mode.
    @MainActor
    static func shared() -> PersistenceBootstrap {
        if let existing = processShared { return existing }
        let opened = makeAppContainer()
        processShared = opened
        return opened
    }

    @MainActor private static var processShared: PersistenceBootstrap?

    /// Ensures the store's parent directory exists before SwiftData opens it.
    /// Returns false when the path is structurally impossible (e.g. a parent
    /// that is not a directory, as in `/dev/null/...`). This matters because on
    /// iOS 26 / Xcode 26 `ModelContainer(...)` aborts (SIGABRT) rather than
    /// throwing on such a path, which would defeat the whole recovery ladder.
    /// Pre-flighting the directory keeps the failure catchable so the caller can
    /// degrade to recovery. `withIntermediateDirectories: true` is a no-op when
    /// the directory already exists, so production launches are unaffected.
    @MainActor
    private static func ensureStoreDirectory(for url: URL, logger: Logger, failures: inout [String]) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            return true
        } catch {
            failures.append(diagnosticFailure(stage: "Store directory", error: error))
            logger.fault("Store parent directory not creatable: \(error.localizedDescription, privacy: .public). Skipping the disk store, degrading to recovery.")
            return false
        }
    }

    /// Opens the on-disk store at `url` without CloudKit. Returns the opened
    /// container, or nil when it throws (caller degrades to in-memory
    /// recovery). The on-disk bytes are never deleted on failure.
    @MainActor
    private static func openDiskStore(
        schema: Schema,
        migrationPlan: (any SchemaMigrationPlan.Type)?,
        url: URL,
        logger: Logger,
        failures: inout [String]
    ) -> PersistenceBootstrap? {
        do {
            let config = ModelConfiguration(
                schema: schema,
                url: url,
                cloudKitDatabase: .none
            )
            let container = try ModelContainer(
                for: schema,
                migrationPlan: migrationPlan,
                configurations: [config]
            )
            return PersistenceBootstrap(container: container, mode: .full)
        } catch {
            failures.append(diagnosticFailure(stage: "Local store", error: error))
            logger.fault("Store open failed: \(error.localizedDescription, privacy: .public). Falling back to in-memory recovery.")
            return nil
        }
    }

    /// Only error types/codes and build information, never database rows, paths,
    /// or NSError userInfo values. SwiftData sometimes hides the underlying
    /// Core Data error; the device console may still be needed in that case.
    static func diagnosticFailure(stage: String, error: Error) -> String {
        var codes = [String(reflecting: type(of: error))]
        var current: NSError? = error as NSError
        for _ in 0..<5 {
            guard let value = current else { break }
            codes.append("\(value.domain) (\(value.code))")
            current = value.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return "\(stage): " + codes.joined(separator: " → ")
    }

    private static func diagnosticReport(failures: [String]) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        return ([
            "PersonalOptimization database startup report",
            "App: \(version) (\(build))",
            "OS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Schema: \(AppSchema.current.versionIdentifier)",
            "Recovery mode. No database reset requested."
        ] + failures).joined(separator: "\n")
    }

    /// Build an in-memory container over the app schema (no disk, no CloudKit,
    /// no migration). Used for the recovery rung and by the test host.
    ///
    /// - Note: The single `fatalError` here is reachable only when the compiled
    ///   `Schema` is structurally invalid. With no disk IO or
    ///   migration in play there is no runtime/data failure mode, so this is a
    ///   build-time error and crashing is the honest signal.
    @MainActor
    static func inMemory(
        schema: Schema = AppSchema.schema(),
        logger: Logger = Logger.persistence
    ) -> ModelContainer {
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            logger.fault("In-memory container failed; compiled Schema is invalid: \(error.localizedDescription, privacy: .public)")
            fatalError("PersistenceBootstrap.inMemory: compiled Schema is invalid: \(error)")
        }
    }
}
