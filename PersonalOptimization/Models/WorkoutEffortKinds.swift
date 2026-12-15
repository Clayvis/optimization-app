import Foundation

// Raw-value kinds stored on `WorkoutEffortRecord` (SchemaV14). Foundation only,
// so the pure TrainingLoad engine and its macOS harness can use them without
// SwiftData, and the complications target (which compiles Models/ but not
// Modules/Training) still sees every type the model references.

/// Coarse activity of one effort record. Raw values are persisted.
enum WorkoutEffortActivity: String, Codable, CaseIterable, Sendable {
    case lift
    case basketball
    case swim
    case custom
    case cardio
    case other
}

/// Where an effort record was written. Raw values are persisted.
enum WorkoutEffortOrigin: String, Codable, CaseIterable, Sendable {
    /// A session logged in the iPhone app.
    case phone
    /// A session recorded by this app's Apple Watch app.
    case watch
    /// An HKWorkout imported from Health (Apple's Workout app, a third-party
    /// app, or this app's watch before its own record arrives by CloudKit).
    case healthImport
}

/// Which input produced a record's 1-10 effort, and so its load. Raw values
/// are persisted.
enum WorkoutEffortLoadBasis: String, Codable, CaseIterable, Sendable {
    /// The user's own 1-10 rating (Apple's workout effort score).
    case userEffort
    /// Apple's estimated workout effort score.
    case appleEffort
    /// Derived from average heart rate as a share of heart-rate reserve.
    case heartRate
    /// The activity's default effort when nothing was measured.
    case activityDefault = "default"
}
