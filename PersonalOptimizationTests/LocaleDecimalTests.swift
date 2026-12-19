import XCTest
@testable import PersonalOptimization

/// Number entry that follows the device's decimal separator: lab values and
/// the app's number fields read "5,2" on a decimal-comma device and "5.2"
/// everywhere. `Double(_:)` alone dropped decimal-comma values silently.
@MainActor
final class LocaleDecimalTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let de = Locale(identifier: "de_DE")

    func test_parse_decimalPointLocale() {
        XCTAssertEqual(LocaleDecimal.parse("5.2", locale: us), 5.2)
        XCTAssertEqual(LocaleDecimal.parse(" 14 ", locale: us), 14)
        XCTAssertEqual(LocaleDecimal.parse("-0.5", locale: us), -0.5)
        // A comma typed as a decimal point still reads as one.
        XCTAssertEqual(LocaleDecimal.parse("5,2", locale: us), 5.2)
        // A comma before three digits, or beside a point, groups thousands.
        XCTAssertEqual(LocaleDecimal.parse("6,500", locale: us), 6500)
        XCTAssertEqual(LocaleDecimal.parse("1,234.5", locale: us), 1234.5)
    }

    func test_parse_decimalCommaLocale() {
        XCTAssertEqual(LocaleDecimal.parse("5,2", locale: de), 5.2)
        XCTAssertEqual(LocaleDecimal.parse("5.2", locale: de), 5.2, "A point is accepted too")
        XCTAssertEqual(LocaleDecimal.parse("1.234,5", locale: de), 1234.5)
        XCTAssertEqual(LocaleDecimal.parse("1.234.567", locale: de), 1_234_567)
        XCTAssertEqual(LocaleDecimal.parse("0,425", locale: de), 0.425)
    }

    func test_parse_rejectsWhatIsNotANumber() {
        XCTAssertNil(LocaleDecimal.parse("", locale: us))
        XCTAssertNil(LocaleDecimal.parse("   ", locale: us))
        XCTAssertNil(LocaleDecimal.parse("abc", locale: us))
        XCTAssertNil(LocaleDecimal.parse(".", locale: us))
        XCTAssertNil(LocaleDecimal.parse("1,2,3", locale: de))
        XCTAssertNil(LocaleDecimal.parse("nan", locale: us))
        XCTAssertNil(LocaleDecimal.parse("inf", locale: us))
    }

    func test_format_usesTheLocaleSeparatorAndReadsBack() {
        XCTAssertEqual(LocaleDecimal.format(5.2, locale: de), "5,2")
        XCTAssertEqual(LocaleDecimal.format(5.2, locale: us), "5.2")
        XCTAssertEqual(LocaleDecimal.format(200, locale: us), "200")
        XCTAssertEqual(LocaleDecimal.format(1234.5, locale: de), "1234,5", "No grouping, so it parses back")
        XCTAssertEqual(LocaleDecimal.format(nil, locale: us), "")
        for value in [0.425, 88.2, 1234.5, 14] {
            XCTAssertEqual(LocaleDecimal.parse(LocaleDecimal.format(value, locale: de), locale: de), value)
            XCTAssertEqual(LocaleDecimal.parse(LocaleDecimal.format(value, locale: us), locale: us), value)
        }
    }

    func test_format_roundsToTheFractionDigitsAsked() {
        XCTAssertEqual(LocaleDecimal.format(1899.6, maxFractionDigits: 0, locale: us), "1900")
    }

    func test_labEditor_readsADecimalComma() {
        XCTAssertEqual(LabDrawEditorView.parseValue("4,6", locale: de), 4.6)
        XCTAssertEqual(LabDrawEditorView.parseValue("4.6", locale: de), 4.6)
        XCTAssertEqual(LabDrawEditorView.parseValue("4.6", locale: us), 4.6)
        XCTAssertNil(LabDrawEditorView.parseValue("high", locale: us))
    }
}
