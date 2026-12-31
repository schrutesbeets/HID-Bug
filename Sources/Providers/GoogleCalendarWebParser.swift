import Foundation
import HIDBugCore

public struct ScrapedWebCalendarItem: Codable, Sendable, Equatable {
    public let id: String?
    public let ariaLabel: String?
    public let srText: String?
    public let text: String?
    public let isStrikethrough: Bool
    public let isAllDayArea: Bool
    public let links: [String]
    public let capturedMeetURL: String?

    public init(
        id: String? = nil,
        ariaLabel: String? = nil,
        srText: String? = nil,
        text: String? = nil,
        isStrikethrough: Bool = false,
        isAllDayArea: Bool = false,
        links: [String] = [],
        capturedMeetURL: String? = nil
    ) {
        self.id = id
        self.ariaLabel = ariaLabel
        self.srText = srText
        self.text = text
        self.isStrikethrough = isStrikethrough
        self.isAllDayArea = isAllDayArea
        self.links = links
        self.capturedMeetURL = capturedMeetURL
    }
}

public enum GoogleCalendarWebParser {
    private static let monthMap: [String: Int] = [
        "january": 1, "jan": 1,
        "february": 2, "feb": 2,
        "march": 3, "mar": 3,
        "april": 4, "apr": 4,
        "may": 5,
        "june": 6, "jun": 6,
        "july": 7, "jul": 7,
        "august": 8, "aug": 8,
        "september": 9, "sep": 9, "sept": 9,
        "october": 10, "oct": 10,
        "november": 11, "nov": 11,
        "december": 12, "dec": 12
    ]

    private static let monthNamesPattern = "(?:January|February|March|April|May|June|July|August|September|October|November|December|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sep|Sept|Oct|Nov|Dec)"

    // Month D, YYYY (with optional weekday prefix)
    private static let monthDayYearRegex = try! NSRegularExpression(
        pattern: #"\b("# + monthNamesPattern + #")\.?\s+(\d{1,2}),?\s+(\d{4})\b"#,
        options: [.caseInsensitive]
    )

    // D Month YYYY
    private static let dayMonthYearRegex = try! NSRegularExpression(
        pattern: #"\b(\d{1,2})\s+("# + monthNamesPattern + #")\.?,?\s+(\d{4})\b"#,
        options: [.caseInsensitive]
    )

    // YYYY-MM-DD
    private static let isoDateRegex = try! NSRegularExpression(
        pattern: #"\b(\d{4})-(\d{2})-(\d{2})\b"#
    )

    // Time range: e.g. "9am to 9:30am", "10:30 to 11:15am", "11:30 to 12:30pm", "2 – 3pm", "14:00 to 15:00"
    private static let timeRangeRegex = try! NSRegularExpression(
        pattern: #"(\d{1,2})(?::(\d{2}))?\s*(a\.?m\.?|p\.?m\.?)?\s*(?:to|–|—|-)\s*(\d{1,2})(?::(\d{2}))?\s*(a\.?m\.?|p\.?m\.?)?"#,
        options: [.caseInsensitive]
    )

    // Single time line check (for filtering out time-only lines from innerText fallback)
    private static let timeOnlyLineRegex = try! NSRegularExpression(
        pattern: #"^\s*\d{1,2}(?::\d{2})?\s*(?:a\.?m\.?|p\.?m\.?)?(?:\s*(?:to|–|—|-)\s*\d{1,2}(?::\d{2})?\s*(?:a\.?m\.?|p\.?m\.?)?)?\s*$"#,
        options: [.caseInsensitive]
    )

    private static let locationPrefixRegex = try! NSRegularExpression(
        pattern: #"(?:^|,\s*|\n)Location:\s*([^,\n]+)"#,
        options: [.caseInsensitive]
    )

    public static func parse(
        items: [ScrapedWebCalendarItem],
        referenceDate: Date,
        timeZone: TimeZone
    ) -> [CalendarEvent] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let refComponents = calendar.dateComponents([.year, .month, .day], from: referenceDate)
        guard let refYear = refComponents.year,
              let refMonth = refComponents.month,
              let refDay = refComponents.day else {
            return []
        }

        let startOfDay = calendar.startOfDay(for: referenceDate)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay.addingTimeInterval(86400)

        var parsedEvents: [CalendarEvent] = []

