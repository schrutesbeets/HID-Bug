import Foundation

public enum MeetingEngine {
    public struct BusyBlock: Sendable, Equatable {
        public let start: Date
        public let end: Date
        public let memberIndices: [Int]
    }

    /// Pure evaluation of today's meetings and current HUD state.
    public static func evaluate(
        events: [CalendarEvent],
        now: Date,
        timeZone: TimeZone,
        rules: MeetingRules,
        joinedMeetingIDs: Set<String> = [],
        lateGraceWindow: TimeInterval = 600
    ) -> MeetingSnapshot {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let dayStart = calendar.startOfDay(for: now)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
            return .empty(timeZone: timeZone, now: now)
        }

        // 1 & 2. Keep valid intervals overlapping today [dayStart, dayEnd)
        let counted = events
            .filter { event in
                guard event.endDate > event.startDate else { return false }
                guard event.endDate > dayStart && event.startDate < dayEnd else { return false }
                // 3. Apply meeting filter rules
                if event.isCancelled { return false }
                if rules.excludeDeclined && event.responseStatus == .declined { return false }
                if rules.excludeAllDay && event.isAllDay { return false }
                if rules.excludeOutOfOffice && event.eventType == .outOfOffice { return false }
                if rules.excludeWorkingLocation && event.eventType == .workingLocation { return false }
                return true
            }
            // 4. Deterministic chronological ordering
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                if lhs.endDate != rhs.endDate { return lhs.endDate < rhs.endDate }
                if lhs.title != rhs.title { return lhs.title < rhs.title }
                return lhs.id < rhs.id
            }

        guard !counted.isEmpty else {
            return MeetingSnapshot(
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

        // 5. Per-meeting overlap detection (strict inequality: touching back-to-back does not overlap)
        var overlapFlags = Array(repeating: false, count: counted.count)
        for i in 0..<counted.count {
            for j in (i + 1)..<counted.count {
                if counted[j].startDate < counted[i].endDate && counted[i].startDate < counted[j].endDate {
                    overlapFlags[i] = true
                    overlapFlags[j] = true
                } else if counted[j].startDate >= counted[i].endDate {
                    break
                }
            }
        }

        // 6. Merge overlapping/touching busy blocks
        var mergedBlocks: [BusyBlock] = []
        for (idx, event) in counted.enumerated() {
            if let last = mergedBlocks.last, event.startDate <= last.end {
                let newEnd = max(last.end, event.endDate)
                mergedBlocks[mergedBlocks.count - 1] = BusyBlock(
                    start: last.start,
                    end: newEnd,
                    memberIndices: last.memberIndices + [idx]
                )
            } else {
                mergedBlocks.append(
                    BusyBlock(
                        start: event.startDate,
                        end: event.endDate,
                        memberIndices: [idx]
                    )
                )
            }
        }

        // Active & next calculations
        let activeMeetings = counted.filter { $0.startDate <= now && now < $0.endDate }
        let activeIDs = Set(activeMeetings.map(\.id))
        let nextMeeting = counted.first(where: { $0.startDate > now })

        // 8. Progress counter (monotonic 0/N -> N/N)
        let totalCount = counted.count
        let completedCount = counted.filter { $0.endDate <= now }.count
        let currentCount = counted.filter { $0.startDate <= now }.count

        // 9. Determine HUD state
        let lateThreshold = TimeInterval(max(0, rules.lateThresholdMinutes) * 60)
        let breakThreshold = TimeInterval(max(1, rules.breakThresholdMinutes) * 60)
        let state: HUDState
        var lateMeetingID: String?

        if activeMeetings.count >= 2 {
            let earliestEnd = activeMeetings.map(\.endDate).min() ?? now
            let remaining = max(0, earliestEnd.timeIntervalSince(now))
            state = .overlap(activeMeetings: activeMeetings, remaining: remaining)
        } else if let active = activeMeetings.first {
            let elapsed = now.timeIntervalSince(active.startDate)
            if !joinedMeetingIDs.contains(active.id)
                && elapsed > lateThreshold
                && elapsed <= lateThreshold + lateGraceWindow
            {
                lateMeetingID = active.id
                state = .late(meeting: active, elapsed: elapsed)
            } else {
                let remaining = max(0, active.endDate.timeIntervalSince(now))
                state = .inMeeting(
                    meeting: active,
                    remaining: remaining,
                    isEndingSoon: remaining <= 120
                )
            }
        } else if let upcoming = nextMeeting {
            let remaining = max(0, upcoming.startDate.timeIntervalSince(now))
            if let prevBlock = mergedBlocks.last(where: { $0.end <= now }) {
                let gapSeconds = upcoming.startDate.timeIntervalSince(prevBlock.end)
                if gapSeconds >= breakThreshold {
                    state = .onBreak(
                        nextMeeting: upcoming,
                        remaining: remaining,
                        totalBreakMinutes: Int(gapSeconds / 60)
                    )
                } else {
                    state = .betweenMeetings(nextMeeting: upcoming, remaining: remaining)
                }
            } else {
                state = .betweenMeetings(nextMeeting: upcoming, remaining: remaining)
            }
        } else {
            state = .doneForToday
        }

        // 7. Build interleaved chronological agenda items with inline Break chips
        var agendaItems: [AgendaItem] = []
        agendaItems.reserveCapacity(counted.count + mergedBlocks.count)

        for (blockIdx, block) in mergedBlocks.enumerated() {
            for meetingIdx in block.memberIndices {
                let event = counted[meetingIdx]
                let row = MeetingRow(
                    event: event,
                    index: meetingIdx + 1,
                    isPast: event.endDate <= now,
                    isActive: activeIDs.contains(event.id),
                    isNext: nextMeeting?.id == event.id && activeMeetings.isEmpty,
                    isLate: lateMeetingID == event.id,
                    hasOverlap: overlapFlags[meetingIdx],
                    isJoined: joinedMeetingIDs.contains(event.id)
                )
                agendaItems.append(.meeting(row))
            }

            if blockIdx + 1 < mergedBlocks.count {
                let nextBlock = mergedBlocks[blockIdx + 1]
                let gapSeconds = nextBlock.start.timeIntervalSince(block.end)
                if gapSeconds >= breakThreshold {
                    let durationMinutes = Int(gapSeconds / 60)
                    let breakSlot = BreakSlot(
                        id: "\(Int(block.end.timeIntervalSince1970))-\(Int(nextBlock.start.timeIntervalSince1970))",
                        startDate: block.end,
                        endDate: nextBlock.start,
                        durationMinutes: durationMinutes,
                        isActive: block.end <= now && now < nextBlock.start
                    )
                    agendaItems.append(.breakSlot(breakSlot))
                }
            }
        }

        return MeetingSnapshot(
            state: state,
            currentCount: currentCount,
            totalCount: totalCount,
            completedCount: completedCount,
            agendaItems: agendaItems,
            countedMeetings: counted,
            timeZone: timeZone,
            evaluatedAt: now
        )
    }

    /// Returns the calendar day key (`YYYY-MM-DD`) in the given timezone for midnight rollover detection.
    public static func dayKey(for date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            comps.year ?? 0,
            comps.month ?? 0,
            comps.day ?? 0
        )
    }
}
