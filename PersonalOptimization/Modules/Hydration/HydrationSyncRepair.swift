import Foundation
import SwiftData
import os

/// Repairs day totals after the iPhone applies changes from the Watch:
/// merges duplicate DailyLog rows (`DailyLogStore.dedupe`), then reconciles
/// today's and yesterday's water with their HydrationEntry rows
/// (`HydrationService.reconcileRecentDays`). `PhoneSyncCoordinator` runs it;
/// the Watch takes the repaired result from the iPhone's next snapshot.
@MainActor
enum HydrationSyncRepair {

    /// Runs the repair now. Failures are logged; the next sync or log
    /// retries. Returns true when a row changed. `resolvingRowsWithoutID:
    /// false` leaves alone days whose rows predate row IDs (see
    /// `DailyLogStore.dedupe`).
    @discardableResult
    static func run(modelContext: ModelContext, resolvingRowsWithoutID: Bool = true) -> Bool {
        var changed = false
        do {
            changed = try DailyLogStore.forUser(modelContext: modelContext)
                .dedupe(resolvingRowsWithoutID: resolvingRowsWithoutID) > 0
        } catch {
            Logger.persistence.error("DailyLog dedupe after sync failed: \(error.localizedDescription, privacy: .public)")
        }
        do {
            if try HydrationService.forUser(modelContext: modelContext).reconcileRecentDays() { changed = true }
        } catch {
            Logger.persistence.error("Water reconcile after sync failed: \(error.localizedDescription, privacy: .public)")
        }
        return changed
    }
}
