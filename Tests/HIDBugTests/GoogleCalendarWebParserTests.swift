import Foundation
import HIDBugCore
import HIDBugProviders
import XCTest

final class GoogleCalendarWebParserTests: XCTestCase {
    private let nyTZ = TimeZone(identifier: "America/New_York")!

    private func makeDate(year: Int, month: Int, day: Int, hour: Int = 9, minute: Int = 0, timeZone: TimeZone? = nil) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone ?? nyTZ
        var comps = DateComponents()
        comps.calendar = cal
        comps.timeZone = cal.timeZone
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return cal.date(from: comps)!
    }

    func testStandardScreenReaderLabelsAndImplicitMeridiems() {
        let ref = makeDate(year: 2026, month: 12, day: 31, hour: 10, minute: 0)
        let items: [ScrapedWebCalendarItem] = [
            ScrapedWebCalendarItem(
                id: "evt-1",
                srText: "9am to 9:30am, Daily Standup, Calendar: Work, Accepted, No location, December 31, 2026"
            ),
            ScrapedWebCalendarItem(
                id: "evt-2",
                srText: "10:30 to 11:15am, Design Review, Calendar: Work, Location: Room 4B, December 31, 2026"
            ),
            ScrapedWebCalendarItem(
                id: "evt-3",
                srText: "11:30 to 12:30pm, Lunch & Learn, Calendar: Work, December 31, 2026"
            ),
            ScrapedWebCalendarItem(
                id: "evt-4",
                srText: "2 – 3pm, Eng Sync, December 31, 2026"
            ),
            ScrapedWebCalendarItem(
                id: "evt-5",
                srText: "14:00 to 15:00, Architecture Deep Dive, December 31, 2026"
            )
        ]

        let events = GoogleCalendarWebParser.parse(items: items, referenceDate: ref, timeZone: nyTZ)
        XCTAssertEqual(events.count, 5)

        XCTAssertEqual(events[0].title, "Daily Standup")
        XCTAssertEqual(events[0].startDate, makeDate(year: 2026, month: 12, day: 31, hour: 9, minute: 0))
        XCTAssertEqual(events[0].endDate, makeDate(year: 2026, month: 12, day: 31, hour: 9, minute: 30))

        XCTAssertEqual(events[1].title, "Design Review")
        XCTAssertEqual(events[1].startDate, makeDate(year: 2026, month: 12, day: 31, hour: 10, minute: 30))
        XCTAssertEqual(events[1].endDate, makeDate(year: 2026, month: 12, day: 31, hour: 11, minute: 15))
        XCTAssertEqual(events[1].location, "Room 4B")

        // Critical noon crossover: "11:30 to 12:30pm" must become 11:30 AM – 12:30 PM
        XCTAssertEqual(events[2].title, "Lunch & Learn")
        XCTAssertEqual(events[2].startDate, makeDate(year: 2026, month: 12, day: 31, hour: 11, minute: 30))
        XCTAssertEqual(events[2].endDate, makeDate(year: 2026, month: 12, day: 31, hour: 12, minute: 30))

        XCTAssertEqual(events[3].title, "Architecture Deep Dive")
        XCTAssertEqual(events[3].startDate, makeDate(year: 2026, month: 12, day: 31, hour: 14, minute: 0))
        XCTAssertEqual(events[3].endDate, makeDate(year: 2026, month: 12, day: 31, hour: 15, minute: 0))

        XCTAssertEqual(events[4].title, "Eng Sync")
        XCTAssertEqual(events[4].startDate, makeDate(year: 2026, month: 12, day: 31, hour: 14, minute: 0))
        XCTAssertEqual(events[4].endDate, makeDate(year: 2026, month: 12, day: 31, hour: 15, minute: 0))
    }

    func testEventTypesAndResponseStatuses() {
        let ref = makeDate(year: 2026, month: 12, day: 31, hour: 10, minute: 0)
        let items: [ScrapedWebCalendarItem] = [
            ScrapedWebCalendarItem(
                srText: "All day, Company Holiday, December 31, 2026",
                isAllDayArea: true
            ),
            ScrapedWebCalendarItem(
                srText: "9am to 12pm, Out of office, December 31, 2026"
            ),
            ScrapedWebCalendarItem(
                srText: "All day, Working location: Home, December 31, 2026"
            ),
            ScrapedWebCalendarItem(
                srText: "1pm to 2pm, Focus time, December 31, 2026"
            ),
            ScrapedWebCalendarItem(
                srText: "2pm to 2:30pm, Optional Sync, Declined, December 31, 2026"
            ),
            ScrapedWebCalendarItem(
                srText: "3pm to 3:30pm, Crossed Out Meeting, December 31, 2026",
                isStrikethrough: true
            ),
            ScrapedWebCalendarItem(
                srText: "4pm to 4:30pm, Roadmap Check-in, Maybe, December 31, 2026"
            ),
            ScrapedWebCalendarItem(
                srText: "5pm to 5:30pm, Sprint Retro, Needs RSVP, December 31, 2026"
            )
        ]

        let events = GoogleCalendarWebParser.parse(items: items, referenceDate: ref, timeZone: nyTZ)
        XCTAssertEqual(events.count, 8)

        let byTitle = Dictionary(uniqueKeysWithValues: events.map { ($0.title, $0) })

        XCTAssertEqual(byTitle["Company Holiday"]?.isAllDay, true)
        XCTAssertEqual(byTitle["Out of office"]?.eventType, .outOfOffice)
        XCTAssertEqual(byTitle["Working location"]?.eventType, .workingLocation)
        XCTAssertEqual(byTitle["Focus time"]?.eventType, .focusTime)
        XCTAssertEqual(byTitle["Optional Sync"]?.responseStatus, .declined)
        XCTAssertEqual(byTitle["Crossed Out Meeting"]?.responseStatus, .declined)
        XCTAssertEqual(byTitle["Roadmap Check-in"]?.responseStatus, .tentative)
        XCTAssertEqual(byTitle["Sprint Retro"]?.responseStatus, .needsAction)
    }

    func testMeetLinkExtractionFromCapturedLinksAndLocation() {
        let ref = makeDate(year: 2026, month: 12, day: 31, hour: 10, minute: 0)
        let items: [ScrapedWebCalendarItem] = [
            ScrapedWebCalendarItem(
                srText: "9am to 9:30am, Standup, December 31, 2026",
                capturedMeetURL: "https://meet.google.com/abc-defg-hij"
            ),
            ScrapedWebCalendarItem(
                srText: "10am to 10:30am, Pairing, December 31, 2026",
                links: ["https://meet.google.com/lookup/team-pairing-123"]
            ),
            ScrapedWebCalendarItem(
                srText: "11am to 11:30am, Vendor Call, Location: https://meet.google.com/xyz-uvwx-rst, December 31, 2026"
            )
        ]

        let events = GoogleCalendarWebParser.parse(items: items, referenceDate: ref, timeZone: nyTZ)
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(events[0].meetURL?.absoluteString, "https://meet.google.com/abc-defg-hij")
        XCTAssertEqual(events[1].meetURL?.absoluteString, "https://meet.google.com/lookup/team-pairing-123")
        XCTAssertEqual(events[2].meetURL?.absoluteString, "https://meet.google.com/xyz-uvwx-rst")
    }

    func testExplicitDateFiltering() {
        let ref = makeDate(year: 2026, month: 12, day: 31, hour: 10, minute: 0)
        let items: [ScrapedWebCalendarItem] = [
            ScrapedWebCalendarItem(
                srText: "9am to 9:30am, Today Event, December 31, 2026"
            ),
            ScrapedWebCalendarItem(
                srText: "9am to 9:30am, Tomorrow Event, January 1, 2027"
            ),
            ScrapedWebCalendarItem(
                srText: "10am to 10:30am, ISO Today, 2026-12-31"
            ),
            ScrapedWebCalendarItem(
                srText: "10am to 10:30am, ISO Yesterday, 2026-12-30"
            )
        ]

        let events = GoogleCalendarWebParser.parse(items: items, referenceDate: ref, timeZone: nyTZ)
        XCTAssertEqual(events.map(\.title), ["Today Event", "ISO Today"])
    }

    func testInnerTextFallbackTitlesWithCommasAndDeduplication() {
        let ref = makeDate(year: 2026, month: 12, day: 31, hour: 10, minute: 0)
        let items: [ScrapedWebCalendarItem] = [
            ScrapedWebCalendarItem(
                text: "1:00 – 1:45pm\nFallback Sync"
            ),
            ScrapedWebCalendarItem(
                srText: "2pm to 3pm, Q1 Planning, Eng, Product, Calendar: Work, December 31, 2026"
            ),
            ScrapedWebCalendarItem(
                srText: "2pm to 3pm, Q1 Planning, Eng, Product, Calendar: Work, December 31, 2026",
                capturedMeetURL: "https://meet.google.com/qwe-rtyu-iop"
            )
        ]

        let events = GoogleCalendarWebParser.parse(items: items, referenceDate: ref, timeZone: nyTZ)
        XCTAssertEqual(events.count, 2)

        XCTAssertEqual(events[0].title, "Fallback Sync")
        XCTAssertEqual(events[0].startDate, makeDate(year: 2026, month: 12, day: 31, hour: 13, minute: 0))
        XCTAssertEqual(events[0].endDate, makeDate(year: 2026, month: 12, day: 31, hour: 13, minute: 45))

        XCTAssertEqual(events[1].title, "Q1 Planning, Eng, Product")
        XCTAssertEqual(events[1].meetURL?.absoluteString, "https://meet.google.com/qwe-rtyu-iop")
    }
}
