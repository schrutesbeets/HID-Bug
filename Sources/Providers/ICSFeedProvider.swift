import Foundation
import HIDBugCore

public enum ICSParser {
    private struct RawProperty {
        let name: String
        let params: [String: String]
        let value: String
    }

    private struct RawDateValue {
        let date: Date
        let isAllDay: Bool
        let isFloating: Bool
        let timeZone: TimeZone
    }

    private struct RawAttendee {
        let email: String?
        let partStat: AttendeeResponseStatus
    }

    private struct RawEvent {
        var uid: String = ""
        var summary: String = "Untitled Meeting"
        var description: String = ""
        var location: String?
        var url: String?
        var googleConference: String?
        var status: String?
        var googleEventType: String?
        var dtStart: RawDateValue?
        var dtEnd: RawDateValue?
        var durationSeconds: TimeInterval?
        var rrule: [String: String]?
        var exDates: [Date] = []
        var recurrenceID: Date?
        var attendees: [RawAttendee] = []
        var calendarName: String?
    }

    private static let windowsToIANA: [String: String] = [
        "eastern standard time": "America/New_York",
        "us eastern standard time": "America/Indiana/Indianapolis",
        "central standard time": "America/Chicago",
        "mountain standard time": "America/Denver",
        "us mountain standard time": "America/Phoenix",
        "pacific standard time": "America/Los_Angeles",
        "alaskan standard time": "America/Anchorage",
        "hawaiian standard time": "Pacific/Honolulu",
        "atlantic standard time": "America/Halifax",
        "gmt standard time": "Europe/London",
        "greenwich standard time": "Atlantic/Reykjavik",
        "w. europe standard time": "Europe/Berlin",
        "central europe standard time": "Europe/Budapest",
        "central european standard time": "Europe/Warsaw",
        "romance standard time": "Europe/Paris",
        "e. europe standard time": "Europe/Chisinau",
        "india standard time": "Asia/Kolkata",
        "tokyo standard time": "Asia/Tokyo",
        "china standard time": "Asia/Shanghai",
        "singapore standard time": "Asia/Singapore",
        "korea standard time": "Asia/Seoul",
        "aus eastern standard time": "Australia/Sydney",
        "new zealand standard time": "Pacific/Auckland",
        "utc": "UTC",
        "coordinated universal time": "UTC"
    ]

    private static let weekdayMap: [String: Int] = [
        "SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7
    ]

