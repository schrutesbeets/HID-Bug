import Foundation
@testable import HIDBugCore
@testable import HIDBugProviders
import XCTest

final class ICSParserTests: XCTestCase {
    private let nyTZ = TimeZone(identifier: "America/New_York")!

    private func date(
        _ year: Int, _ month: Int, _ day: Int,
        _ hour: Int, _ minute: Int, _ second: Int = 0,
        tz: TimeZone? = nil
    ) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz ?? nyTZ
        return cal.date(from: DateComponents(
            year: year, month: month, day: day,
            hour: hour, minute: minute, second: second
        ))!
    }

    func testUnfoldingValarmIsolationAndMeetExtraction() throws {
        let ics = """
        BEGIN:VCALENDAR\r
        VERSION:2.0\r
        X-WR-CALNAME:alex@example.com\r
        BEGIN:VEVENT\r
        UID:evt-folded-1\r
        DTSTART;TZID=Eastern Standard Time:20260610T100000\r
        DTEND;TZID=Eastern Standard Time:20260610T103000\r
        SUMMARY:Quarterly Roadmap\r
         Sync\\, Part 1\r
        DESCRIPTION:Agenda attached.\r
        \tJoin here: https://meet.google.com/abc-defg-hij.\r
        BEGIN:VALARM\r
        ACTION:DISPLAY\r
        SUMMARY:ALARM SUMMARY SHOULD BE IGNORED\r
        DESCRIPTION:ALARM DESC SHOULD BE IGNORED\r
        END:VALARM\r
        END:VEVENT\r
        END:VCALENDAR\r
        """

        let events = try ICSParser.parse(
            ics,
            rangeStart: date(2026, 6, 10, 0, 0),
            rangeEnd: date(2026, 6, 11, 0, 0),
            defaultTimeZone: nyTZ
        )

        XCTAssertEqual(events.count, 1)
        let ev = events[0]
        XCTAssertEqual(ev.title, "Quarterly RoadmapSync, Part 1")
        XCTAssertEqual(ev.startDate, date(2026, 6, 10, 10, 0, tz: nyTZ))
        XCTAssertEqual(ev.endDate, date(2026, 6, 10, 10, 30, tz: nyTZ))
        XCTAssertEqual(ev.meetURL?.absoluteString, "https://meet.google.com/abc-defg-hij")
    }

    func testUTCAllDayCancelledAndAttendeeDeclined() throws {
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:utc-1
        DTSTART:20260610T150000Z
        DTEND:20260610T153000Z
        SUMMARY:UTC Call
        ATTENDEE;PARTSTAT=DECLINED:mailto:someone.else@example.com
        ATTENDEE;PARTSTAT=ACCEPTED:mailto:me@example.com
        END:VEVENT
        BEGIN:VEVENT
        UID:owner-declined
        DTSTART:20260610T160000Z
        DTEND:20260610T163000Z
        SUMMARY:Skipped Sync
        ATTENDEE;PARTSTAT=DECLINED:mailto:me@example.com
        END:VEVENT
        BEGIN:VEVENT
        UID:cancelled-1
        STATUS:CANCELLED
        DTSTART:20260610T170000Z
        DTEND:20260610T173000Z
        SUMMARY:Cancelled Meeting
        END:VEVENT
        BEGIN:VEVENT
        UID:allday-1
        DTSTART;VALUE=DATE:20260610
        DTEND;VALUE=DATE:20260611
        SUMMARY:Team Offsite
        END:VEVENT
        END:VCALENDAR
        """

        let events = try ICSParser.parse(
            ics,
            rangeStart: date(2026, 6, 10, 0, 0),
            rangeEnd: date(2026, 6, 11, 0, 0),
            defaultTimeZone: nyTZ,
            ownerEmail: "me@example.com"
        )

        XCTAssertEqual(events.count, 4)

        let utcEvent = events.first(where: { $0.id == "utc-1" })!
        XCTAssertEqual(utcEvent.responseStatus, .accepted, "Another guest declining must not mark the owner declined")

        let declinedEvent = events.first(where: { $0.id == "owner-declined" })!
        XCTAssertEqual(declinedEvent.responseStatus, .declined)

        let cancelled = events.first(where: { $0.id == "cancelled-1" })!
        XCTAssertTrue(cancelled.isCancelled)

        let allDay = events.first(where: { $0.id == "allday-1" })!
        XCTAssertTrue(allDay.isAllDay)
    }

    func testWeeklyRRuleExDateAndRecurrenceOverride() throws {
        // 2026-06-08 is Monday; 2026-06-10 is Wednesday; 2026-06-12 is Friday
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:standup
        DTSTART;TZID=America/New_York:20260608T090000
        DURATION:PT15M
        RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=5
        EXDATE;TZID=America/New_York:20260612T090000
        SUMMARY:Daily Standup
        X-GOOGLE-CONFERENCE:https://meet.google.com/xyz-abcd-efg
        END:VEVENT
        BEGIN:VEVENT
        UID:standup
        RECURRENCE-ID;TZID=America/New_York:20260610T090000
        DTSTART;TZID=America/New_York:20260610T093000
        DTEND;TZID=America/New_York:20260610T100000
        SUMMARY:Standup (Moved)
        END:VEVENT
        END:VCALENDAR
        """

        let events = try ICSParser.parse(
            ics,
            rangeStart: date(2026, 6, 8, 0, 0),
            rangeEnd: date(2026, 6, 20, 0, 0),
            defaultTimeZone: nyTZ
        )

        // Expected: Mon 8th, Wed 10th (moved override), (Fri 12th excluded), Mon 15th, Wed 17th
        XCTAssertEqual(events.count, 4)
        XCTAssertEqual(events[0].startDate, date(2026, 6, 8, 9, 0))
        XCTAssertEqual(events[0].meetURL?.absoluteString, "https://meet.google.com/xyz-abcd-efg")
        XCTAssertEqual(events[1].title, "Standup (Moved)")
        XCTAssertEqual(events[1].startDate, date(2026, 6, 10, 9, 30))
        XCTAssertEqual(events[2].startDate, date(2026, 6, 15, 9, 0))
        XCTAssertEqual(events[3].startDate, date(2026, 6, 17, 9, 0))
    }

    func testInvalidICSThrows() {
        XCTAssertThrowsError(
            try ICSParser.parse(
                "not a calendar",
                rangeStart: Date(),
                rangeEnd: Date().addingTimeInterval(3600),
                defaultTimeZone: nyTZ
            )
        )
    }
}
