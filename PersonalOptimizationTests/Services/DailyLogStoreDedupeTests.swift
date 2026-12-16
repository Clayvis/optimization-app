import XCTest
import SwiftData
@testable import PersonalOptimization

/// Covers the non-destructive DailyLog dedupe (decision 013, R1). The contract:
/// duplicates are merged into a canonical row and retained as neutralized,
/// superseded tombstones. Nothing is deleted, and aggregates never double-count.
@MainActor
final class DailyLogStoreDedupeTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private let jst = TimeZone(identifier: "Asia/Tokyo")!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
    }

    override func tearDown() async throws {
        container = nil
        context = nil
        try await super.tearDown()
    }

    private func calendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        return cal
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        let cal = calendar()
        return cal.startOfDay(for: cal.date(from: DateComponents(year: y, month: m, day: d))!)
    }

    func test_dedupe_mergesAndSupersedes_withoutDeleting() throws {
        let cal = calendar()
        let theDay = day(2026, 5, 4)
        let a = DailyLog(date: theDay, calendar: cal); a.waterOz = 40; a.japaneseMinutes = 20
        let b = DailyLog(date: theDay, calendar: cal); b.waterOz = 24; b.guitarMinutes = 15
        context.insert(a)
        context.insert(b)
        try context.save()

        try DailyLogStore(modelContext: context, calendar: cal).dedupe()

        let all = try context.fetch(FetchDescriptor<DailyLog>())
        XCTAssertEqual(all.count, 2, "Dedupe must not delete rows (retention).")

        let active = all.filter { $0.supersededAt == nil }
        let tombstones = all.filter { $0.supersededAt != nil }
        XCTAssertEqual(active.count, 1, "Exactly one canonical row remains active.")
        XCTAssertEqual(tombstones.count, 1, "The duplicate is retained as a superseded tombstone.")

        // Canonical carries the merged data (sum of counters, union of fields).
        let canonical = active[0]
        XCTAssertEqual(canonical.waterOz, 64, "waterOz should sum (40 + 24).")
        XCTAssertEqual(canonical.japaneseMinutes, 20)
        XCTAssertEqual(canonical.guitarMinutes, 15)

        // Tombstone is neutralized: contributes nothing.
        let tombstone = tombstones[0]
        XCTAssertEqual(tombstone.waterOz, 0)
        XCTAssertEqual(tombstone.japaneseMinutes, 0)
        XCTAssertEqual(tombstone.guitarMinutes, 0)

        // Aggregate across ALL rows (no reader-side filter) stays correct.
        let totalWater = all.reduce(0.0) { $0 + $1.waterOz }
        XCTAssertEqual(totalWater, 64, "Tombstone must not double-count.")
    }

    func test_dedupe_isIdempotent() throws {
        let cal = calendar()
        let theDay = day(2026, 5, 4)
        let a = DailyLog(date: theDay, calendar: cal); a.waterOz = 10
        let b = DailyLog(date: theDay, calendar: cal); b.waterOz = 10
        context.insert(a); context.insert(b)
        try context.save()

        let store = DailyLogStore(modelContext: context, calendar: cal)
        try store.dedupe()
        let afterFirst = try context.fetch(FetchDescriptor<DailyLog>()).filter { $0.supersededAt != nil }.count
        try store.dedupe()
        let afterSecond = try context.fetch(FetchDescriptor<DailyLog>()).filter { $0.supersededAt != nil }.count

        XCTAssertEqual(afterFirst, 1)
        XCTAssertEqual(afterSecond, 1, "Re-running dedupe must be a no-op.")
    }

    func test_upsert_returnsCanonicalNotTombstone() throws {
        let cal = calendar()
        let theDay = day(2026, 5, 4)
        let a = DailyLog(date: theDay, calendar: cal); a.waterOz = 30
        let b = DailyLog(date: theDay, calendar: cal); b.waterOz = 12
        context.insert(a); context.insert(b)
        try context.save()

        let store = DailyLogStore(modelContext: context, calendar: cal)
        try store.dedupe()

        let row = store.upsert(for: theDay)
        XCTAssertNil(row.supersededAt, "upsert must return the canonical row, never a tombstone.")
        XCTAssertEqual(row.waterOz, 42)
    }

    // MARK: - Two devices

    /// Rows from before row IDs (or a JSON restore) have none. Each device
    /// fetches its own row first, so if the watch also merged such a day it
    /// would keep a different row than the phone and both could end up
    /// superseded after sync. The watch leaves the day to the phone.
    func test_watchLeavesDaysWithoutRowIDsToThePhone() throws {
        let cal = calendar()
        let theDay = day(2026, 5, 4)
        for phoneFirst in [true, false] {
            let container = try InMemoryContainer.make()
            let context = container.mainContext
            let phone = DailyLog(date: theDay, calendar: cal); phone.japaneseMinutes = 20
            let watch = DailyLog(date: theDay, calendar: cal); watch.guitarMinutes = 15
            for row in phoneFirst ? [phone, watch] : [watch, phone] { context.insert(row) }
            try context.save()

            XCTAssertEqual(try DailyLogStore(modelContext: context, calendar: cal).dedupe(resolvingRowsWithoutID: false), 0)
            let all = try context.fetch(FetchDescriptor<DailyLog>())
            XCTAssertEqual(all.filter { $0.supersededAt == nil }.count, 2, "The watch supersedes neither row")
            XCTAssertEqual(all.reduce(0) { $0 + $1.japaneseMinutes }, 20)
            XCTAssertEqual(all.reduce(0) { $0 + $1.guitarMinutes }, 15)

            XCTAssertEqual(try DailyLogStore(modelContext: context, calendar: cal).dedupe(), 1, "The phone merges the day")
        }
    }

    /// A day where one row has a row ID sorts the same on every device, so
    /// the watch merges it, whatever order it fetched the rows in.
    func test_watchMergesADayWhoseCanonicalRowHasAnID() throws {
        let cal = calendar()
        let theDay = day(2026, 5, 4)
        for stampedFirst in [true, false] {
            let container = try InMemoryContainer.make()
            let context = container.mainContext
            let legacy = DailyLog(date: theDay, calendar: cal); legacy.japaneseMinutes = 20
            let stamped = DailyLog(date: theDay, calendar: cal); stamped.guitarMinutes = 15
            stamped.setMetadata(DailyLogStore.rowIDKey, value: "row-1")
            for row in stampedFirst ? [stamped, legacy] : [legacy, stamped] { context.insert(row) }
            try context.save()

            XCTAssertEqual(try DailyLogStore(modelContext: context, calendar: cal).dedupe(resolvingRowsWithoutID: false), 1)
            let live = try context.fetch(FetchDescriptor<DailyLog>()).filter { $0.supersededAt == nil }
            XCTAssertEqual(live.count, 1)
            XCTAssertEqual(live.first?.metadata(DailyLogStore.rowIDKey, as: String.self), "row-1")
            XCTAssertEqual(live.first?.japaneseMinutes, 20)
            XCTAssertEqual(live.first?.guitarMinutes, 15)
        }
    }

    // MARK: - Metadata

    /// The user's Rest day choice lives in the row's metadata. When that row
    /// loses the dedupe, the choice moves to the kept row instead of being
    /// cleared with the tombstone. Nothing else in the losing row's metadata
    /// moves: the kept row keeps its own keys, values and Health sync time.
    func test_dedupe_keepsTheLosingRowsRestDay() throws {
        let cal = calendar()
        let theDay = day(2026, 5, 4)
        let kept = DailyLog(date: theDay, calendar: cal)
        kept.setMetadata(DailyLogStore.rowIDKey, value: "A-watch")
        kept.setMetadata("activitySyncedAt", value: Date(timeIntervalSince1970: 1_000))
        kept.setMetadata("other.key", value: "kept row")
        let lost = DailyLog(date: theDay, calendar: cal)
        lost.setMetadata(DailyLogStore.rowIDKey, value: "B-phone")
        lost.setMetadata(DailyLogStore.restDayKey, value: true)
        lost.setMetadata("activitySyncedAt", value: Date(timeIntervalSince1970: 2_000))
        lost.setMetadata("other.key", value: "lost row")
        lost.setMetadata("only.on.lost", value: 3)
        context.insert(lost)
        context.insert(kept)
        try context.save()

        try DailyLogStore(modelContext: context, calendar: cal).dedupe()

        let all = try context.fetch(FetchDescriptor<DailyLog>())
        let live = try XCTUnwrap(all.first { $0.supersededAt == nil })
        XCTAssertEqual(live.metadata(DailyLogStore.rowIDKey, as: String.self), "A-watch", "The kept row keeps its own ID")
        XCTAssertEqual(live.metadata(DailyLogStore.restDayKey, as: Bool.self), true)
        XCTAssertEqual(live.metadata("activitySyncedAt", as: Date.self), Date(timeIntervalSince1970: 1_000),
                       "The sync label is not merged; the next Health refresh writes it on the kept row")
        XCTAssertEqual(live.metadata("other.key", as: String.self), "kept row", "The kept row's own values win")
        XCTAssertNil(live.metadata("only.on.lost", as: Int.self), "Only the Rest day moves")
        XCTAssertNil(all.first { $0.supersededAt != nil }?.metadataBlob, "The tombstone is still neutralized")
    }

    /// The phone stamps `activitySyncedAt` on its row at every Health
    /// refresh; a fresh watch row holds only its row ID. When the watch's row
    /// wins, neither device's dedupe rewrites its metadata, so a delayed
    /// export of the watch's dedupe can never carry an old copy of the blob
    /// over a Rest day the user sets on the phone in the meantime.
    func test_dedupe_leavesTheKeptRowsMetadataAloneWithoutARestDay() throws {
        let cal = calendar()
        let theDay = day(2026, 5, 4)
        for resolvingRowsWithoutID in [false, true] {
            let container = try InMemoryContainer.make()
            let context = container.mainContext
            let watch = DailyLog(date: theDay, calendar: cal)
            watch.setMetadata(DailyLogStore.rowIDKey, value: "3F0C-watch")
            let phone = DailyLog(date: theDay, calendar: cal)
            phone.setMetadata(DailyLogStore.rowIDKey, value: "C91A-phone")
            phone.setMetadata("activitySyncedAt", value: Date(timeIntervalSince1970: 2_000))
            context.insert(phone)
            context.insert(watch)
            try context.save()
            let blobBefore = try XCTUnwrap(watch.metadataBlob)

            XCTAssertEqual(try DailyLogStore(modelContext: context, calendar: cal)
                .dedupe(resolvingRowsWithoutID: resolvingRowsWithoutID), 1)

            XCTAssertNil(watch.supersededAt, "The smaller row ID is kept on every device")
            XCTAssertNotNil(phone.supersededAt)
            XCTAssertEqual(watch.metadataBlob, blobBefore,
                           "resolvingRowsWithoutID \(resolvingRowsWithoutID): the kept row's metadata is not rewritten")
            XCTAssertNil(watch.metadata("activitySyncedAt", as: Date.self))
        }
    }

    /// A Rest day turned off on the kept row is the user's choice too: an
    /// older "on" from the losing row does not turn it back on.
    func test_dedupe_keepsAnExplicitRestDayOffOnTheKeptRow() throws {
        let cal = calendar()
        let theDay = day(2026, 5, 4)
        let kept = DailyLog(date: theDay, calendar: cal)
        kept.setMetadata(DailyLogStore.rowIDKey, value: "A-watch")
        kept.setMetadata(DailyLogStore.restDayKey, value: false)
        let lost = DailyLog(date: theDay, calendar: cal)
        lost.setMetadata(DailyLogStore.rowIDKey, value: "B-phone")
        lost.setMetadata(DailyLogStore.restDayKey, value: true)
        context.insert(lost)
        context.insert(kept)
        try context.save()
        let blobBefore = try XCTUnwrap(kept.metadataBlob)

        try DailyLogStore(modelContext: context, calendar: cal).dedupe(resolvingRowsWithoutID: false)

        XCTAssertNil(kept.supersededAt)
        XCTAssertEqual(kept.metadata(DailyLogStore.restDayKey, as: Bool.self), false)
        XCTAssertEqual(kept.metadataBlob, blobBefore)
    }

    /// "Train today" on a gate rest day moves to the kept row like a Rest
    /// day, unless the kept row rests the day.
    func test_dedupe_keepsTheLosingRowsTrainTodayChoice() throws {
        let cal = calendar()
        let theDay = day(2026, 5, 4)
        for keptRests in [false, true] {
            let container = try InMemoryContainer.make()
            let context = container.mainContext
            let kept = DailyLog(date: theDay, calendar: cal)
            kept.setMetadata(DailyLogStore.rowIDKey, value: "A-watch")
            if keptRests { kept.setMetadata(DailyLogStore.restDayKey, value: true) }
            let lost = DailyLog(date: theDay, calendar: cal)
            lost.setMetadata(DailyLogStore.rowIDKey, value: "B-phone")
            lost.setMetadata(DailyLogStore.trainAnywayKey, value: true)
            context.insert(lost)
            context.insert(kept)
            try context.save()

            try DailyLogStore(modelContext: context, calendar: cal).dedupe(resolvingRowsWithoutID: false)

            XCTAssertNil(kept.supersededAt)
            XCTAssertEqual(kept.metadata(DailyLogStore.trainAnywayKey, as: Bool.self), keptRests ? nil : true,
                           "keptRests \(keptRests)")
        }
    }
}