    /// Parses an RFC 5545 `.ics` string and expands basic `RRULE` occurrences intersecting `[rangeStart, rangeEnd]`.
    public static func parse(
        _ rawICS: String,
        rangeStart: Date,
        rangeEnd: Date,
        defaultTimeZone: TimeZone,
        ownerEmail: String? = nil
    ) throws -> [CalendarEvent] {
        let unfolded = unfoldLines(rawICS)
        let lines = unfolded.components(separatedBy: "\n")

        let hasBeginCalendar = lines.contains {
            $0.trimmingCharacters(in: .whitespaces).uppercased() == "BEGIN:VCALENDAR"
        }
        guard hasBeginCalendar else {
            throw ProviderSyncError.invalidICS("The feed does not appear to be a valid iCalendar (.ics) file.")
        }

        var componentStack: [String] = []
        var calendarName: String?
        var currentEvent: RawEvent?
        var rawEvents: [RawEvent] = []

        for line in lines {
            if line.isEmpty { continue }
            let upperTrimmed = line.trimmingCharacters(in: .whitespaces).uppercased()

            if upperTrimmed.hasPrefix("BEGIN:") {
                let comp = String(upperTrimmed.dropFirst("BEGIN:".count))
                componentStack.append(comp)
                if comp == "VEVENT" {
                    currentEvent = RawEvent()
                }
                continue
            }

            if upperTrimmed.hasPrefix("END:") {
                let comp = String(upperTrimmed.dropFirst("END:".count))
                if comp == "VEVENT", var event = currentEvent {
                    event.calendarName = calendarName
                    rawEvents.append(event)
                    currentEvent = nil
                }
                if let lastIdx = componentStack.lastIndex(of: comp) {
                    componentStack.remove(at: lastIdx)
                }
                continue
            }

            guard let prop = parsePropertyLine(line) else { continue }

            // Calendar-level properties
            if componentStack == ["VCALENDAR"] {
                if prop.name == "X-WR-CALNAME" {
                    calendarName = unescapeText(prop.value)
                }
                continue
            }

            // Strictly ignore properties inside VALARM or any sub-component nested under VEVENT
            guard componentStack.last == "VEVENT", currentEvent != nil else { continue }

            applyProperty(prop, to: &currentEvent!, defaultTimeZone: defaultTimeZone)
        }

        // Determine effective owner email for declined RSVP matching
        let explicitOwner = ownerEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let effectiveOwner: String?
        if let explicitOwner, !explicitOwner.isEmpty {
            effectiveOwner = explicitOwner
        } else if let calName = calendarName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  calName.contains("@"), !calName.contains(" ") {
            effectiveOwner = calName
        } else {
            effectiveOwner = nil
        }

        // Separate base events from RECURRENCE-ID overrides
        var overrideKeys = Set<String>()
        var overrideEvents: [RawEvent] = []
        var baseEvents: [RawEvent] = []

        for raw in rawEvents {
            if let recID = raw.recurrenceID, !raw.uid.isEmpty {
                overrideKeys.insert(occurrenceKey(uid: raw.uid, start: recID))
                overrideEvents.append(raw)
            } else {
                baseEvents.append(raw)
            }
        }

        var results: [CalendarEvent] = []

        // Expand base events
        for raw in baseEvents {
            guard let dtStart = raw.dtStart else { continue }
            let duration = resolveDuration(raw: raw)
            guard duration > 0 else { continue }

            if let rrule = raw.rrule {
                let starts = expandRecurrence(
                    start: dtStart,
                    rrule: rrule,
                    duration: duration,
                    exDates: raw.exDates,
                    rangeStart: rangeStart,
                    rangeEnd: rangeEnd,
                    defaultTimeZone: defaultTimeZone
                )
                for occStart in starts {
                    if overrideKeys.contains(occurrenceKey(uid: raw.uid, start: occStart)) {
                        continue
                    }
                    let occEnd = occStart.addingTimeInterval(duration)
                    guard occEnd > rangeStart && occStart < rangeEnd else { continue }
                    let id = raw.uid.isEmpty
                        ? "ics-\(Int(occStart.timeIntervalSince1970))"
                        : "\(raw.uid)_\(Int(occStart.timeIntervalSince1970))"
                    results.append(
                        buildCalendarEvent(
                            raw: raw,
                            id: id,
                            start: occStart,
                            end: occEnd,
                            isAllDay: dtStart.isAllDay,
                            ownerEmail: effectiveOwner
                        )
                    )
                }
            } else {
                let occEnd = dtStart.date.addingTimeInterval(duration)
                guard occEnd > rangeStart && dtStart.date < rangeEnd else { continue }
                let id = raw.uid.isEmpty
                    ? "ics-\(Int(dtStart.date.timeIntervalSince1970))-\(raw.summary.hashValue)"
                    : raw.uid
                results.append(
                    buildCalendarEvent(
                        raw: raw,
                        id: id,
                        start: dtStart.date,
                        end: occEnd,
                        isAllDay: dtStart.isAllDay,
                        ownerEmail: effectiveOwner
                    )
                )
            }
        }

        // Add RECURRENCE-ID override events (only if non-empty & intersecting range)
        for raw in overrideEvents {
            guard let dtStart = raw.dtStart else { continue }
            let duration = resolveDuration(raw: raw)
            guard duration > 0 else { continue }
            let occEnd = dtStart.date.addingTimeInterval(duration)
            guard occEnd > rangeStart && dtStart.date < rangeEnd else { continue }
            let recStamp = Int((raw.recurrenceID ?? dtStart.date).timeIntervalSince1970)
            let id = "\(raw.uid)_override_\(recStamp)"
            results.append(
                buildCalendarEvent(
                    raw: raw,
                    id: id,
                    start: dtStart.date,
                    end: occEnd,
                    isAllDay: dtStart.isAllDay,
                    ownerEmail: effectiveOwner
                )
            )
        }

        return results.sorted { $0.startDate < $1.startDate }
    }

