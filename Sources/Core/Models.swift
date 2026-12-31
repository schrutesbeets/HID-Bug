import Foundation

public enum CalendarEventType: String, Codable, Sendable, Equatable {
    case standard
    case outOfOffice
    case workingLocation
    case focusTime
}

public enum AttendeeResponseStatus: String, Codable, Sendable, Equatable {
    case accepted
    case tentative
    case needsAction
    case declined
    case unknown
}

public struct CalendarEvent: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let isCancelled: Bool
    public let responseStatus: AttendeeResponseStatus
    public let eventType: CalendarEventType
    public let meetURL: URL?
    public let location: String?
    public let calendarName: String?

    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        isCancelled: Bool = false,
        responseStatus: AttendeeResponseStatus = .accepted,
        eventType: CalendarEventType = .standard,
        meetURL: URL? = nil,
        location: String? = nil,
        calendarName: String? = nil
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.isCancelled = isCancelled
        self.responseStatus = responseStatus
        self.eventType = eventType
        self.meetURL = meetURL
        self.location = location
        self.calendarName = calendarName
    }

    public var duration: TimeInterval {
        max(0, endDate.timeIntervalSince(startDate))
    }
}

public struct MeetingRules: Codable, Sendable, Equatable {
    public var excludeDeclined: Bool
    public var excludeAllDay: Bool
    public var excludeOutOfOffice: Bool
    public var excludeWorkingLocation: Bool
    public var breakThresholdMinutes: Int
    public var lateThresholdMinutes: Int

    public init(
        excludeDeclined: Bool = true,
        excludeAllDay: Bool = true,
        excludeOutOfOffice: Bool = true,
        excludeWorkingLocation: Bool = true,
        breakThresholdMinutes: Int = 15,
        lateThresholdMinutes: Int = 0
    ) {
        self.excludeDeclined = excludeDeclined
        self.excludeAllDay = excludeAllDay
        self.excludeOutOfOffice = excludeOutOfOffice
        self.excludeWorkingLocation = excludeWorkingLocation
        self.breakThresholdMinutes = max(1, breakThresholdMinutes)
        self.lateThresholdMinutes = max(0, lateThresholdMinutes)
    }
}

public struct MeetingRow: Identifiable, Sendable, Equatable {
    public var id: String { event.id }
    public let event: CalendarEvent
    public let index: Int
    public let isPast: Bool
    public let isActive: Bool
    public let isNext: Bool
    public let isLate: Bool
    public let hasOverlap: Bool
    public let isJoined: Bool

    public init(
        event: CalendarEvent,
        index: Int,
        isPast: Bool,
        isActive: Bool,
        isNext: Bool,
        isLate: Bool,
        hasOverlap: Bool,
        isJoined: Bool
    ) {
        self.event = event
        self.index = index
        self.isPast = isPast
        self.isActive = isActive
        self.isNext = isNext
        self.isLate = isLate
        self.hasOverlap = hasOverlap
        self.isJoined = isJoined
    }
}

public struct BreakSlot: Identifiable, Sendable, Equatable {
    public let id: String
    public let startDate: Date
    public let endDate: Date
    public let durationMinutes: Int
    public let isActive: Bool

    public init(
        id: String,
        startDate: Date,
        endDate: Date,
        durationMinutes: Int,
        isActive: Bool
    ) {
        self.id = id
        self.startDate = startDate
        self.endDate = endDate
        self.durationMinutes = durationMinutes
        self.isActive = isActive
    }
}

public enum AgendaItem: Identifiable, Sendable, Equatable {
    case meeting(MeetingRow)
    case breakSlot(BreakSlot)

    public var id: String {
        switch self {
        case .meeting(let row):
            return "m:\(row.id)"
        case .breakSlot(let slot):
            return "b:\(slot.id)"
        }
    }
}

public enum ProviderSyncError: Error, Sendable, Equatable, LocalizedError {
    case authRequired(String)
    case workspaceBlocked(String)
    case networkError(String)
    case invalidICS(String)
    case invalidConfiguration(String)
    case tokenRefreshFailed(String)

    public var userMessage: String {
        switch self {
        case .authRequired(let msg),
             .workspaceBlocked(let msg),
             .networkError(let msg),
             .invalidICS(let msg),
             .invalidConfiguration(let msg),
             .tokenRefreshFailed(let msg):
            return msg
        }
    }

    public var isWorkspaceBlock: Bool {
        if case .workspaceBlocked = self {
            return true
        }
        return false
    }

    public var isAuthRequired: Bool {
        switch self {
        case .authRequired, .tokenRefreshFailed:
            return true
        default:
            return false
        }
    }

    public var errorDescription: String? {
        userMessage
    }
}

public enum HUDState: Sendable, Equatable {
    case inMeeting(meeting: CalendarEvent, remaining: TimeInterval, isEndingSoon: Bool)
    case betweenMeetings(nextMeeting: CalendarEvent, remaining: TimeInterval)
    case onBreak(nextMeeting: CalendarEvent, remaining: TimeInterval, totalBreakMinutes: Int)
    case late(meeting: CalendarEvent, elapsed: TimeInterval)
    case overlap(activeMeetings: [CalendarEvent], remaining: TimeInterval)
    case doneForToday
    case noMeetings
    case error(ProviderSyncError)

