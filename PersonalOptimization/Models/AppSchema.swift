import Foundation
import SwiftData

/// Single source of truth for the SwiftData schema version used by every
/// production target (iOS app, Watch app, Watch Complications, App Intents,
/// background extensions). Updating `current` here is the only place that
/// needs to change when a new schema version is added.
///
/// Why this exists: three targets open one App Group store, and the iPhone and
/// the Watch exchange its rows. If they declared different schema versions, a
/// target would open or receive rows with fields it does not know about, and
/// SwiftData would have to decide what to do. The safe answer is "do not let that happen". Funnel everything
/// through AppSchema and the compiler ensures parity.
enum AppSchema {
    /// The current versioned schema. Bump in one place when a new SchemaVN is
    /// added (and add its migration stage in AppMigrationPlan.stages).
    /// SchemaV14 adds WorkoutEffortRecord (per-workout effort and load).
    /// Historical workout models are frozen so every released upgrade path
    /// stays recognizable.
    static let current: any VersionedSchema.Type = SchemaV14.self

    /// Builds the Schema object for ModelContainer initialisation.
    static func schema() -> Schema {
        Schema(versionedSchema: current)
    }

    /// Migration plan used by every production ModelContainer.
    static var migrationPlan: any SchemaMigrationPlan.Type { AppMigrationPlan.self }
}