    // MARK: - Line Unfolding & Property Parsing

    private static func unfoldLines(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n ", with: "")
            .replacingOccurrences(of: "\n\t", with: "")
    }

    private static func parsePropertyLine(_ line: String) -> RawProperty? {
        // Find first colon outside double quotes
        var inQuotes = false
        var colonIndex: String.Index?
        for idx in line.indices {
            let ch = line[idx]
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == ":" && !inQuotes {
                colonIndex = idx
                break
            }
        }
        guard let colonIndex else { return nil }

        let header = String(line[..<colonIndex])
        let value = String(line[line.index(after: colonIndex)...])

        let headerParts = splitRespectingQuotes(header, separator: ";")
        guard let nameRaw = headerParts.first, !nameRaw.isEmpty else { return nil }
        let name = nameRaw.uppercased()

        var params: [String: String] = [:]
        for paramPart in headerParts.dropFirst() {
            guard let eqIdx = paramPart.firstIndex(of: "=") else { continue }
            let key = paramPart[..<eqIdx].trimmingCharacters(in: .whitespaces).uppercased()
            var val = paramPart[paramPart.index(after: eqIdx)...].trimmingCharacters(in: .whitespaces)
            if val.hasPrefix("\"") && val.hasSuffix("\"") && val.count >= 2 {
                val = String(val.dropFirst().dropLast())
            }
            params[key] = val
        }

        return RawProperty(name: name, params: params, value: value)
    }

    private static func splitRespectingQuotes(_ text: String, separator: Character) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false

        for ch in text {
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if ch == separator && !inQuotes {
                result.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        result.append(current)
        return result
    }

    private static func unescapeText(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.count)
        var escaping = false

        for ch in value {
            if escaping {
                switch ch {
                case "n", "N":
                    result.append("\n")
                case ",", ";", "\\":
                    result.append(ch)
                default:
                    result.append("\\")
                    result.append(ch)
                }
                escaping = false
            } else if ch == "\\" {
                escaping = true
            } else {
                result.append(ch)
            }
        }
        if escaping {
            result.append("\\")
        }
        return result
    }

    private static func applyProperty(_ prop: RawProperty, to event: inout RawEvent, defaultTimeZone: TimeZone) {
        switch prop.name {
        case "UID":
            event.uid = unescapeText(prop.value).trimmingCharacters(in: .whitespaces)
        case "SUMMARY":
            event.summary = unescapeText(prop.value)
        case "DESCRIPTION":
            event.description = unescapeText(prop.value)
        case "LOCATION":
            event.location = unescapeText(prop.value)
        case "URL":
            event.url = prop.value.trimmingCharacters(in: .whitespaces)
        case "X-GOOGLE-CONFERENCE":
            event.googleConference = prop.value.trimmingCharacters(in: .whitespaces)
        case "X-GOOGLE-CALENDAR-EVENT-TYPE":
            event.googleEventType = prop.value.trimmingCharacters(in: .whitespaces).uppercased()
        case "STATUS":
            event.status = prop.value.trimmingCharacters(in: .whitespaces).uppercased()
        case "DTSTART":
            event.dtStart = parseDateValue(prop.value, params: prop.params, defaultTimeZone: defaultTimeZone)
        case "DTEND":
            event.dtEnd = parseDateValue(prop.value, params: prop.params, defaultTimeZone: defaultTimeZone)
        case "DURATION":
            event.durationSeconds = parseDuration(prop.value)
        case "RRULE":
            event.rrule = parseRRule(prop.value)
        case "EXDATE":
            for token in prop.value.split(separator: ",") {
                if let parsed = parseDateValue(String(token), params: prop.params, defaultTimeZone: defaultTimeZone) {
                    event.exDates.append(parsed.date)
                }
            }
        case "RECURRENCE-ID":
            if let parsed = parseDateValue(prop.value, params: prop.params, defaultTimeZone: defaultTimeZone) {
                event.recurrenceID = parsed.date
            }
        case "ATTENDEE":
            let email = extractAttendeeEmail(prop.value)
            let statusRaw = prop.params["PARTSTAT"]?.uppercased() ?? ""
            let partStat: AttendeeResponseStatus
            switch statusRaw {
            case "ACCEPTED": partStat = .accepted
            case "TENTATIVE": partStat = .tentative
            case "NEEDS-ACTION": partStat = .needsAction
            case "DECLINED": partStat = .declined
            default: partStat = .unknown
            }
            event.attendees.append(RawAttendee(email: email, partStat: partStat))
        default:
            break
        }
    }