    public var shortLabel: String {
        switch self {
        case .inMeeting(_, _, let isEndingSoon):
            return isEndingSoon ? "Ending soon" : "In meeting"
        case .betweenMeetings:
            return "Next up"
        case .onBreak(_, _, let mins):
            return "Break · \(mins)m"
        case .late:
            return "Running late"
        case .overlap(let active, _):
            return "Overlap (\(active.count))"
        case .doneForToday:
            return "Done for today"
        case .noMeetings:
            return "No meetings"
        case .error:
            return "Sync error"
        }
    }
}

public struct MeetingSnapshot: Sendable, Equatable {
    public let state: HUDState
    public let currentCount: Int
    public let totalCount: Int
    public let completedCount: Int
    public let agendaItems: [AgendaItem]
    public let countedMeetings: [CalendarEvent]
    public let timeZone: TimeZone
    public let evaluatedAt: Date

    public init(
        state: HUDState,
        currentCount: Int,
        totalCount: Int,
        completedCount: Int,
        agendaItems: [AgendaItem],
        countedMeetings: [CalendarEvent],
        timeZone: TimeZone,
        evaluatedAt: Date
    ) {
        self.state = state
        self.currentCount = currentCount
        self.totalCount = totalCount
        self.completedCount = completedCount
        self.agendaItems = agendaItems
        self.countedMeetings = countedMeetings
        self.timeZone = timeZone
        self.evaluatedAt = evaluatedAt
    }

    public var progressText: String {
        "\(currentCount)/\(totalCount)"
    }

    public var summaryText: String {
        if totalCount == 0 {
            return "No meetings today"
        }
        return "\(currentCount) of \(totalCount) meeting\(totalCount == 1 ? "" : "s")"
    }

    public static func empty(timeZone: TimeZone = .current, now: Date = Date()) -> MeetingSnapshot {
        MeetingSnapshot(
            state: .noMeetings,
            currentCount: 0,
            totalCount: 0,
            completedCount: 0,
            agendaItems: [],
            countedMeetings: [],
            timeZone: timeZone,
            evaluatedAt: now
        )
    }
}

public enum HUDMode: String, Sendable, Equatable {
    case compact
    case agenda
    case settings
}

public enum CalendarSourceType: String, Codable, CaseIterable, Identifiable, Sendable {
    case demo
    case googleWebSession
    case googleOAuth
    case icsFeed

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .demo:
            return "Demo Preview"
        case .googleWebSession:
            return "Google Calendar (Web)"
        case .googleOAuth:
            return "Google Calendar"
        case .icsFeed:
            return "ICS Feed"
        }
    }
}

public enum AppearanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case dark
    case light

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

public enum AccentPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case aubergine
    case slackBlue
    case emerald
    case coral
    case amber
    case indigo
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .aubergine: return "Aubergine"
        case .slackBlue: return "Cyan"
        case .emerald: return "Jade"
        case .coral: return "Raspberry"
        case .amber: return "Marigold"
        case .indigo: return "Indigo"
        case .custom: return "Custom"
        }
    }

    public var hexDark: String {
        switch self {
        case .aubergine: return "#B86BD6"
        case .slackBlue: return "#36C5F0"
        case .emerald: return "#2EB67D"
        case .coral: return "#E01E5A"
        case .amber: return "#ECB22E"
        case .indigo: return "#7C83FD"
        case .custom: return "#B86BD6"
        }
    }

    public var hexLight: String {
        switch self {
        case .aubergine: return "#611F69"
        case .slackBlue: return "#1264A3"
        case .emerald: return "#007A5A"
        case .coral: return "#C4184E"
        case .amber: return "#B87503"
        case .indigo: return "#4B52C7"
        case .custom: return "#611F69"
        }
    }

    public static var presetCases: [AccentPreset] {
        allCases.filter { $0 != .custom }
    }
}

public enum SyncCadence: Int, Codable, CaseIterable, Identifiable, Sendable {
    case oneMinute = 60
    case twoMinutes = 120
    case fiveMinutes = 300
    case tenMinutes = 600
    case fifteenMinutes = 900

    public var id: Int { rawValue }

    public var interval: TimeInterval { TimeInterval(rawValue) }

    public var displayName: String {
        switch self {
        case .oneMinute: return "Every 1 min"
        case .twoMinutes: return "Every 2 min"
        case .fiveMinutes: return "Every 5 min"
        case .tenMinutes: return "Every 10 min"
        case .fifteenMinutes: return "Every 15 min"
        }
    }
}

public enum DurationFormatter {
    /// Formats a remaining countdown using ceil so `0:00.4` renders as `00:01` rather than prematurely showing `00:00`.
    public static func formatCountdown(_ interval: TimeInterval) -> String {
        let clamped = max(0, interval)
        let totalSeconds = Int(ceil(clamped))
        if totalSeconds >= 3600 {
            let hours = totalSeconds / 3600
            let minutes = (totalSeconds % 3600) / 60
            return String(format: "%dh %02dm", hours, minutes)
        }
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// Formats elapsed late duration as `+MM:SS` (minimum `+00:01`).
    public static func formatLate(_ elapsed: TimeInterval) -> String {
        let totalSeconds = max(1, Int(ceil(elapsed)))
        if totalSeconds >= 3600 {
            let hours = totalSeconds / 3600
            let minutes = (totalSeconds % 3600) / 60
            return String(format: "+%dh %02dm", hours, minutes)
        }
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "+%02d:%02d", minutes, seconds)
    }
}
