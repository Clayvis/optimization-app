import Foundation
import SwiftData
import os

enum LabDrawStoreError: LocalizedError {
    case invalidDate(String)

    var errorDescription: String? {
        switch self {
        case .invalidDate(let raw): return "Unrecognized lab date \(raw)"
        }
    }
}

/// Insert/merge path for `LabDraw` rows. Lab results are calendar-dated, so
/// the day key is UTC midnight of the draw's calendar date; uniqueness per day is
/// enforced here (fetch-or-merge) rather than with a store constraint, which
/// the CloudKit mirror does not allow.
///
/// Retention: merging only ever ADDS or UPDATES marker values on the existing
/// row. Removing a row is an explicit user action in the editor UI only.
@MainActor
enum LabDrawStore {

    private static let utc = TimeZone(identifier: "UTC") ?? .gmt

    private static func gregorian(_ timeZone: TimeZone) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal
    }

    /// The day key: UTC midnight of the calendar day `date` falls on in
    /// `timeZone` (the device zone by default, the one the editor's
    /// DatePicker uses). Before 2026-12-17 this took the UTC start of day of
    /// the instant itself, so a draw entered 00:00 to 08:59 JST was keyed to
    /// the previous day. Rows saved that way keep their stored key.
    /// Gregorian on purpose: the device calendar may be Japanese (era years).
    static func dayKey(_ date: Date, in timeZone: TimeZone = .current) -> Date {
        let parts = gregorian(timeZone).dateComponents([.year, .month, .day], from: date)
        let utcCalendar = gregorian(utc)
        return utcCalendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day))
            ?? utcCalendar.startOfDay(for: date)
    }

    /// Local midnight in `timeZone` of the calendar day a day key (UTC
    /// midnight) names. Use it to put a stored or parsed day key into a
    /// DatePicker, so the picker shows the same day and `dayKey` maps it back.
    static func localDate(forDayKey key: Date, in timeZone: TimeZone = .current) -> Date {
        let parts = gregorian(utc).dateComponents([.year, .month, .day], from: key)
        return gregorian(timeZone).date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)) ?? key
    }

    /// Display style for a day key: the stored calendar day, read in UTC so
    /// a zone behind UTC does not show the day before.
    static let dayFormat: Date.FormatStyle = Date.FormatStyle(timeZone: utc).day().month().year()

    /// All draws, newest first.
    static func allDraws(modelContext: ModelContext) -> [LabDraw] {
        let descriptor = FetchDescriptor<LabDraw>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        return modelContext.fetchOrEmpty(descriptor)
    }

    /// The most recent draw, if any.
    static func latest(modelContext: ModelContext) -> LabDraw? {
        var descriptor = FetchDescriptor<LabDraw>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        return modelContext.fetchOrEmpty(descriptor).first
    }

    /// Upsert a draw for the calendar day `date` falls on in `timeZone`. When a row for that day exists, new
    /// values overwrite matching keys and add the rest; notes/source are
    /// updated when non-empty. Computed markers (HOMA-IR) are auto-filled,
    /// mirroring the reference save path.
    /// - Throws: rethrows the context save failure.
    @discardableResult
    static func upsert(
        date: Date,
        values: [String: Double],
        notes: String? = nil,
        sourcePdfFilename: String? = nil,
        timeZone: TimeZone = .current,
        modelContext: ModelContext
    ) throws -> LabDraw {
        let day = dayKey(date, in: timeZone)
        let merged = BiomarkerInsights.withComputedValues(values)

        let existing = modelContext.fetchOrEmpty(
            FetchDescriptor<LabDraw>(predicate: #Predicate<LabDraw> { $0.date == day })
        ).first

        if let existing {
            for (k, v) in merged { existing.values[k] = v }
            // Recompute HOMA-IR over the merged row (a new insulin value may
            // pair with a previously stored glucose).
            existing.values = BiomarkerInsights.withComputedValues(existing.values)
            if let notes, !notes.isEmpty { existing.notes = notes }
            if let sourcePdfFilename { existing.sourcePdfFilename = sourcePdfFilename }
            try modelContext.save()
            Logger.parser.info("LabDraw merged for \(day, privacy: .public): now \(existing.values.count, privacy: .public) markers")
            return existing
        }

        let draw = LabDraw(date: day, values: merged)
        if let notes, !notes.isEmpty { draw.notes = notes }
        draw.sourcePdfFilename = sourcePdfFilename
        modelContext.insert(draw)
        try modelContext.save()
        Logger.parser.info("LabDraw created for \(day, privacy: .public) with \(merged.count, privacy: .public) markers")
        return draw
    }

    // MARK: - Reference-format JSON import

    /// One draw row in the reference export format
    /// (`{"id", "date": "YYYY-MM-DD", "notes", "values": {marker: number}}`).
    struct ReferenceLab: Codable {
        let date: String
        let notes: String?
        let values: [String: Double]
    }

    /// Top-level reference export (`sample_lab_dod.json` shape).
    struct ReferenceExport: Codable {
        let labs: [ReferenceLab]
    }

    /// Import draws from a reference-format JSON export. Upserts by day, so
    /// re-importing the same file is idempotent.
    /// - Returns: the number of draws imported.
    /// - Throws: decode failures, `LabDrawStoreError.invalidDate`, save errors.
    @discardableResult
    static func importReferenceJSON(_ data: Data, modelContext: ModelContext) throws -> Int {
        let export = try JSONDecoder().decode(ReferenceExport.self, from: data)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"

        for lab in export.labs {
            guard let date = formatter.date(from: lab.date) else {
                throw LabDrawStoreError.invalidDate(lab.date)
            }
            // The parsed date is already UTC midnight of the file's day.
            try upsert(date: date, values: lab.values, notes: lab.notes, timeZone: utc, modelContext: modelContext)
        }
        return export.labs.count
    }
}
