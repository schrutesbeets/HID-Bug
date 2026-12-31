import HIDBugCore
import SwiftUI

public struct CompactPillView: View {
    @ObservedObject var viewModel: HUDViewModel
    let palette: ThemePalette

    @State private var isHovered = false
    @State private var isPowerHovered = false

    public init(viewModel: HUDViewModel, palette: ThemePalette) {
        self.viewModel = viewModel
        self.palette = palette
    }

    public var body: some View {
        let snapshot = viewModel.snapshot
        let statusColor = palette.statusColor(for: snapshot.state)

        HStack(spacing: 0) {
            HStack(spacing: 5) {
                statusGlyph(for: snapshot.state, color: statusColor)

                if shouldShowCounter(for: snapshot.state) {
                    Text(snapshot.progressText)
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                primaryMetricText(for: snapshot.state, color: statusColor)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .lineLimit(1)

                Button {
                    viewModel.quitApp()
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isPowerHovered ? palette.error : .secondary)
                        .frame(width: 20, height: 20)
                        .background(
                            Circle()
                                .fill(isPowerHovered ? palette.error.opacity(palette.isDark ? 0.2 : 0.14) : Color.clear)
                        )
                        .animation(.easeInOut(duration: 0.12), value: isPowerHovered)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { isPowerHovered = $0 }
                .help("Quit HID Bug")
            }
        }
        .padding(.leading, 11)
        .padding(.trailing, 6)
        .frame(height: 32)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
                if tintStrength(for: snapshot.state) > 0 {
                    statusColor.opacity(tintStrength(for: snapshot.state))
                }
            }
        }
        .clipShape(Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    borderColor(for: snapshot.state, statusColor: statusColor),
                    lineWidth: isEmphasized(snapshot.state) ? 1.25 : 1.0
                )
        }
        .contentShape(Capsule())
        .onHover { hovering in
            // Subtle border hover tint only — strictly NO hover-to-expand
            isHovered = hovering
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription(snapshot: snapshot))
        .accessibilityHint("Click to expand agenda, or drag to reposition")
    }

    @ViewBuilder
    private func statusGlyph(for state: HUDState, color: Color) -> some View {
        switch state {
        case .late:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(color)
        case .overlap:
            Image(systemName: "square.on.square")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(color)
        case .onBreak:
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(color)
        case .doneForToday:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
        case .error:
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(color)
        case .inMeeting, .betweenMeetings, .noMeetings:
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
        }
    }

    private func primaryMetricText(for state: HUDState, color: Color) -> Text {
        switch state {
        case .inMeeting(_, let remaining, let isEndingSoon):
            return Text(DurationFormatter.formatCountdown(remaining))
                .foregroundStyle(isEndingSoon ? color : .primary)
        case .betweenMeetings(_, let remaining):
            return Text(DurationFormatter.formatCountdown(remaining))
                .foregroundStyle(.primary)
        case .onBreak(_, let remaining, _):
            return Text(DurationFormatter.formatCountdown(remaining))
                .foregroundStyle(color)
        case .late(_, let elapsed):
            return Text(DurationFormatter.formatLate(elapsed))
                .foregroundStyle(color)
        case .overlap(_, let remaining):
            return Text(DurationFormatter.formatCountdown(remaining))
                .foregroundStyle(color)
        case .doneForToday:
            return Text("Done")
                .foregroundStyle(color)
        case .noMeetings:
            return Text("Clear")
                .foregroundStyle(.secondary)
        case .error:
            return Text("Sync!")
                .foregroundStyle(color)
        }
    }

    private func shouldShowCounter(for state: HUDState) -> Bool {
        switch state {
        case .noMeetings:
            return false
        case .error:
            return viewModel.snapshot.totalCount > 0
        default:
            return true
        }
    }

    private func isEmphasized(_ state: HUDState) -> Bool {
        switch state {
        case .inMeeting(_, _, let endingSoon): return endingSoon
        case .late, .overlap, .error: return true
        default: return false
        }
    }

    private func tintStrength(for state: HUDState) -> Double {
        let base: Double = palette.isDark ? 0.16 : 0.12
        switch state {
        case .late, .error: return base
        case .overlap: return base * 0.85
        case .inMeeting(_, _, let endingSoon): return endingSoon ? base * 0.8 : 0.0
        case .onBreak: return base * 0.45
        default: return 0.0
        }
    }

    private func borderColor(for state: HUDState, statusColor: Color) -> Color {
        if isEmphasized(state) {
            return statusColor.opacity(palette.isDark ? 0.72 : 0.65)
        }
        if isHovered {
            return palette.accent.opacity(palette.isDark ? 0.62 : 0.52)
        }
        return palette.pillBorder
    }

    private func accessibilityDescription(snapshot: MeetingSnapshot) -> String {
        "\(snapshot.progressText), \(snapshot.state.shortLabel)"
    }
}
