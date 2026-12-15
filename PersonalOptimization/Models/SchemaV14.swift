import SwiftData

/// Per-workout effort and training load (WorkoutEffortRecord). Additive only:
/// no existing model changes, so V13's models are reused as they are. If a
/// V13 model ever changes, freeze its released shape in SchemaV13.swift first.
enum SchemaV14: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(14, 0, 0) }
    static var models: [any PersistentModel.Type] {
        SchemaV13.models + [
            WorkoutEffortRecord.self
        ]
    }
}
