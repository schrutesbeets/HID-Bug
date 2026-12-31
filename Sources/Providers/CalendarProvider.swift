import Foundation
import HIDBugCore

public protocol CalendarProvider: Sendable {
    var sourceType: CalendarSourceType { get }
    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent]
}

public final class DemoCalendarProvider: CalendarProvider {
    public let sourceType: CalendarSourceType = .demo
    private let anchorDate: Date?

    public init(anchorDate: Date? = nil) {
        self.anchorDate = anchorDate
    }

    public func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        DemoDataGenerator.generateEvents(around: anchorDate ?? Date(), timeZone: .current)
    }
}