    private static func extractAttendeeEmail(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("mailto:") {
            return String(trimmed.dropFirst("mailto:".count)).lowercased()
        }
        return trimmed.contains("@") ? trimmed.lowercased() : nil
    }

    // MARK: - Date, TimeZone, Duration Parsing

    private static func resolveTimeZone(_ tzid: String?, defaultTimeZone: TimeZone) -> TimeZone {
        guard let tzid = tzid?.trimmingCharacters(in: .whitespacesAndNewlines), !tzid.isEmpty else {
            return defaultTimeZone
        }
        if let direct = TimeZone(identifier: tzid) {
            return direct
        }
        if let mapped = windowsToIANA[tzid.lowercased()], let tz = TimeZone(identifier: mapped) {
            return tz
        }
        return defaultTimeZone
    }

    private static func parseDateValue(
        _ rawValue: String,
        params: [String: String],
        defaultTimeZone: TimeZone
    ) -> RawDateValue? {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let isDateOnlyParam = params["VALUE"]?.uppercased() == "DATE"

        // All-day: YYYYMMDD
        if isDateOnlyParam || value.count == 8 {
            guard value.count >= 8 else { return nil }
            let prefix = String(value.prefix(8))
            guard let year = Int(prefix.prefix(4)),
                  let month = Int(prefix.dropFirst(4).prefix(2)),
                  let day = Int(prefix.dropFirst(6).prefix(2)) else {
                return nil
            }
            let tz = resolveTimeZone(params["TZID"], defaultTimeZone: defaultTimeZone)
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz
            let comps = DateComponents(year: year, month: month, day: day, hour: 0, minute: 0, second: 0)
            guard let date = cal.date(from: comps) else { return nil }
            return RawDateValue(date: date, isAllDay: true, isFloating: params["TZID"] == nil, timeZone: tz)
        }

        // Date-time: YYYYMMDDTHHMMSS[Z]
        let isUTC = value.hasSuffix("Z") || value.hasSuffix("z")
        let clean = isUTC ? String(value.dropLast()) : value
        let parts = clean.split(separator: "T")
        guard parts.count == 2, parts[0].count == 8, parts[1].count >= 4 else { return nil }

        let dStr = String(parts[0])
        let tStr = String(parts[1])
        guard let year = Int(dStr.prefix(4)),
              let month = Int(dStr.dropFirst(4).prefix(2)),
              let day = Int(dStr.dropFirst(6).prefix(2)),
              let hour = Int(tStr.prefix(2)),
              let minute = Int(tStr.dropFirst(2).prefix(2)) else {
            return nil
        }
        let second: Int = tStr.count >= 6 ? (Int(tStr.dropFirst(4).prefix(2)) ?? 0) : 0

        let tz: TimeZone
        let isFloating: Bool
        if isUTC {
            tz = TimeZone(secondsFromGMT: 0)!
            isFloating = false
        } else if let tzid = params["TZID"] {
            tz = resolveTimeZone(tzid, defaultTimeZone: defaultTimeZone)
            isFloating = false
        } else {
            tz = defaultTimeZone
            isFloating = true
        }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let comps = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let date = cal.date(from: comps) else { return nil }
        return RawDateValue(date: date, isAllDay: false, isFloating: isFloating, timeZone: tz)
    }

    private static func parseDuration(_ raw: String) -> TimeInterval? {
        var str = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var sign: TimeInterval = 1
        if str.hasPrefix("-") {
            sign = -1
            str.removeFirst()
        } else if str.hasPrefix("+") {
            str.removeFirst()
        }
        guard str.hasPrefix("P") else { return nil }
        str.removeFirst()

        var seconds: TimeInterval = 0
        var numberBuffer = ""
        var inTime = false

        for ch in str {
            if ch == "T" {
                inTime = true
                continue
            }
            if ch.isNumber {
                numberBuffer.append(ch)
                continue
            }
            guard let num = Double(numberBuffer) else { return nil }
            numberBuffer = ""
            switch (inTime, ch) {
            case (false, "W"): seconds += num * 7 * 86400
            case (false, "D"): seconds += num * 86400
            case (true, "H"): seconds += num * 3600
            case (true, "M"): seconds += num * 60
            case (true, "S"): seconds += num
            default: return nil
            }
        }
        return seconds * sign
    }