        for (idx, item) in items.enumerated() {
            let sr = item.srText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let aria = item.ariaLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let body = item.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            let primary = !sr.isEmpty ? sr : (!aria.isEmpty ? aria : body)
            guard !primary.isEmpty else { continue }

            let combinedText = [sr, aria, body]
                .filter { !$0.isEmpty }
                .joined(separator: "\n")

            let lowerPrimary = primary.lowercased()
            let lowerCombined = combinedText.lowercased()

            // Determine timed range vs all-day first so date filtering knows whether multi-day all-day ranges apply.
            let timeRangeMatch = parseTimeRange(in: primary, refYear: refYear, refMonth: refMonth, refDay: refDay, calendar: calendar)
                ?? (primary != body ? parseTimeRange(in: body, refYear: refYear, refMonth: refMonth, refDay: refDay, calendar: calendar) : nil)

            let looksAllDay = item.isAllDayArea || (lowerPrimary.contains("all day") && timeRangeMatch == nil)

            // Explicit date filtering
            let explicitDates = extractExplicitDates(from: primary, calendar: calendar)
            if !explicitDates.isEmpty {
                let refYMD = DateTuple(year: refYear, month: refMonth, day: refDay)
                if looksAllDay && explicitDates.count >= 2 {
                    let sortedDates = explicitDates.sorted()
                    if let first = sortedDates.first, let last = sortedDates.last {
                        if refYMD < first || refYMD > last {
                            continue
                        }
                    }
                } else if !explicitDates.contains(refYMD) {
                    continue
                }
            }

            let startDate: Date
            let endDate: Date
            let isAllDay: Bool

            if let match = timeRangeMatch {
                startDate = match.start
                endDate = match.end
                isAllDay = false
            } else if looksAllDay {
                startDate = startOfDay
                endDate = nextDay
                isAllDay = true
            } else {
                continue
            }

            guard endDate > startDate else { continue }

            // Title extraction
            let title = extractTitle(
                primary: primary,
                body: body,
                matchedTimeRange: timeRangeMatch?.range,
                matchedInPrimary: timeRangeMatch?.inPrimary ?? false
            )

            // Response status
            let responseStatus = detectResponseStatus(
                isStrikethrough: item.isStrikethrough,
                lowerText: lowerCombined
            )

            // Event type
            let eventType = detectEventType(lowerText: lowerCombined)

            // Location
            let location = extractLocation(from: combinedText)

            // Meet URL
            let conferenceEntries = [item.capturedMeetURL].compactMap { $0 } + item.links
            let meetURL = MeetLinkExtractor.extractMeetURL(
                hangoutLink: nil,
                conferenceEntryPoints: conferenceEntries,
                location: location,
                description: combinedText
            )

            let eventID: String
            if let rawID = item.id?.trimmingCharacters(in: .whitespacesAndNewlines), !rawID.isEmpty {
                eventID = rawID
            } else {
                eventID = "web-\(Int(startDate.timeIntervalSince1970))-\(idx)-\(title.lowercased().prefix(24))"
            }

            parsedEvents.append(
                CalendarEvent(
                    id: eventID,
                    title: title,
                    startDate: startDate,
                    endDate: endDate,
                    isAllDay: isAllDay,
                    isCancelled: false,
                    responseStatus: responseStatus,
                    eventType: eventType,
                    meetURL: meetURL,
                    location: location,
                    calendarName: "Google Calendar (Web)"
                )
            )
        }

        // Deduplicate by (startDate, endDate, title.lowercased()), preferring non-nil meetURL
        var deduped: [DedupeKey: CalendarEvent] = [:]
        var orderedKeys: [DedupeKey] = []

        for event in parsedEvents {
            let key = DedupeKey(
                startDate: event.startDate,
                endDate: event.endDate,
                normalizedTitle: event.title.lowercased()
            )
            if let existing = deduped[key] {
                if existing.meetURL == nil && event.meetURL != nil {
                    deduped[key] = event
                }
            } else {
                deduped[key] = event
                orderedKeys.append(key)
            }
        }

