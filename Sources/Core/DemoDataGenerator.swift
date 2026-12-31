import Foundation

public enum DemoDataGenerator {
    public static let activeMeetingID = "demo-3"

    /// Generates 8 counted meetings around `now` (plus filtered examples) so every HUD feature can be previewed immediately.
    public static func generateEvents(around now: Date, timeZone: TimeZone) -> [CalendarEvent] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let dayStart = calendar.startOfDay(for: now)
        let dayEnd = dayStart.addingTimeInterval(24 * 3600)

        func makeEvent(
            id: String,
            title: String,
            startOffsetMinutes: Double,
            durationMinutes: Double,
            meetCode: String? = nil,
            isAllDay: Bool = false,
            isCancelled: Bool = false,
            responseStatus: AttendeeResponseStatus = .accepted,
            eventType: CalendarEventType = .standard,
            location: String? = nil
        ) -> CalendarEvent {
            let start = now.addingTimeInterval(startOffsetMinutes * 60)
            let end = start.addingTimeInterval(durationMinutes * 60)
            let meetURL = meetCode.flatMap { URL(string: "https://meet.google.com/\($0)") }
            return CalendarEvent(
                id: id,
                title: title,
                startDate: start,
                endDate: end,
                isAllDay: isAllDay,
                isCancelled: isCancelled,
                responseStatus: responseStatus,
                eventType: eventType,
                meetURL: meetURL,
                location: location,
                calendarName: "Demo Calendar"
            )
        }

        // Keep demo schedule cleanly inside today's midnight boundaries even if run late at night or early morning.
        let minAllowedStart = dayStart.addingTimeInterval(5 * 60)
        let maxAllowedEnd = dayEnd.addingTimeInterval(-5 * 60)

        // Anchor offsets around `now`: 2 completed, 1 active (3/8 with ~12m41s left), 25m break, 5 remaining (including an overlap pair)
        var events: [CalendarEvent] = [
            makeEvent(id: "demo-1", title: "Daily Standup", startOffsetMinutes: -140, durationMinutes: 20, meetCode: "aaa-bbbb-ccc"),
            makeEvent(id: "demo-2", title: "Product Spec Walkthrough", startOffsetMinutes: -105, durationMinutes: 45, meetCode: "ddd-eeee-fff"),
            makeEvent(id: activeMeetingID, title: "Design Systems Sync", startOffsetMinutes: -17.3, durationMinutes: 30, meetCode: "hij-klmn-opq"),
            // 25-minute break between demo-3 and demo-4
            makeEvent(id: "demo-4", title: "Architecture Review", startOffsetMinutes: 37.7, durationMinutes: 30, meetCode: "rst-uvwx-yza"),
            makeEvent(id: "demo-5", title: "Sprint Triage", startOffsetMinutes: 72.7, durationMinutes: 30, meetCode: "bcd-efgh-ijk"),
            // Overlap pair
            makeEvent(id: "demo-6", title: "1:1 with Jordan", startOffsetMinutes: 122.7, durationMinutes: 30, meetCode: "lmn-opqr-stu"),
            makeEvent(id: "demo-7", title: "Release Readiness Check", startOffsetMinutes: 137.7, durationMinutes: 30, meetCode: "vwx-yzab-cde"),
            makeEvent(id: "demo-8", title: "End-of-Day Wrap-up", startOffsetMinutes: 192.7, durationMinutes: 20, meetCode: "fgh-ijkl-mno")
        ]

        // Shift if near start/end of day so all 8 demo events remain visible today
        if let first = events.first, first.startDate < minAllowedStart {
            let shift = minAllowedStart.timeIntervalSince(first.startDate)
            events = events.map {
                CalendarEvent(
                    id: $0.id,
                    title: $0.title,
                    startDate: $0.startDate.addingTimeInterval(shift),
                    endDate: $0.endDate.addingTimeInterval(shift),
                    isAllDay: $0.isAllDay,
                    isCancelled: $0.isCancelled,
                    responseStatus: $0.responseStatus,
                    eventType: $0.eventType,
                    meetURL: $0.meetURL,
                    location: $0.location,
                    calendarName: $0.calendarName
                )
            }
        } else if let last = events.last, last.endDate > maxAllowedEnd {
            let shift = maxAllowedEnd.timeIntervalSince(last.endDate)
            events = events.map {
                CalendarEvent(
                    id: $0.id,
                    title: $0.title,
                    startDate: $0.startDate.addingTimeInterval(shift),
                    endDate: $0.endDate.addingTimeInterval(shift),
                    isAllDay: $0.isAllDay,
                    isCancelled: $0.isCancelled,
                    responseStatus: $0.responseStatus,
                    eventType: $0.eventType,
                    meetURL: $0.meetURL,
                    location: $0.location,
                    calendarName: $0.calendarName
                )
            }
        }

        // Non-counted events to verify rule filters when toggled
        events.append(
            CalendarEvent(
                id: "demo-all-day",
                title: "Company Focus Day",
                startDate: dayStart,
                endDate: dayEnd,
                isAllDay: true,
                calendarName: "Demo Calendar"
            )
        )
        events.append(
            CalendarEvent(
                id: "demo-working-loc",
                title: "Working from Home",
                startDate: dayStart,
                endDate: dayEnd,
                isAllDay: true,
                eventType: .workingLocation,
                calendarName: "Demo Calendar"
            )
        )
        events.append(
            makeEvent(
                id: "demo-declined",
                title: "Optional Vendor Intro",
                startOffsetMinutes: 20,
                durationMinutes: 30,
                responseStatus: .declined
            )
        )

        return events
    }
}