    private static func resolveDuration(raw: RawEvent) -> TimeInterval {
        if let dtStart = raw.dtStart, let dtEnd = raw.dtEnd {
            return dtEnd.date.timeIntervalSince(dtStart.date)
        }
        if let dur = raw.durationSeconds {
            return dur
        }
        if raw.dtStart?.isAllDay == true {
            return 86400
        }
        return 3600
    }

    // MARK: - RRULE Expansion

    private static func parseRRule(_ raw: String) -> [String: String] {
        var dict: [String: String] = [:]
        for part in raw.split(separator: ";") {
            guard let eq = part.firstIndex(of: "=") else { continue }
            let key = part[..<eq].trimmingCharacters(in: .whitespaces).uppercased()
            let val = part[part.index(after: eq)...].trimmingCharacters(in: .whitespaces).uppercased()
            dict[key] = val
        }
        return dict
    }

    private struct ByDaySpec {
        let ordinal: Int?
        let weekday: Int // Calendar weekday: 1 = Sun ... 7 = Sat
    }

    private static func parseByDay(_ raw: String) -> [ByDaySpec] {
        raw.split(separator: ",").compactMap { token in
            let s = String(token).trimmingCharacters(in: .whitespaces).uppercased()
            guard s.count >= 2 else { return nil }
            let dayCode = String(s.suffix(2))
            guard let weekday = weekdayMap[dayCode] else { return nil }
            let prefix = String(s.dropLast(2))
            let ordinal = prefix.isEmpty ? nil : Int(prefix)
            return ByDaySpec(ordinal: ordinal, weekday: weekday)
        }
    }

