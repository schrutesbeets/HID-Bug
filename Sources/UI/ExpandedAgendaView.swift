import HIDBugCore
import SwiftUI

public struct ExpandedAgendaView: View {
    @ObservedObject var viewModel: HUDViewModel
    let palette: ThemePalette

    public init(viewModel: HUDViewModel, palette: ThemePalette) {
        self.viewModel = viewModel
        self.palette = palette
    }

    public var body: some View {
        let snapshot = viewModel.snapshot
        let statusColor = palette.statusColor(for: snapshot.state)

        VStack(spacing: 0) {
            headerBar(snapshot: snapshot)

            Divider().overlay(palette.subtleDivider)

            summaryStrip(snapshot: snapshot, statusColor: statusColor)

            if let error = viewModel.syncError {
                errorBanner(error)
            }

            Divider().overlay(palette.subtleDivider)

            agendaList(snapshot: snapshot)

            Divider().overlay(palette.subtleDivider)

            footerBar
        }
        .background(HUDSurfaceBackground(palette: palette))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.panelBorder, lineWidth: 1)
        }
    }

    private func headerBar(snapshot: MeetingSnapshot) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(TimeZoneFormatter.headerDateString(for: snapshot.evaluatedAt, timeZone: viewModel.timeZone))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)

                HStack(spacing: 4) {
                    Image(systemName: "globe")
                        .font(.system(size: 9))
                    Text(TimeZoneFormatter.badgeText(for: viewModel.timeZone, at: snapshot.evaluatedAt))
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button {
                Task { await viewModel.syncNow() }
            } label: {
                Group {
                    if viewModel.isSyncing {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Refresh calendar")
            .disabled(viewModel.isSyncing)

            Button {
                viewModel.openSettings()
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Settings")

            Button {
                viewModel.collapse()
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Collapse to pill (Esc)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func summaryStrip(snapshot: MeetingSnapshot, statusColor: Color) -> some View {
        HStack(spacing: 8) {
            Text(snapshot.summaryText)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()

            if viewModel.settings.calendarSource == .demo {
                Text("DEMO")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(palette.accent.opacity(0.18))
                    .foregroundStyle(palette.accent)
                    .clipShape(Capsule())
            }

            Spacer()

            HStack(spacing: 4) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
                Text(snapshot.state.shortLabel)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(statusColor)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(statusColor.opacity(palette.isDark ? 0.16 : 0.11))
            .clipShape(Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func errorBanner(_ error: ProviderSyncError) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: error.isWorkspaceBlock ? "building.2.crop.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.error)
                Text(error.userMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                if viewModel.settings.calendarSource == .googleWebSession && error.isAuthRequired {
                    Button {
                        viewModel.openGoogleWebSignIn()
                    } label: {
                        Label("Sign In", systemImage: "globe")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .controlSize(.small)
                } else if error.isWorkspaceBlock {
                    Button {
                        viewModel.switchToICSFallback()
                    } label: {
                        Label("Switch to ICS Feed", systemImage: "link.badge.plus")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .controlSize(.small)
                }

                Button("Retry") {
                    Task { await viewModel.syncNow() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Settings") {
                    viewModel.openSettings()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.error.opacity(palette.isDark ? 0.15 : 0.09))
        .overlay(alignment: .bottom) {
            Divider().overlay(palette.error.opacity(0.28))
        }
    }

    private func agendaList(snapshot: MeetingSnapshot) -> some View {
        Group {
            if snapshot.agendaItems.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: viewModel.syncError == nil ? "calendar.badge.checkmark" : "calendar.badge.exclamationmark")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(viewModel.syncError == nil ? "No meetings left on the books today" : "Unable to load today's meetings")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    if viewModel.settings.calendarSource == .demo {
                        Button("Connect Calendar") {
                            viewModel.openSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(snapshot.agendaItems) { item in
                            switch item {
                            case .meeting(let row):
                                meetingRowView(row)
                            case .breakSlot(let slot):
                                breakChipView(slot)
                            }
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func meetingRowView(_ row: MeetingRow) -> some View {
        let stripeColor: Color = {
            if row.isLate { return palette.late }
            if row.isActive && row.hasOverlap { return palette.overlap }
            if row.isActive { return palette.inMeeting }
            if row.isNext { return palette.accent }
            if row.isPast { return .secondary.opacity(0.35) }
            return palette.accent.opacity(0.55)
        }()

        let showJoin = row.event.meetURL != nil && !row.isPast

        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(stripeColor)
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(timeRange(for: row.event))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    if row.isLate {
                        tagPill("LATE", color: palette.late)
                    } else if row.isActive {
                        tagPill("NOW", color: row.hasOverlap ? palette.overlap : palette.inMeeting)
                    } else if row.isNext {
                        tagPill("NEXT", color: palette.accent)
                    }

                    if row.hasOverlap {
                        tagPill("OVERLAP", color: palette.overlap)
                    }
                }

                Text(row.event.title)
                    .font(.system(size: 12.5, weight: row.isActive || row.isNext ? .semibold : .regular))
                    .foregroundStyle(row.isPast ? .secondary : .primary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if row.isLate {
                Button("I'm in") {
                    viewModel.markJoined(row.event)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Dismiss late alert for this meeting")
            }

            if showJoin {
                Button {
                    viewModel.joinMeeting(row.event)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "video.fill")
                            .font(.system(size: 9))
                        Text("Join")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(row.isActive || row.isLate ? Color.white : (palette.isDark ? Color.white.opacity(0.92) : palette.accent))
                    .background(
                        row.isActive || row.isLate
                            ? (row.isLate ? palette.late : palette.accent)
                            : palette.accent.opacity(palette.isDark ? 0.24 : 0.15)
                    )
                    .clipShape(Capsule())
                    .overlay {
                        if !(row.isActive || row.isLate) {
                            Capsule()
                                .strokeBorder(palette.accent.opacity(palette.isDark ? 0.35 : 0.25), lineWidth: 0.75)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help("Join Google Meet")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(row.isActive ? stripeColor.opacity(palette.isDark ? 0.14 : 0.09) : palette.cardBackground)
        )
        .overlay {
            if row.isActive || row.isLate {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(stripeColor.opacity(0.45), lineWidth: 1)
            }
        }
        .opacity(row.isPast ? 0.78 : 1.0)
    }

    private func breakChipView(_ slot: BreakSlot) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: 9.5))
                .foregroundStyle(palette.onBreak)
            Text("\(slot.durationMinutes)m break")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.onBreak)
            Text("· \(TimeZoneFormatter.timeString(for: slot.startDate, timeZone: viewModel.timeZone))–\(TimeZoneFormatter.timeString(for: slot.endDate, timeZone: viewModel.timeZone))")
                .font(.system(size: 10.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.primary.opacity(0.75))
            Spacer()
            if slot.isActive {
                tagPill("NOW", color: palette.onBreak)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(palette.onBreak.opacity(palette.isDark ? 0.17 : 0.11))
        .clipShape(Capsule())
        .overlay {
            Capsule()
                .strokeBorder(palette.onBreak.opacity(slot.isActive ? 0.5 : 0.30), lineWidth: 1)
        }
    }

    private func tagPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: .bold))
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1.5)
            .foregroundStyle(color)
            .background(color.opacity(palette.isDark ? 0.2 : 0.14))
            .clipShape(Capsule())
    }

    private var footerBar: some View {
        HStack(spacing: 6) {
            Text(viewModel.settings.calendarSource.displayName)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)

            if let synced = viewModel.lastSyncedAt {
                Text("· Synced \(TimeZoneFormatter.timeString(for: synced, timeZone: viewModel.timeZone))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 3) {
                Image(systemName: viewModel.settings.hideFromScreenSharing ? "eye.slash.fill" : "eye")
                    .font(.system(size: 9.5))
                Text(viewModel.settings.hideFromScreenSharing ? "Hidden" : "Visible")
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(viewModel.settings.hideFromScreenSharing ? palette.inMeeting : .secondary)
            .help("Screen-sharing stealth state (toggle in Settings)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func timeRange(for event: CalendarEvent) -> String {
        let start = TimeZoneFormatter.timeString(for: event.startDate, timeZone: viewModel.timeZone)
        let end = TimeZoneFormatter.timeString(for: event.endDate, timeZone: viewModel.timeZone)
        return "\(start)–\(end)"
    }
}