        return orderedKeys
            .compactMap { deduped[$0] }
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                if lhs.endDate != rhs.endDate { return lhs.endDate < rhs.endDate }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
    }

    // MARK: - Helpers

    private struct DedupeKey: Hashable {
        let startDate: Date
        let endDate: Date
        let normalizedTitle: String
    }

    private struct DateTuple: Comparable, Equatable {
        let year: Int
        let month: Int
        let day: Int

        static func < (lhs: DateTuple, rhs: DateTuple) -> Bool {
            if lhs.year != rhs.year { return lhs.year < rhs.year }
            if lhs.month != rhs.month { return lhs.month < rhs.month }
            return lhs.day < rhs.day
        }
    }

    private struct ParsedTimeRange {
        let start: Date
        let end: Date
        let range: Range<String.Index>
        let inPrimary: Bool
    }

    private static func extractExplicitDates(from text: String, calendar: Calendar) -> [DateTuple] {
        var results: [DateTuple] = []
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        for match in monthDayYearRegex.matches(in: text, range: fullRange) {
            guard match.numberOfRanges >= 4 else { continue }
            let monthStr = nsText.substring(with: match.range(at: 1)).lowercased()
            guard let month = monthMap[monthStr],
                  let day = Int(nsText.substring(with: match.range(at: 2))),
                  let year = Int(nsText.substring(with: match.range(at: 3))),
                  (1...31).contains(day), (1970...2100).contains(year) else { continue }
            results.append(DateTuple(year: year, month: month, day: day))
        }

        for match in dayMonthYearRegex.matches(in: text, range: fullRange) {
            guard match.numberOfRanges >= 4 else { continue }
            let dayStr = nsText.substring(with: match.range(at: 1))
            let monthStr = nsText.substring(with: match.range(at: 2)).lowercased()
            guard let month = monthMap[monthStr],
                  let day = Int(dayStr),
                  let year = Int(nsText.substring(with: match.range(at: 3))),
                  (1...31).contains(day), (1970...2100).contains(year) else { continue }
            let tuple = DateTuple(year: year, month: month, day: day)
            if !results.contains(tuple) {
                results.append(tuple)
            }
        }

        for match in isoDateRegex.matches(in: text, range: fullRange) {
            guard match.numberOfRanges >= 4 else { continue }
            guard let year = Int(nsText.substring(with: match.range(at: 1))),
                  let month = Int(nsText.substring(with: match.range(at: 2))),
                  let day = Int(nsText.substring(with: match.range(at: 3))),
                  (1...12).contains(month), (1...31).contains(day), (1970...2100).contains(year) else { continue }
            let tuple = DateTuple(year: year, month: month, day: day)
            if !results.contains(tuple) {
                results.append(tuple)
            }
        }

        _ = calendar
        return results
    }

    private enum Meridiem {
        case am
        case pm

        var opposite: Meridiem { self == .am ? .pm : .am }

        static func parse(_ raw: String?) -> Meridiem? {
            guard let raw else { return nil }
            let cleaned = raw.lowercased().replacingOccurrences(of: ".", with: "")
            if cleaned == "am" { return .am }
            if cleaned == "pm" { return .pm }
            return nil
        }
    }

    private static func parseTimeRange(
        in text: String,
        refYear: Int,
        refMonth: Int,
        refDay: Int,
        calendar: Calendar
    ) -> ParsedTimeRange? {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = timeRangeRegex.matches(in: text, range: fullRange)

        for match in matches {
            guard match.numberOfRanges >= 7,
                  let startHourRaw = Int(nsText.substring(with: match.range(at: 1))),
                  let endHourRaw = Int(nsText.substring(with: match.range(at: 4))) else {
                continue
            }

            let startMinute = match.range(at: 2).location != NSNotFound
                ? (Int(nsText.substring(with: match.range(at: 2))) ?? -1)
                : 0
            let endMinute = match.range(at: 5).location != NSNotFound
                ? (Int(nsText.substring(with: match.range(at: 5))) ?? -1)
                : 0

            guard (0...23).contains(startHourRaw),
                  (0...23).contains(endHourRaw),
                  (0...59).contains(startMinute),
                  (0...59).contains(endMinute) else {
                continue
            }

            let startMeridiemStr = match.range(at: 3).location != NSNotFound
                ? nsText.substring(with: match.range(at: 3))
                : nil
            let endMeridiemStr = match.range(at: 6).location != NSNotFound
                ? nsText.substring(with: match.range(at: 6))
                : nil

            let explicitStartMeridiem = Meridiem.parse(startMeridiemStr)
            let explicitEndMeridiem = Meridiem.parse(endMeridiemStr)

            let hasColonStart = match.range(at: 2).location != NSNotFound
            let hasColonEnd = match.range(at: 5).location != NSNotFound

            // Reject pure numeric ranges like "10-12" without colons or am/pm
            if explicitStartMeridiem == nil && explicitEndMeridiem == nil && !hasColonStart && !hasColonEnd {
                continue
            }

            // If meridiem is present, hours must be 1...12
            if explicitStartMeridiem != nil && !(1...12).contains(startHourRaw) { continue }
            if explicitEndMeridiem != nil && !(1...12).contains(endHourRaw) { continue }

            let startDate: Date?
            var endDate: Date?

            if let endM = explicitEndMeridiem {
                let endHour = resolve12Hour(endHourRaw, meridiem: endM)
                endDate = makeDate(year: refYear, month: refMonth, day: refDay, hour: endHour, minute: endMinute, calendar: calendar)

                if let startM = explicitStartMeridiem {
                    let startHour = resolve12Hour(startHourRaw, meridiem: startM)
                    startDate = makeDate(year: refYear, month: refMonth, day: refDay, hour: startHour, minute: startMinute, calendar: calendar)
                } else if (1...12).contains(startHourRaw), let computedEnd = endDate {
                    let candidateHour = resolve12Hour(startHourRaw, meridiem: endM)
                    let candidateStart = makeDate(year: refYear, month: refMonth, day: refDay, hour: candidateHour, minute: startMinute, calendar: calendar)
                    if let candidateStart, candidateStart >= computedEnd {
                        let flippedHour = resolve12Hour(startHourRaw, meridiem: endM.opposite)
                        startDate = makeDate(year: refYear, month: refMonth, day: refDay, hour: flippedHour, minute: startMinute, calendar: calendar)
                    } else {
                        startDate = candidateStart
                    }
                } else {
                    startDate = makeDate(year: refYear, month: refMonth, day: refDay, hour: startHourRaw, minute: startMinute, calendar: calendar)
                }
            } else if let startM = explicitStartMeridiem {
                let startHour = resolve12Hour(startHourRaw, meridiem: startM)
                startDate = makeDate(year: refYear, month: refMonth, day: refDay, hour: startHour, minute: startMinute, calendar: calendar)
                if (1...12).contains(endHourRaw), let computedStart = startDate {
                    let candidateHour = resolve12Hour(endHourRaw, meridiem: startM)
                    let candidateEnd = makeDate(year: refYear, month: refMonth, day: refDay, hour: candidateHour, minute: endMinute, calendar: calendar)
                    if let candidateEnd, candidateEnd <= computedStart {
                        let flippedHour = resolve12Hour(endHourRaw, meridiem: startM.opposite)
                        endDate = makeDate(year: refYear, month: refMonth, day: refDay, hour: flippedHour, minute: endMinute, calendar: calendar)
                    } else {
                        endDate = candidateEnd
                    }
                } else {
                    endDate = makeDate(year: refYear, month: refMonth, day: refDay, hour: endHourRaw, minute: endMinute, calendar: calendar)
                }
            } else {
                // 24-hour format
                startDate = makeDate(year: refYear, month: refMonth, day: refDay, hour: startHourRaw, minute: startMinute, calendar: calendar)
                endDate = makeDate(year: refYear, month: refMonth, day: refDay, hour: endHourRaw, minute: endMinute, calendar: calendar)
            }

            guard let finalStart = startDate, var finalEnd = endDate else { continue }

            // Handle midnight rollover (e.g. "11:30pm to 12:30am" or "23:30 - 00:30")
            if finalEnd <= finalStart {
                finalEnd = calendar.date(byAdding: .day, value: 1, to: finalEnd) ?? finalEnd.addingTimeInterval(86400)
            }

            guard let swiftRange = Range(match.range, in: text) else { continue }
            return ParsedTimeRange(start: finalStart, end: finalEnd, range: swiftRange, inPrimary: true)
        }

        return nil
    }

    private static func resolve12Hour(_ hour: Int, meridiem: Meridiem) -> Int {
        switch meridiem {
        case .am:
            return hour == 12 ? 0 : hour
        case .pm:
            return hour == 12 ? 12 : hour + 12
        }
    }

    private static func makeDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, calendar: Calendar) -> Date? {
        var comps = DateComponents()
        comps.calendar = calendar
        comps.timeZone = calendar.timeZone
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return calendar.date(from: comps)
    }

    private static func extractTitle(
        primary: String,
        body: String,
        matchedTimeRange: Range<String.Index>?,
        matchedInPrimary: Bool
    ) -> String {
        // Attempt screen-reader comma-separated extraction when primary has a leading time range or "All day,"
        var remainder = primary
        if matchedInPrimary, let range = matchedTimeRange {
            // Only strip if the match is near the beginning of primary
            let prefix = primary[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if prefix.isEmpty || prefix.lowercased().hasSuffix("all day") {
                remainder = String(primary[range.upperBound...])
            }
        } else if remainder.lowercased().hasPrefix("all day") {
            remainder = String(remainder.dropFirst("all day".count))
        }

        // Remove explicit dates (e.g. ", December 31, 2026" or ", 2026-12-31") before splitting on ", "
        // so dates containing a comma don't break into separate non-matching fragments.
        for regex in [monthDayYearRegex, dayMonthYearRegex, isoDateRegex] {
            let ns = remainder as NSString
            let full = NSRange(location: 0, length: ns.length)
            remainder = regex.stringByReplacingMatches(in: remainder, range: full, withTemplate: "")
        }

        remainder = remainder
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",–—-:")))

        if remainder.contains(", ") || remainder.lowercased().contains("calendar:") || remainder.lowercased().contains("location:") {
            let parts = remainder.components(separatedBy: ", ")
            var titleParts: [String] = []
            for rawPart in parts {
                let part = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
                if part.isEmpty { continue }
                if isMetadataSegment(part) {
                    if !titleParts.isEmpty {
                        break
                    } else if isSpecialEventTypeTitle(part) {
                        titleParts.append(normalizeSpecialEventTypeTitle(part))
                        break
                    } else {
                        continue
                    }
                }
                titleParts.append(part)
            }
            if !titleParts.isEmpty {
                return titleParts.joined(separator: ", ")
            }
        }

        // If primary itself looks like a single clean segment (without metadata or newlines)
        if !remainder.isEmpty && !remainder.contains("\n") {
            if !isMetadataSegment(remainder) {
                return remainder
            }
            if isSpecialEventTypeTitle(remainder) {
                return normalizeSpecialEventTypeTitle(remainder)
            }
        }

        // Fallback: first non-time line of body
        let lines = body.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let nsLine = line as NSString
            let full = NSRange(location: 0, length: nsLine.length)
            if timeOnlyLineRegex.firstMatch(in: line, range: full) != nil {
                continue
            }
            if isMetadataSegment(line) {
                continue
            }
            return line
        }

        return "Untitled Meeting"
    }

    private static func isMetadataSegment(_ segment: String) -> Bool {
        let lower = segment.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if lower.isEmpty { return true }

        let prefixes = [
            "calendar:",
            "location:",
            "organizer:",
            "guests:",
            "no location",
            "accepted",
            "declined",
            "tentative",
            "maybe",
            "needs rsvp",
            "no response",
            "awaiting response",
            "not going",
            "out of office",
            "working location",
            "focus time",
            "all day"
        ]
        if prefixes.contains(where: { lower.hasPrefix($0) }) {
            return true
        }

        // Check if segment is purely a date string (e.g. "December 31, 2026" or "Thursday, December 31, 2026")
        let nsSeg = segment as NSString
        let full = NSRange(location: 0, length: nsSeg.length)
        if monthDayYearRegex.firstMatch(in: segment, range: full) != nil
            || dayMonthYearRegex.firstMatch(in: segment, range: full) != nil
            || isoDateRegex.firstMatch(in: segment, range: full) != nil {
            return true
        }

        return false
    }

    private static func isSpecialEventTypeTitle(_ segment: String) -> Bool {
        let lower = segment.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return lower.hasPrefix("out of office")
            || lower.hasPrefix("working location")
            || lower.hasPrefix("focus time")
    }

    private static func normalizeSpecialEventTypeTitle(_ segment: String) -> String {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colonIndex = trimmed.firstIndex(of: ":"),
           trimmed.lowercased().hasPrefix("working location") {
            return String(trimmed[..<colonIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private static func detectResponseStatus(isStrikethrough: Bool, lowerText: String) -> AttendeeResponseStatus {
        if isStrikethrough || lowerText.contains("declined") || lowerText.contains("not going") {
            return .declined
        }
        if lowerText.contains("tentative") || lowerText.contains("maybe") {
            return .tentative
        }
        if lowerText.contains("needs rsvp") || lowerText.contains("awaiting response") || lowerText.contains("no response") {
            return .needsAction
        }
        return .accepted
    }

    private static func detectEventType(lowerText: String) -> CalendarEventType {
        if lowerText.contains("out of office") {
            return .outOfOffice
        }
        if lowerText.contains("working location") {
            return .workingLocation
        }
        if lowerText.contains("focus time") {
            return .focusTime
        }
        return .standard
    }

    private static func extractLocation(from text: String) -> String? {
        let nsText = text as NSString
        let full = NSRange(location: 0, length: nsText.length)
        guard let match = locationPrefixRegex.firstMatch(in: text, range: full),
              match.numberOfRanges >= 2 else {
            return nil
        }
        let loc = nsText.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        return loc.isEmpty ? nil : loc
    }
}
