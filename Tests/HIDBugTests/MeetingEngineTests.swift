import Foundation
@testable import HIDBugCore
import XCTest

final class MeetingEngineTests: XCTestCase {
    private let nyTZ = TimeZone(identifier: "America/New_York")!
    private let tokyoTZ = TimeZone(identifier: "Asia/Tokyo")!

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

    private func event(
        _ id: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        isCancelled: Bool = false,
        response: AttendeeResponseStatus = .accepted,
        type: CalendarEventType = .standard
    ) -> CalendarEvent {
        CalendarEvent(
            id: id,
            title: "Meeting \(id)",
            startDate: start,
            endDate: end,
            isAllDay: isAllDay,
            isCancelled: isCancelled,
            responseStatus: response,
            eventType: type
        )
    }

    func testFilteringRulesDefaultsAndToggles() {
        let now = date(2026, 6, 10, 10, 0)
        let events = [
            event("ok", start: date(2026, 6, 10, 10, 0), end: date(2026, 6, 10, 10, 30)),
            event("cancelled", start: date(2026, 6, 10, 11, 0), end: date(2026, 6, 10, 11, 30), isCancelled: true),
            event("declined", start: date(2026, 6, 10, 12, 0), end: date(2026, 6, 10, 12, 30), response: .declined),
            event("allday", start: date(2026, 6, 10, 0, 0), end: date(2026, 6, 11, 0, 0), isAllDay: true),
            event("ooo", start: date(2026, 6, 10, 13, 0), end: date(2026, 6, 10, 14, 0), type: .outOfOffice),
            event("wloc", start: date(2026, 6, 10, 14, 0), end: date(2026, 6, 10, 15, 0), type: .workingLocation)
        ]

        let defaultSnapshot = MeetingEngine.evaluate(
            events: events,
            now: now,
            timeZone: nyTZ,
            rules: MeetingRules()
        )
        XCTAssertEqual(defaultSnapshot.totalCount, 1)
        XCTAssertEqual(defaultSnapshot.countedMeetings.map(\.id), ["ok"])

        // When optional filters are turned off, cancelled is still excluded
        let permissive = MeetingRules(
            excludeDeclined: false,
            excludeAllDay: false,
            excludeOutOfOffice: false,
            excludeWorkingLocation: false
        )
        let permissiveSnapshot = MeetingEngine.evaluate(
            events: events,
            now: now,
            timeZone: nyTZ,
            rules: permissive
        )
        XCTAssertEqual(permissiveSnapshot.totalCount, 5)
        XCTAssertFalse(permissiveSnapshot.countedMeetings.contains(where: { $0.id == "cancelled" }))
    }

    func testOverlappingMeetingsAndMergedBusyBlocks() {
        let events = [
            // Nested shorter meeting inside a longer meeting — must NOT produce a break after `short`
            event("long", start: date(2026, 6, 10, 10, 0), end: date(2026, 6, 10, 11, 0)),
            event("short", start: date(2026, 6, 10, 10, 0), end: date(2026, 6, 10, 10, 15)),
            // Touching back-to-back meeting — must NOT be flagged as overlap
            event("back2back", start: date(2026, 6, 10, 11, 0), end: date(2026, 6, 10, 11, 30)),
            event("afterBreak", start: date(2026, 6, 10, 12, 0), end: date(2026, 6, 10, 12, 30))
        ]

        let duringOverlap = date(2026, 6, 10, 10, 5)
        let snap = MeetingEngine.evaluate(events: events, now: duringOverlap, timeZone: nyTZ, rules: MeetingRules())

        guard case .overlap(let active, let remaining) = snap.state else {
            return XCTFail("Expected .overlap state, got \(snap.state)")
        }
        XCTAssertEqual(active.count, 2)
        XCTAssertEqual(remaining, 10 * 60, accuracy: 0.1)

        let rows = snap.agendaItems.compactMap { item -> MeetingRow? in
            if case .meeting(let row) = item { return row }
            return nil
        }
        XCTAssertTrue(rows[0].hasOverlap)
        XCTAssertTrue(rows[1].hasOverlap)
        XCTAssertFalse(rows[2].hasOverlap, "Back-to-back touching meeting should not overlap")
        XCTAssertFalse(rows[3].hasOverlap)

        // Only 1 break slot should exist: 11:30–12:00 (30m)
        let breaks = snap.agendaItems.compactMap { item -> BreakSlot? in
            if case .breakSlot(let slot) = item { return slot }
            return nil
        }
        XCTAssertEqual(breaks.count, 1)
        XCTAssertEqual(breaks[0].durationMinutes, 30)
    }

