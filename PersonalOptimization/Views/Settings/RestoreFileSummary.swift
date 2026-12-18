import Foundation

/// What an export file holds, read before a restore so the user can see it
/// and confirm. Decodes the same ExportPayload, with the same date strategy,
/// that JSONImportService.restore decodes, and changes nothing.
struct RestoreFileSummary {
    struct Line: Identifiable {
        let label: String
        let count: Int
        var id: String { label }
    }

    let version: Int
    let exportedAt: Date
    let hasProfile: Bool
    /// True when the restored profile will not be marked as set up (no
    /// profile in the file, or a backup from before that field was exported),
    /// so the app shows setup after the restore.
    let showsSetupAfterRestore: Bool
    /// Record counts per type, only types with at least one record, in a
    /// fixed display order.
    let lines: [Line]
    /// Types this file has no key for, because an older build wrote it.
    /// Restore leaves the current rows of these types as they are.
    let keptTypes: [String]

    var isSupportedVersion: Bool { JSONImportService.supportedVersions.contains(version) }

    var totalRecords: Int { lines.reduce(0) { $0 + $1.count } }

    /// Reads a summary from an export file's bytes.
    /// - Throws: `JSONImportError.decodingFailed` when the bytes are not an
    ///   export payload. An unsupported version does not throw here; check
    ///   `isSupportedVersion`.
    static func read(_ data: Data) throws -> RestoreFileSummary {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload: ExportPayload
        do {
            payload = try decoder.decode(ExportPayload.self, from: data)
        } catch {
            throw JSONImportError.decodingFailed(error)
        }
        return RestoreFileSummary(payload: payload)
    }

    init(payload p: ExportPayload) {
        version = p.version
        exportedAt = p.exportedAt
        hasProfile = p.userProfile != nil
        showsSetupAfterRestore = p.userProfile?.onboardingCompleted != true

        // Restore always replaces these types, present in the file or not.
        let alwaysReplaced: [(label: String, count: Int)] = [
            (String(localized: "Schedule blocks"), p.scheduleBlocks.count),
            (String(localized: "Daily logs"), p.dailyLogs.count),
            (String(localized: "Lift sessions"), p.liftSessions.count),
            (String(localized: "Basketball sessions"), p.basketballSessions.count),
            (String(localized: "Swim sessions"), p.swimSessions.count),
            (String(localized: "Lab draws"), p.labDraws.count),
            (String(localized: "Wearable entries"), p.wearableEntries.count),
            (String(localized: "Protocol entries"), p.protocolEntries.count),
            (String(localized: "Pomodoro sessions"), p.pomodoroSessions.count),
            (String(localized: "Admin tasks"), p.adminTasks.count),
            (String(localized: "Learning streaks"), p.learningStreaks.count),
            (String(localized: "Mascot history"), p.characterStateLogs.count),
            (String(localized: "Activity archives"), p.activityArchives?.count ?? 0),
            (String(localized: "Detected patterns"), p.detectedPatterns?.count ?? 0),
            (String(localized: "Prescribed workouts"), p.prescribedWorkouts?.count ?? 0),
            (String(localized: "Schedule suggestions"), p.scheduleSuggestions?.count ?? 0),
            (String(localized: "Weekly programs"), p.weeklyPrograms?.count ?? 0)
        ]
        // Restore replaces these types only when the file carries their key.
        let replacedWhenPresent: [(label: String, count: Int?)] = [
            (String(localized: "InBody scans"), p.inBodyScans?.count),
            (String(localized: "Saved meals"), p.savedNutritionMeals?.count),
            (String(localized: "Workout effort records"), p.workoutEffortRecords?.count),
            (String(localized: "Streak counters"), p.streakCounters?.count),
            (String(localized: "Workout events"), p.workoutEvents?.count),
            (String(localized: "Completion history"), p.completionHistory?.count),
            (String(localized: "Streak freezes used"), p.freezeApplications?.count),
            (String(localized: "Water entries"), p.hydrationEntries?.count),
            (String(localized: "Coach insights"), p.coachInsights?.count),
            (String(localized: "Custom activities"), p.customActivityTemplates?.count),
            (String(localized: "Custom activity sessions"), p.customActivitySessions?.count),
            (String(localized: "Implementation intentions"), p.implementationIntentions?.count),
            (String(localized: "Weekly reflections"), p.weeklyReflections?.count),
            (String(localized: "Coach memories"), p.coachMemories?.count),
            (String(localized: "Lapse events"), p.lapseEvents?.count),
            (String(localized: "Milestones"), p.milestoneUnlocks?.count),
            (String(localized: "Achievements"), p.achievements?.count),
            (String(localized: "Coach persona"), p.userPersonas?.count),
            (String(localized: "Schedule generation runs"), p.scheduleGenerationRuns?.count),
            (String(localized: "AI usage days"), p.tokenUsageEntries?.count),
            (String(localized: "Foods"), p.foodItems?.count),
            (String(localized: "Food log entries"), p.foodEntries?.count),
            (String(localized: "Nutrition targets"), p.nutritionTargets?.count)
        ]

        var lines: [Line] = []
        for entry in alwaysReplaced where entry.count > 0 {
            lines.append(Line(label: entry.label, count: entry.count))
        }
        var kept: [String] = []
        for entry in replacedWhenPresent {
            if let count = entry.count {
                if count > 0 { lines.append(Line(label: entry.label, count: count)) }
            } else {
                kept.append(entry.label)
            }
        }
        self.lines = lines
        keptTypes = kept
    }

    /// The error from reading or restoring a file, in plain words.
    static func plainMessage(for error: Error) -> String {
        switch error {
        case JSONImportError.decodingFailed:
            return String(localized: "This file is not an export from this app, or it is damaged.")
        case JSONImportError.unsupportedVersion(let version):
            return String(localized: "This export uses format version \(version), which this version of the app can't restore.")
        default:
            return error.localizedDescription
        }
    }
}
