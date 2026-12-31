import Foundation
import HIDBugUI
import XCTest

final class TimeZoneFormatterTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let newYork = TimeZone(identifier: "America/New_York")!

    private func makeDate(
        _ year: Int, _ month: Int, _ day: Int,
        _ hour: Int, _ minute: Int,
        timeZone: TimeZone
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = DateComponents(
            year: year, month: month, day: day,
            hour: hour, minute: minute
        )
        return calendar.date(from: components)!
    }

    func testTimeStringFormats12HourWithAMPM() {
        let midnight = makeDate(2026, 12, 31, 0, 0, timeZone: utc)
        let morning = makeDate(2026, 12, 31, 9, 5, timeZone: utc)
        let noon = makeDate(2026, 12, 31, 12, 0, timeZone: utc)
        let earlyAfternoon = makeDate(2026, 12, 31, 13, 0, timeZone: utc)
        let afternoon = makeDate(2026, 12, 31, 15, 33, timeZone: utc)
        let lateEvening = makeDate(2026, 12, 31, 23, 59, timeZone: utc)

        XCTAssertEqual(TimeZoneFormatter.timeString(for: midnight, timeZone: utc), "12:00 AM")
        XCTAssertEqual(TimeZoneFormatter.timeString(for: morning, timeZone: utc), "9:05 AM")
        XCTAssertEqual(TimeZoneFormatter.timeString(for: noon, timeZone: utc), "12:00 PM")
        XCTAssertEqual(TimeZoneFormatter.timeString(for: earlyAfternoon, timeZone: utc), "1:00 PM")
        XCTAssertEqual(TimeZoneFormatter.timeString(for: afternoon, timeZone: utc), "3:33 PM")
        XCTAssertEqual(TimeZoneFormatter.timeString(for: lateEvening, timeZone: utc), "11:59 PM")
    }

    func testTimeStringRespectsTimeZoneConversion() {
        // 2026-12-31 18:00 UTC == 1:00 PM EST (America/New_York)
        let date = makeDate(2026, 12, 31, 18, 0, timeZone: utc)

        XCTAssertEqual(TimeZoneFormatter.timeString(for: date, timeZone: utc), "6:00 PM")
        XCTAssertEqual(TimeZoneFormatter.timeString(for: date, timeZone: newYork), "1:00 PM")
    }

    func testTimeRangeStringSamePeriodCompact() {
        let morningStart = makeDate(2026, 12, 31, 9, 0, timeZone: newYork)
        let morningEnd = makeDate(2026, 12, 31, 9, 30, timeZone: newYork)
        XCTAssertEqual(
            TimeZoneFormatter.timeRangeString(from: morningStart, to: morningEnd, timeZone: newYork),
            "9:00–9:30 AM"
        )

        let afternoonStart = makeDate(2026, 12, 31, 13, 0, timeZone: newYork)
        let afternoonEnd = makeDate(2026, 12, 31, 13, 20, timeZone: newYork)
        XCTAssertEqual(
            TimeZoneFormatter.timeRangeString(from: afternoonStart, to: afternoonEnd, timeZone: newYork),
            "1:00–1:20 PM"
        )

        let noonStart = makeDate(2026, 12, 31, 12, 0, timeZone: newYork)
        let noonEnd = makeDate(2026, 12, 31, 12, 30, timeZone: newYork)
        XCTAssertEqual(
            TimeZoneFormatter.timeRangeString(from: noonStart, to: noonEnd, timeZone: newYork),
            "12:00–12:30 PM"
        )
    }

    func testTimeRangeStringSpanningAMPMIncludesBothPeriods() {
        let amToPMStart = makeDate(2026, 12, 31, 11, 45, timeZone: newYork)
        let amToPMEnd = makeDate(2026, 12, 31, 12, 15, timeZone: newYork)
        XCTAssertEqual(
            TimeZoneFormatter.timeRangeString(from: amToPMStart, to: amToPMEnd, timeZone: newYork),
            "11:45 AM–12:15 PM"
        )

        let pmToAMStart = makeDate(2026, 12, 31, 23, 30, timeZone: newYork)
        let pmToAMEnd = makeDate(2027, 1, 1, 0, 15, timeZone: newYork)
        XCTAssertEqual(
            TimeZoneFormatter.timeRangeString(from: pmToAMStart, to: pmToAMEnd, timeZone: newYork),
            "11:30 PM–12:15 AM"
        )
    }
}