    func testBreakDetectionBoundaries() {
        let events = [
            event("m1", start: date(2026, 6, 10, 9, 0), end: date(2026, 6, 10, 9, 30)),
            // 14m gap -> NOT a break
            event("m2", start: date(2026, 6, 10, 9, 44), end: date(2026, 6, 10, 10, 0)),
            // Exact 15m gap -> IS a break
            event("m3", start: date(2026, 6, 10, 10, 15), end: date(2026, 6, 10, 10, 45))
        ]

        // 14m gap
        let snap14 = MeetingEngine.evaluate(events: events, now: date(2026, 6, 10, 9, 35), timeZone: nyTZ, rules: MeetingRules())
        if case .betweenMeetings(let next, let rem) = snap14.state {
            XCTAssertEqual(next.id, "m2")
            XCTAssertEqual(rem, 9 * 60, accuracy: 0.1)
        } else {
            XCTFail("Expected .betweenMeetings for 14m gap, got \(snap14.state)")
        }

        // 1 minute into exact 15m break (14m remaining) -> must STILL be .onBreak
        let snap15 = MeetingEngine.evaluate(events: events, now: date(2026, 6, 10, 10, 1), timeZone: nyTZ, rules: MeetingRules())
        if case .onBreak(let next, let rem, let totalMins) = snap15.state {
            XCTAssertEqual(next.id, "m3")
            XCTAssertEqual(rem, 14 * 60, accuracy: 0.1)
            XCTAssertEqual(totalMins, 15)
        } else {
            XCTFail("Expected .onBreak for exact 15m gap, got \(snap15.state)")
        }

        // With custom 30m break threshold, 15m gap becomes .betweenMeetings
        let snap30 = MeetingEngine.evaluate(
            events: events,
            now: date(2026, 6, 10, 10, 1),
            timeZone: nyTZ,
            rules: MeetingRules(breakThresholdMinutes: 30)
        )
        if case .betweenMeetings = snap30.state {
            // pass
        } else {
            XCTFail("Expected .betweenMeetings when break threshold is 30m")
        }
    }

    func testLateAndEndingSoonDetection() {
        let m1 = event("m1", start: date(2026, 6, 10, 10, 0), end: date(2026, 6, 10, 10, 30))

        // Exactly at start (0s elapsed) -> not late yet
        let atStart = MeetingEngine.evaluate(events: [m1], now: date(2026, 6, 10, 10, 0, 0), timeZone: nyTZ, rules: MeetingRules())
        if case .inMeeting(_, _, let endingSoon) = atStart.state {
            XCTAssertFalse(endingSoon)
        } else {
            XCTFail("Expected .inMeeting at exact start")
        }

        // 1 second past start, unjoined -> .late
        let oneSecLate = MeetingEngine.evaluate(events: [m1], now: date(2026, 6, 10, 10, 0, 1), timeZone: nyTZ, rules: MeetingRules())
        if case .late(let meeting, let elapsed) = oneSecLate.state {
            XCTAssertEqual(meeting.id, "m1")
            XCTAssertEqual(elapsed, 1, accuracy: 0.1)
        } else {
            XCTFail("Expected .late at 1s past start")
        }

        // Joined -> .inMeeting
        let joined = MeetingEngine.evaluate(
            events: [m1],
            now: date(2026, 6, 10, 10, 2, 0),
            timeZone: nyTZ,
            rules: MeetingRules(),
            joinedMeetingIDs: ["m1"]
        )
        if case .inMeeting = joined.state {
            // pass
        } else {
            XCTFail("Expected .inMeeting when joined")
        }

        // Custom late threshold of 3 minutes
        let thresholdRule = MeetingRules(lateThresholdMinutes: 3)
        let notYetLate = MeetingEngine.evaluate(events: [m1], now: date(2026, 6, 10, 10, 2, 59), timeZone: nyTZ, rules: thresholdRule)
        if case .inMeeting = notYetLate.state {
            // pass
        } else {
            XCTFail("Expected .inMeeting before 3m late threshold")
        }

        // Amber ending-soon at <= 120s vs > 120s
        let snap121 = MeetingEngine.evaluate(events: [m1], now: date(2026, 6, 10, 10, 27, 59), timeZone: nyTZ, rules: MeetingRules(), joinedMeetingIDs: ["m1"])
        if case .inMeeting(_, _, let soon) = snap121.state {
            XCTAssertFalse(soon)
        } else { XCTFail() }

        let snap120 = MeetingEngine.evaluate(events: [m1], now: date(2026, 6, 10, 10, 28, 0), timeZone: nyTZ, rules: MeetingRules(), joinedMeetingIDs: ["m1"])
        if case .inMeeting(_, _, let soon) = snap120.state {
            XCTAssertTrue(soon)
        } else { XCTFail() }
    }