    private static func expandRecurrence(
        start: RawDateValue,
        rrule: [String: String],
        duration: TimeInterval,
        exDates: [Date],
        rangeStart: Date,
        rangeEnd: Date,
        defaultTimeZone: TimeZone
    ) -> [Date] {
        guard let freq = rrule["FREQ"] else { return [start.date] }
        let interval = max(1, Int(rrule["INTERVAL"] ?? "1") ?? 1)
        let countLimit = rrule["COUNT"].flatMap { Int($0) }
        let untilDate: Date? = rrule["UNTIL"].flatMap { untilStr in
            parseDateValue(untilStr, params: [:], defaultTimeZone: start.timeZone)?.date
        }
        let byDaySpecs = rrule["BYDAY"].map(parseByDay) ?? []
        let byMonthDays = rrule["BYMONTHDAY"]?.split(separator: ",").compactMap { Int($0) } ?? []

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = start.isFloating ? defaultTimeZone : start.timeZone
        cal.firstWeekday = 2 // Monday (RFC 5545 WKST default)

        let baseTimeComps = cal.dateComponents([.hour, .minute, .second], from: start.date)
        let exDateSet = Set(exDates.map { Int($0.timeIntervalSince1970) })

        var results: [Date] = []
        var emittedCount = 0
        var iterations = 0
        let maxIterations = 2000

        var cursor = start.date

        while iterations < maxIterations {
            iterations += 1

            let candidates: [Date]
            switch freq {
            case "DAILY":
                candidates = [cursor]
            case "WEEKLY":
                if byDaySpecs.isEmpty {
                    candidates = [cursor]
                } else {
                    guard let weekInterval = cal.dateInterval(of: .weekOfYear, for: cursor) else {
                        candidates = []
                        break
                    }
                    let targetWeekdays = Set(byDaySpecs.map(\.weekday))
                    var weekDates: [Date] = []
                    for dayOffset in 0..<7 {
                        guard let dayDate = cal.date(byAdding: .day, value: dayOffset, to: weekInterval.start) else { continue }
                        let wd = cal.component(.weekday, from: dayDate)
                        if targetWeekdays.contains(wd) {
                            var dc = cal.dateComponents([.year, .month, .day], from: dayDate)
                            dc.hour = baseTimeComps.hour
                            dc.minute = baseTimeComps.minute
                            dc.second = baseTimeComps.second
                            if let occ = cal.date(from: dc) {
                                weekDates.append(occ)
                            }
                        }
                    }
                    candidates = weekDates.sorted()
                }
            case "MONTHLY":
                let ym = cal.dateComponents([.year, .month], from: cursor)
                if !byMonthDays.isEmpty {
                    candidates = byMonthDays.compactMap { day -> Date? in
                        var dc = ym
                        dc.day = day
                        dc.hour = baseTimeComps.hour
                        dc.minute = baseTimeComps.minute
                        dc.second = baseTimeComps.second
                        guard let d = cal.date(from: dc),
                              cal.component(.month, from: d) == ym.month else { return nil }
                        return d
                    }.sorted()
                } else if !byDaySpecs.isEmpty {
                    candidates = monthlyByDayDates(
                        year: ym.year ?? 2000,
                        month: ym.month ?? 1,
                        specs: byDaySpecs,
                        timeComps: baseTimeComps,
                        calendar: cal
                    )
                } else {
                    candidates = [cursor]
                }
            case "YEARLY":
                candidates = [cursor]
            default:
                candidates = [cursor]
            }

            for candidate in candidates {
                if candidate < start.date { continue }
                if let untilDate, candidate > untilDate { return results }
                if candidate >= rangeEnd { return results }

                // RFC 5545: COUNT counts generated occurrences before EXDATE removal? Actually COUNT counts all valid instances in recurrence set including start, before EXDATE exclusion.
                emittedCount += 1
                let isExcluded = exDateSet.contains(Int(candidate.timeIntervalSince1970))
                if !isExcluded {
                    let occEnd = candidate.addingTimeInterval(duration)
                    if occEnd > rangeStart && candidate < rangeEnd {
                        results.append(candidate)
                    }
                }

                if let countLimit, emittedCount >= countLimit {
                    return results
                }
            }

            let stepComponent: Calendar.Component
            switch freq {
            case "DAILY": stepComponent = .day
            case "WEEKLY": stepComponent = .weekOfYear
            case "MONTHLY": stepComponent = .month
            case "YEARLY": stepComponent = .year
            default: return results
            }

            guard let nextCursor = cal.date(byAdding: stepComponent, value: interval, to: cursor) else {
                break
            }
            if nextCursor >= rangeEnd && nextCursor.addingTimeInterval(duration) >= rangeEnd {
                break
            }
            cursor = nextCursor
        }

        return results
    }

    private static func monthlyByDayDates(
        year: Int,
        month: Int,
        specs: [ByDaySpec],
        timeComps: DateComponents,
        calendar: Calendar
    ) -> [Date] {
        guard let monthStart = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let dayRange = calendar.range(of: .day, in: .month, for: monthStart) else {
            return []
        }

        var matched: [Date] = []
        for spec in specs {
            var daysWithWeekday: [Date] = []
            for day in dayRange {
                var dc = DateComponents(year: year, month: month, day: day)
                dc.hour = timeComps.hour
                dc.minute = timeComps.minute
                dc.second = timeComps.second
                if let date = calendar.date(from: dc), calendar.component(.weekday, from: date) == spec.weekday {
                    daysWithWeekday.append(date)
                }
            }
            if let ord = spec.ordinal {
                if ord > 0 && ord <= daysWithWeekday.count {
                    matched.append(daysWithWeekday[ord - 1])
                } else if ord < 0 && abs(ord) <= daysWithWeekday.count {
                    matched.append(daysWithWeekday[daysWithWeekday.count + ord])
                }
            } else {
                matched.append(contentsOf: daysWithWeekday)
            }
        }
        return matched.sorted()
    }

    private static func occurrenceKey(uid: String, start: Date) -> String {
        "\(uid)|\(Int(start.timeIntervalSince1970))"
    }

    // MARK: - Event Construction

