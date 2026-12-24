import XCTest
@testable import AIScout

/// ru-RU formatters used by the UI.
final class FormattingTests: XCTestCase {
    func testMoneyUsesRussianLocaleWithEuro() {
        let text = Fmt.money(12.5)
        XCTAssertTrue(text.contains("12"), "unexpected: \(text)")
        XCTAssertTrue(text.contains("€"), "unexpected: \(text)")
    }

    func testMoneyAcceptsOtherCurrency() {
        let text = Fmt.money(50, currency: "USD")
        XCTAssertTrue(text.contains("50"), "unexpected: \(text)")
    }

    func testMoneyHandlesZeroAndNegative() {
        XCTAssertFalse(Fmt.money(0).isEmpty)
        XCTAssertFalse(Fmt.money(-3.25).isEmpty)
    }

    func testPercentFormatting() {
        XCTAssertEqual(Fmt.percent(100), "100%")
        XCTAssertEqual(Fmt.percent(99.4), "99%")
        XCTAssertEqual(Fmt.percent(0), "0%")
        XCTAssertEqual(Fmt.percent(240.7), "241%")
    }
}
