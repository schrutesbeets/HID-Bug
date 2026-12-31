import CoreGraphics
import Foundation

@MainActor
public final class SettingsStore: ObservableObject {
    private enum Keys {
        static let hideFromScreenSharing = "hideFromScreenSharing"
        static let appearanceMode = "appearanceMode"
        static let accentPreset = "accentPreset"
        static let customAccentHex = "customAccentHex"
        static let calendarSource = "calendarSource"
        static let excludeDeclined = "excludeDeclined"
        static let excludeAllDay = "excludeAllDay"
        static let excludeOutOfOffice = "excludeOutOfOffice"
        static let excludeWorkingLocation = "excludeWorkingLocation"
        static let breakThresholdMinutes = "breakThresholdMinutes"
        static let lateThresholdMinutes = "lateThresholdMinutes"
        static let syncCadence = "syncCadence"
        static let icsOwnerEmail = "icsOwnerEmail"
        static let hudOriginX = "hudOriginX"
        static let hudOriginY = "hudOriginY"
    }

    private let defaults: UserDefaults

    @Published public var hideFromScreenSharing: Bool {
        didSet { defaults.set(hideFromScreenSharing, forKey: Keys.hideFromScreenSharing) }
    }

    @Published public var appearanceMode: AppearanceMode {
        didSet { defaults.set(appearanceMode.rawValue, forKey: Keys.appearanceMode) }
    }

    @Published public var accentPreset: AccentPreset {
        didSet { defaults.set(accentPreset.rawValue, forKey: Keys.accentPreset) }
    }

    @Published public var customAccentHex: String {
        didSet { defaults.set(customAccentHex, forKey: Keys.customAccentHex) }
    }

    @Published public var calendarSource: CalendarSourceType {
        didSet { defaults.set(calendarSource.rawValue, forKey: Keys.calendarSource) }
    }

    @Published public var rules: MeetingRules {
        didSet {
            defaults.set(rules.excludeDeclined, forKey: Keys.excludeDeclined)
            defaults.set(rules.excludeAllDay, forKey: Keys.excludeAllDay)
            defaults.set(rules.excludeOutOfOffice, forKey: Keys.excludeOutOfOffice)
            defaults.set(rules.excludeWorkingLocation, forKey: Keys.excludeWorkingLocation)
            defaults.set(rules.breakThresholdMinutes, forKey: Keys.breakThresholdMinutes)
            defaults.set(rules.lateThresholdMinutes, forKey: Keys.lateThresholdMinutes)
        }
    }

    @Published public var syncCadence: SyncCadence {
        didSet { defaults.set(syncCadence.rawValue, forKey: Keys.syncCadence) }
    }

    @Published public var icsOwnerEmail: String {
        didSet { defaults.set(icsOwnerEmail, forKey: Keys.icsOwnerEmail) }
    }

    @Published public var savedHUDOrigin: CGPoint? {
        didSet {
            if let point = savedHUDOrigin {
                defaults.set(Double(point.x), forKey: Keys.hudOriginX)
                defaults.set(Double(point.y), forKey: Keys.hudOriginY)
            } else {
                defaults.removeObject(forKey: Keys.hudOriginX)
                defaults.removeObject(forKey: Keys.hudOriginY)
            }
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if defaults.object(forKey: Keys.hideFromScreenSharing) != nil {
            self.hideFromScreenSharing = defaults.bool(forKey: Keys.hideFromScreenSharing)
        } else {
            self.hideFromScreenSharing = true
        }

        if let raw = defaults.string(forKey: Keys.appearanceMode),
           let mode = AppearanceMode(rawValue: raw) {
            self.appearanceMode = mode
        } else {
            self.appearanceMode = .system
        }

        if let raw = defaults.string(forKey: Keys.accentPreset),
           let preset = AccentPreset(rawValue: raw) {
            self.accentPreset = preset
        } else {
            self.accentPreset = .aubergine
        }

        self.customAccentHex = defaults.string(forKey: Keys.customAccentHex) ?? "#611F69"

        if let raw = defaults.string(forKey: Keys.calendarSource),
           let source = CalendarSourceType(rawValue: raw) {
            self.calendarSource = source
        } else {
            self.calendarSource = .demo
        }

        let excludeDeclined = defaults.object(forKey: Keys.excludeDeclined) != nil
            ? defaults.bool(forKey: Keys.excludeDeclined)
            : true
        let excludeAllDay = defaults.object(forKey: Keys.excludeAllDay) != nil
            ? defaults.bool(forKey: Keys.excludeAllDay)
            : true
        let excludeOOO = defaults.object(forKey: Keys.excludeOutOfOffice) != nil
            ? defaults.bool(forKey: Keys.excludeOutOfOffice)
            : true
        let excludeWorkingLoc = defaults.object(forKey: Keys.excludeWorkingLocation) != nil
            ? defaults.bool(forKey: Keys.excludeWorkingLocation)
            : true
        let breakThreshold = defaults.object(forKey: Keys.breakThresholdMinutes) != nil
            ? max(1, defaults.integer(forKey: Keys.breakThresholdMinutes))
            : 15
        let lateThreshold = defaults.object(forKey: Keys.lateThresholdMinutes) != nil
            ? max(0, defaults.integer(forKey: Keys.lateThresholdMinutes))
            : 0

        self.rules = MeetingRules(
            excludeDeclined: excludeDeclined,
            excludeAllDay: excludeAllDay,
            excludeOutOfOffice: excludeOOO,
            excludeWorkingLocation: excludeWorkingLoc,
            breakThresholdMinutes: breakThreshold,
            lateThresholdMinutes: lateThreshold
        )

        if defaults.object(forKey: Keys.syncCadence) != nil,
           let cadence = SyncCadence(rawValue: defaults.integer(forKey: Keys.syncCadence)) {
            self.syncCadence = cadence
        } else {
            self.syncCadence = .fiveMinutes
        }

        self.icsOwnerEmail = defaults.string(forKey: Keys.icsOwnerEmail) ?? ""

        if defaults.object(forKey: Keys.hudOriginX) != nil,
           defaults.object(forKey: Keys.hudOriginY) != nil {
            self.savedHUDOrigin = CGPoint(
                x: defaults.double(forKey: Keys.hudOriginX),
                y: defaults.double(forKey: Keys.hudOriginY)
            )
        } else {
            self.savedHUDOrigin = nil
        }
    }

    public func resetHUDPosition() {
        savedHUDOrigin = nil
    }
}
