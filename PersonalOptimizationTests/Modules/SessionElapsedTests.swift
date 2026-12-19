import XCTest
@testable import PersonalOptimization

/// Session screens: the duration saved for a session resumed on a later day
/// (capped), how its start reads in the In progress banner, and typed
/// numbers read from the set and distance fields.
final class SessionElapsedTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        return cal
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    // MARK: - Duration

    func test_minutes_sameDay_isTheElapsedTime() {
        XCTAssertEqual(SessionElapsed.minutes(from: date(19, 9, 0), to: date(19, 14, 30), calendar: calendar), 330,
                       "A long session on one day is not capped")
        XCTAssertEqual(SessionElapsed.minutes(from: date(19, 9, 0), to: date(19, 9, 0), calendar: calendar), 1,
                       "At least one minute")
    }

    func test_minutes_earlierDay_isCapped() {
        XCTAssertEqual(SessionElapsed.minutes(from: date(18, 18, 5), to: date(19, 9, 0), calendar: calendar),
                       SessionElapsed.staleCapMinutes)
        XCTAssertEqual(SessionElapsed.minutes(from: date(18, 23, 30), to: date(19, 0, 30), calendar: calendar), 60,
                       "A session past midnight under the cap keeps its real length")
    }

    func test_end_earlierDay_isStartPlusTheCap() {
        let start = date(18, 18, 5)
        XCTAssertEqual(SessionElapsed.end(from: start, to: date(19, 9, 0), calendar: calendar),
                       start.addingTimeInterval(TimeInterval(SessionElapsed.staleCapMinutes * 60)))
        let now = date(19, 0, 30)
        XCTAssertEqual(SessionElapsed.end(from: date(18, 23, 30), to: now, calendar: calendar), now)
        let sameDay = date(19, 20, 0)
        XCTAssertEqual(SessionElapsed.end(from: date(19, 9, 0), to: sameDay, calendar: calendar), sameDay)
    }

    // MARK: - Banner label

    func test_startedLabel_namesTheDayWhenNotToday() {
        let now = date(19, 9, 0)
        XCTAssertEqual(SessionElapsed.startedLabel(date(19, 7, 45), now: now, calendar: calendar), "started 07:45")
        XCTAssertEqual(SessionElapsed.startedLabel(date(18, 18, 5), now: now, calendar: calendar),
                       "started yesterday 18:05")
        let older = SessionElapsed.startedLabel(date(15, 18, 5), now: now, calendar: calendar)
        XCTAssertTrue(older.hasPrefix("started "))
        XCTAssertTrue(older.hasSuffix(", 18:05"), older)
        XCTAssertFalse(older.contains("yesterday"))
    }

    // MARK: - Typed numbers

    func test_typedNumber_readsTheLocalesDecimalAndAPlainPoint() {
        let comma = Locale(identifier: "de_DE")
        let point = Locale(identifier: "en_US")
        XCTAssertEqual(TypedNumber.decimal("102,5", locale: comma), 102.5)
        XCTAssertEqual(TypedNumber.decimal("102.5", locale: point), 102.5)
        XCTAssertEqual(TypedNumber.decimal(" 40 ", locale: point), 40)
        XCTAssertNil(TypedNumber.decimal("", locale: point))
        XCTAssertNil(TypedNumber.decimal("abc", locale: point))
    }

    func test_typedNumber_wholeRejectsFractions() {
        let point = Locale(identifier: "en_US")
        XCTAssertEqual(TypedNumber.whole("8", locale: point), 8)
        XCTAssertNil(TypedNumber.whole("8.5", locale: point))
        XCTAssertNil(TypedNumber.whole("", locale: point))
    }

    func test_typedNumber_textRoundTrips() {
        let point = Locale(identifier: "en_US")
        XCTAssertEqual(TypedNumber.text(40, locale: point), "40")
        XCTAssertEqual(TypedNumber.text(102.5, locale: point), "102.5")
        XCTAssertEqual(TypedNumber.text(1500, locale: point), "1500", "No grouping in an editable field")
        XCTAssertEqual(TypedNumber.decimal(TypedNumber.text(2.25, locale: point), locale: point), 2.25)
    }
}
