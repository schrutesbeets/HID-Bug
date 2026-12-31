import AppKit
import HIDBugCore
import SwiftUI

public extension Color {
    init(hex: String) {
        let cleaned = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")

        var rgb: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&rgb) else {
            self = Color(red: 0.48, green: 0.25, blue: 0.62)
            return
        }

        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((rgb >> 16) & 0xFF) / 255.0
            g = Double((rgb >> 8) & 0xFF) / 255.0
            b = Double(rgb & 0xFF) / 255.0
        } else {
            r = 0.48; g = 0.25; b = 0.62
        }
        self = Color(red: r, green: g, blue: b)
    }

    func toHexString() -> String {
        let nsColor = NSColor(self).usingColorSpace(.sRGB) ?? NSColor(red: 0.38, green: 0.12, blue: 0.41, alpha: 1.0)
        let r = Int(round(max(0, min(1, nsColor.redComponent)) * 255))
        let g = Int(round(max(0, min(1, nsColor.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, nsColor.blueComponent)) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

public struct ThemePalette: Sendable {
    public let colorScheme: ColorScheme
    public let accent: Color

    public init(colorScheme: ColorScheme, preset: AccentPreset, customHex: String) {
        self.colorScheme = colorScheme
        switch preset {
        case .custom:
            self.accent = Color(hex: customHex)
        default:
            self.accent = Color(hex: colorScheme == .dark ? preset.hexDark : preset.hexLight)
        }
    }

    public var isDark: Bool { colorScheme == .dark }

    // Surface & border tokens
    public var surfaceScrim: Color {
        isDark ? Color(hex: "#15161A").opacity(0.80) : Color(hex: "#F8F9FB").opacity(0.84)
    }

    public var pillScrim: Color {
        isDark ? Color(hex: "#15161A").opacity(0.82) : Color(hex: "#F8F9FB").opacity(0.86)
    }

    public var pillBorder: Color {
        isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.16)
    }

    public var panelBorder: Color {
        isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.14)
    }

    public var cardBackground: Color {
        isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.045)
    }

    public var cardHoverBackground: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
    }

    public var subtleDivider: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.10)
    }

    // Status tokens
    public var inMeeting: Color { isDark ? Color(hex: "#2EB67D") : Color(hex: "#007A5A") }
    public var endingSoon: Color { isDark ? Color(hex: "#F5B82E") : Color(hex: "#C07A00") }
    public var onBreak: Color { isDark ? Color(hex: "#56D3F7") : Color(hex: "#0B7FA6") }
    public var late: Color { isDark ? Color(hex: "#FF5C75") : Color(hex: "#C81E45") }
    public var overlap: Color { isDark ? Color(hex: "#FF8A4C") : Color(hex: "#C24E12") }
    public var done: Color { isDark ? Color(hex: "#78D6A7") : Color(hex: "#197A4D") }
    public var error: Color { isDark ? Color(hex: "#FF6B6B") : Color(hex: "#C62828") }

    public func statusColor(for state: HUDState) -> Color {
        switch state {
        case .inMeeting(_, _, let isEndingSoon):
            return isEndingSoon ? endingSoon : inMeeting
        case .betweenMeetings:
            return accent
        case .onBreak:
            return onBreak
        case .late:
            return late
        case .overlap:
            return overlap
        case .doneForToday:
            return done
        case .noMeetings:
            return .secondary
        case .error:
            return error
        }
    }
}

public struct VisualEffectBackground: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.wantsLayer = true
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

public struct HUDSurfaceBackground: View {
    public let palette: ThemePalette
    public let isPill: Bool

    public init(palette: ThemePalette, isPill: Bool = false) {
        self.palette = palette
        self.isPill = isPill
    }

    public var body: some View {
        ZStack {
            VisualEffectBackground(material: .popover, blendingMode: .behindWindow)
            isPill ? palette.pillScrim : palette.surfaceScrim
        }
    }
}

public enum TimeZoneFormatter {
    public static func badgeText(for timeZone: TimeZone, at date: Date = Date()) -> String {
        let abbr = timeZone.abbreviation(for: date) ?? "TZ"
        let shortName = timeZone.identifier.components(separatedBy: "/").last?
            .replacingOccurrences(of: "_", with: " ") ?? timeZone.identifier
        return "\(abbr) · \(shortName)"
    }

    public static func offsetText(for timeZone: TimeZone, at date: Date = Date()) -> String {
        let seconds = timeZone.secondsFromGMT(for: date)
        let sign = seconds >= 0 ? "+" : "-"
        let absSeconds = abs(seconds)
        let hours = absSeconds / 3600
        let minutes = (absSeconds % 3600) / 60
        if minutes == 0 {
            return "GMT\(sign)\(hours)"
        }
        return String(format: "GMT%@%d:%02d", sign, hours, minutes)
    }

    public static func timeString(for date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
    }

    public static func timeRangeString(from startDate: Date, to endDate: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let startIsAM = calendar.component(.hour, from: startDate) < 12
        let endIsAM = calendar.component(.hour, from: endDate) < 12

        let endFormatter = DateFormatter()
        endFormatter.locale = Locale(identifier: "en_US_POSIX")
        endFormatter.timeZone = timeZone
        endFormatter.dateFormat = "h:mm a"

        let startFormatter = DateFormatter()
        startFormatter.locale = Locale(identifier: "en_US_POSIX")
        startFormatter.timeZone = timeZone
        startFormatter.dateFormat = (startIsAM == endIsAM) ? "h:mm" : "h:mm a"

        return "\(startFormatter.string(from: startDate))–\(endFormatter.string(from: endDate))"
    }

    public static func headerDateString(for date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEE, MMM d"
        return formatter.string(from: date)
    }
}