    func testThreeOfEightCounterProgression() {
        let events = (1...8).map { i in
            event("m\(i)", start: date(2026, 6, 10, 8 + i, 0), end: date(2026, 6, 10, 8 + i, 30))
        }

        let beforeAll = MeetingEngine.evaluate(events: events, now: date(2026, 6, 10, 8, 30), timeZone: nyTZ, rules: MeetingRules())
        XCTAssertEqual(beforeAll.progressText, "0/8")

        let duringThird = MeetingEngine.evaluate(events: events, now: date(2026, 6, 10, 11, 10), timeZone: nyTZ, rules: MeetingRules(), joinedMeetingIDs: ["m3"])
        XCTAssertEqual(duringThird.progressText, "3/8")
        XCTAssertEqual(duringThird.completedCount, 2)

        let afterThird = MeetingEngine.evaluate(events: events, now: date(2026, 6, 10, 11, 45), timeZone: nyTZ, rules: MeetingRules())
        XCTAssertEqual(afterThird.progressText, "3/8")
        XCTAssertEqual(afterThird.completedCount, 3)

        let done = MeetingEngine.evaluate(events: events, now: date(2026, 6, 10, 17, 0), timeZone: nyTZ, rules: MeetingRules())
        XCTAssertEqual(done.progressText, "8/8")
        XCTAssertEqual(done.state, .doneForToday)
    }

    func testTimeZoneAndMidnightBoundaries() {
        // 2026-06-10 23:30–00:30 EDT crosses midnight into 2026-06-11
        let crossing = event("cross", start: date(2026, 6, 10, 23, 30, tz: nyTZ), end: date(2026, 6, 11, 0, 30, tz: nyTZ))
        // Ends exactly at midnight 2026-06-10 00:00 -> belongs to June 9, NOT June 10
        let endsAtMidnight = event("prev", start: date(2026, 6, 9, 23, 0, tz: nyTZ), end: date(2026, 6, 10, 0, 0, tz: nyTZ))
        // Starts exactly at midnight 2026-06-11 00:00 -> belongs to June 11, NOT June 10
        let nextDayStart = event("next", start: date(2026, 6, 11, 0, 0, tz: nyTZ), end: date(2026, 6, 11, 1, 0, tz: nyTZ))

        let snapNY = MeetingEngine.evaluate(
            events: [endsAtMidnight, crossing, nextDayStart],
            now: date(2026, 6, 10, 12, 0, tz: nyTZ),
            timeZone: nyTZ,
            rules: MeetingRules()
        )
        XCTAssertEqual(snapNY.countedMeetings.map(\.id), ["cross"])

        // Same instant in Asia/Tokyo (+13h ahead in June) is 2026-06-11 01:00 JST
        let snapTokyo = MeetingEngine.evaluate(
            events: [endsAtMidnight, crossing, nextDayStart],
            now: date(2026, 6, 10, 12, 0, tz: nyTZ),
            timeZone: tokyoTZ,
            rules: MeetingRules()
        )
        XCTAssertEqual(snapTokyo.countedMeetings.map(\.id), ["cross", "next"])
    }

    func testNoMeetingsState() {
        let snap = MeetingEngine.evaluate(events: [], now: date(2026, 6, 10, 12, 0), timeZone: nyTZ, rules: MeetingRules())
        XCTAssertEqual(snap.state, .noMeetings)
        XCTAssertEqual(snap.totalCount, 0)
    }
}