    private static func buildCalendarEvent(
        raw: RawEvent,
        id: String,
        start: Date,
        end: Date,
        isAllDay: Bool,
        ownerEmail: String?
    ) -> CalendarEvent {
        let isCancelled = (raw.status == "CANCELLED")

        // Determine attendee response status without falsely marking events declined when a *different* guest declines.
        let responseStatus: AttendeeResponseStatus
        if let ownerEmail, !ownerEmail.isEmpty,
           let ownerAttendee = raw.attendees.first(where: { $0.email == ownerEmail }) {
            responseStatus = ownerAttendee.partStat
        } else {
            responseStatus = .unknown
        }

        let eventType = detectEventType(raw: raw)

        var conferenceEntries: [String] = []
        if let gc = raw.googleConference, !gc.isEmpty {
            conferenceEntries.append(gc)
        }
        if let urlProp = raw.url, !urlProp.isEmpty {
            conferenceEntries.append(urlProp)
        }

        let meetURL = MeetLinkExtractor.extractMeetURL(
            hangoutLink: nil,
            conferenceEntryPoints: conferenceEntries,
            location: raw.location,
            description: raw.description
        )

        return CalendarEvent(
            id: id,
            title: raw.summary.isEmpty ? "Untitled Meeting" : raw.summary,
            startDate: start,
            endDate: end,
            isAllDay: isAllDay,
            isCancelled: isCancelled,
            responseStatus: responseStatus,
            eventType: eventType,
            meetURL: meetURL,
            location: raw.location,
            calendarName: raw.calendarName
        )
    }

    private static func detectEventType(raw: RawEvent) -> CalendarEventType {
        if let type = raw.googleEventType {
            switch type {
            case "OUTOFOFFICE": return .outOfOffice
            case "WORKINGLOCATION": return .workingLocation
            case "FOCUSTIME": return .focusTime
            default: break
            }
        }

        let lowerTitle = raw.summary.trimmingCharacters(in: .whitespaces).lowercased()
        if lowerTitle == "out of office" || lowerTitle.hasPrefix("out of office:") || lowerTitle.hasPrefix("ooo:") || lowerTitle == "ooo" {
            return .outOfOffice
        }
        if lowerTitle.hasPrefix("working location:") || lowerTitle.hasPrefix("home") && lowerTitle.contains("working") {
            return .workingLocation
        }
        return .standard
    }
}

public final class ICSFeedProvider: CalendarProvider, @unchecked Sendable {
    public let sourceType: CalendarSourceType = .icsFeed
    private let secrets: SecretStoring
    private let session: URLSession
    private let ownerEmailProvider: @Sendable () -> String?

    public init(
        secrets: SecretStoring,
        session: URLSession = .shared,
        ownerEmailProvider: @escaping @Sendable () -> String? = { nil }
    ) {
        self.secrets = secrets
        self.session = session
        self.ownerEmailProvider = ownerEmailProvider
    }

    public func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        guard let rawURLString = secrets.get(.icsFeedURL)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURLString.isEmpty else {
            throw ProviderSyncError.invalidConfiguration("No secret .ics feed URL configured.")
        }

        let normalizedString: String
        if rawURLString.lowercased().hasPrefix("webcal://") {
            normalizedString = "https://" + rawURLString.dropFirst("webcal://".count)
        } else {
            normalizedString = rawURLString
        }

        guard let url = URL(string: normalizedString),
              url.scheme?.lowercased() == "https",
              url.host != nil else {
            throw ProviderSyncError.invalidConfiguration("Please provide a valid HTTPS (or webcal://) .ics feed URL.")
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("HIDBug/1.0", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw ProviderSyncError.networkError("Could not reach the .ics calendar feed.")
        }

        guard let http = response as? HTTPURLResponse else {
            throw ProviderSyncError.networkError("Invalid response from .ics calendar feed.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw ProviderSyncError.networkError("Calendar feed returned HTTP \(http.statusCode). Verify your secret .ics URL.")
        }

        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ProviderSyncError.invalidICS("Could not decode the .ics feed text.")
        }

        return try ICSParser.parse(
            text,
            rangeStart: start,
            rangeEnd: end,
            defaultTimeZone: .current,
            ownerEmail: ownerEmailProvider()
        )
    }
}
