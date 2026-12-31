import AppKit
import Combine
import Foundation
import HIDBugCore
import HIDBugProviders

@MainActor
public final class HUDViewModel: ObservableObject {
    public let settings: SettingsStore
    public let secrets: SecretStoring

    @Published public private(set) var mode: HUDMode = .compact
    @Published public private(set) var snapshot: MeetingSnapshot
    @Published public private(set) var syncError: ProviderSyncError?
    @Published public private(set) var isSyncing: Bool = false
    @Published public private(set) var isAuthenticating: Bool = false
    @Published public private(set) var lastSyncedAt: Date?
    @Published public private(set) var timeZone: TimeZone = .current
    @Published public private(set) var joinedMeetingIDs: Set<String> = []
    @Published public var settingsFocusICS: Bool = false
    @Published public var settingsNotice: String?

    // Editable credential drafts (never persisted to UserDefaults; saved only to Keychain on submit)
    @Published public var googleClientIDInput: String = ""
    @Published public var googleClientSecretInput: String = ""
    @Published public var icsURLInput: String = ""

    public var onRequestWindowModeChange: ((HUDMode) -> Void)?
    public var onRequestResetPosition: (() -> Void)?
    public var onRequestQuit: (() -> Void)?
    public var onSharingTypeChanged: ((Bool) -> Void)?
    public var onAppearanceChanged: ((AppearanceMode) -> Void)?

    private var cachedEvents: [CalendarEvent] = []
    private var lastDayKey: String
    private var tickTask: Task<Void, Never>?
    private var syncTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    private let googleProvider: GoogleOAuthProvider
    private let webSessionProvider: GoogleWebSessionProvider
    private let icsProvider: ICSFeedProvider

    public init(
        settings: SettingsStore,
        secrets: SecretStoring
    ) {
        self.settings = settings
        self.secrets = secrets

        let now = Date()
        let tz = TimeZone.current
        self.timeZone = tz
        self.lastDayKey = MeetingEngine.dayKey(for: now, timeZone: tz)
        self.googleProvider = GoogleOAuthProvider(secrets: secrets)
        self.webSessionProvider = GoogleWebSessionProvider()
        self.icsProvider = ICSFeedProvider(
            secrets: secrets,
            ownerEmailProvider: { nil }
        )

        // Pre-fill existing non-empty credentials from Keychain so user can update easily
        self.googleClientIDInput = secrets.get(.googleClientID) ?? ""
        self.googleClientSecretInput = secrets.get(.googleClientSecret) ?? ""
        self.icsURLInput = secrets.get(.icsFeedURL) ?? ""

        // Immediate demo state on first launch so the pill never flashes empty
        let initialEvents = settings.calendarSource == .demo
            ? DemoDataGenerator.generateEvents(around: now, timeZone: tz)
            : []
        self.cachedEvents = initialEvents
        let initialJoined: Set<String> = settings.calendarSource == .demo
            ? [DemoDataGenerator.activeMeetingID]
            : []
        self.joinedMeetingIDs = initialJoined
        if settings.calendarSource == .demo {
            self.lastSyncedAt = now
        }

        self.snapshot = MeetingEngine.evaluate(
            events: initialEvents,
            now: now,
            timeZone: tz,
            rules: settings.rules,
            joinedMeetingIDs: initialJoined
        )

        bindSettings()
        startLoops()

        if settings.calendarSource != .demo {
            Task { [weak self] in
                await self?.syncNow()
            }
        }
    }

    deinit {
        tickTask?.cancel()
        syncTask?.cancel()
    }

    private func bindSettings() {
        settings.$rules
            .dropFirst()
            .sink { [weak self] _ in
                self?.recomputeSnapshot()
            }
            .store(in: &cancellables)

        settings.$hideFromScreenSharing
            .dropFirst()
            .sink { [weak self] hide in
                self?.onSharingTypeChanged?(hide)
            }
            .store(in: &cancellables)

        settings.$appearanceMode
            .dropFirst()
            .sink { [weak self] mode in
                self?.onAppearanceChanged?(mode)
            }
            .store(in: &cancellables)

        settings.$syncCadence
            .dropFirst()
            .sink { [weak self] _ in
                self?.restartSyncLoop()
            }
            .store(in: &cancellables)
    }

    private func startLoops() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { break }
                self?.tick()
            }
        }
        restartSyncLoop()
    }

    private func restartSyncLoop() {
        syncTask?.cancel()
        let intervalSeconds = settings.syncCadence.interval
        syncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled else { break }
                guard let self else { break }
                if self.settings.calendarSource != .demo {
                    await self.syncNow()
                }
            }
        }
    }

    private func tick() {
        let now = Date()
        let currentTZ = TimeZone.current
        if currentTZ.identifier != timeZone.identifier {
            timeZone = currentTZ
        }

        let currentDayKey = MeetingEngine.dayKey(for: now, timeZone: timeZone)
        if currentDayKey != lastDayKey {
            lastDayKey = currentDayKey
            joinedMeetingIDs.removeAll()
            if settings.calendarSource == .demo {
                cachedEvents = DemoDataGenerator.generateEvents(around: now, timeZone: timeZone)
                joinedMeetingIDs = [DemoDataGenerator.activeMeetingID]
            } else {
                Task { [weak self] in
                    await self?.syncNow()
                }
            }
        }

        recomputeSnapshot(at: now)
    }

    private func recomputeSnapshot(at now: Date = Date()) {
        if let syncError, cachedEvents.isEmpty {
            snapshot = MeetingSnapshot(
                state: .error(syncError),
                currentCount: 0,
                totalCount: 0,
                completedCount: 0,
                agendaItems: [],
                countedMeetings: [],
                timeZone: timeZone,
                evaluatedAt: now
            )
            return
        }

        let baseSnapshot = MeetingEngine.evaluate(
            events: cachedEvents,
            now: now,
            timeZone: timeZone,
            rules: settings.rules,
            joinedMeetingIDs: joinedMeetingIDs
        )

        if let syncError {
            snapshot = MeetingSnapshot(
                state: .error(syncError),
                currentCount: baseSnapshot.currentCount,
                totalCount: baseSnapshot.totalCount,
                completedCount: baseSnapshot.completedCount,
                agendaItems: baseSnapshot.agendaItems,
                countedMeetings: baseSnapshot.countedMeetings,
                timeZone: baseSnapshot.timeZone,
                evaluatedAt: baseSnapshot.evaluatedAt
            )
        } else {
            snapshot = baseSnapshot
        }
    }

    // MARK: - Navigation

    public func toggleExpand() {
        setMode(mode == .compact ? .agenda : .compact)
    }

    public func expandAgenda() {
        setMode(.agenda)
    }

    public func collapse() {
        setMode(.compact)
    }

    public func openSettings(focusICS: Bool = false) {
        settingsFocusICS = focusICS
        settingsNotice = nil
        setMode(.settings)
    }

    public func backToAgenda() {
        settingsFocusICS = false
        setMode(.agenda)
    }

    private func setMode(_ newMode: HUDMode) {
        guard mode != newMode else { return }
        mode = newMode
        onRequestWindowModeChange?(newMode)
    }

    // MARK: - Meeting Actions

    public func joinMeeting(_ event: CalendarEvent) {
        joinedMeetingIDs.insert(event.id)
        recomputeSnapshot()
        if let url = event.meetURL {
            NSWorkspace.shared.open(url)
        }
    }

    public func markJoined(_ event: CalendarEvent) {
        joinedMeetingIDs.insert(event.id)
        recomputeSnapshot()
    }

    // MARK: - Sync & Providers

    public func syncNow() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        let now = Date()
        let tz = TimeZone.current
        timeZone = tz

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let startOfDay = cal.startOfDay(for: now)
        let fetchStart = startOfDay.addingTimeInterval(-6 * 3600)
        let fetchEnd = startOfDay.addingTimeInterval(36 * 3600)

        do {
            let events: [CalendarEvent]
            switch settings.calendarSource {
            case .demo:
                events = DemoDataGenerator.generateEvents(around: now, timeZone: tz)
                if joinedMeetingIDs.isEmpty {
                    joinedMeetingIDs.insert(DemoDataGenerator.activeMeetingID)
                }
            case .googleWebSession:
                events = try await webSessionProvider.fetchEvents(from: fetchStart, to: fetchEnd)
            case .googleOAuth:
                events = try await googleProvider.fetchEvents(from: fetchStart, to: fetchEnd)
            case .icsFeed:
                let ownerEmail = settings.icsOwnerEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                let provider = ICSFeedProvider(
                    secrets: secrets,
                    ownerEmailProvider: { ownerEmail.isEmpty ? nil : ownerEmail }
                )
                events = try await provider.fetchEvents(from: fetchStart, to: fetchEnd)
            }

            cachedEvents = events
            syncError = nil
            lastSyncedAt = Date()
            recomputeSnapshot()
        } catch let err as ProviderSyncError {
            syncError = err
            recomputeSnapshot()
        } catch {
            syncError = .networkError(error.localizedDescription)
            recomputeSnapshot()
        }
    }

    public func openGoogleWebSignIn() {
        settingsNotice = nil
        syncError = nil
        webSessionProvider.openSignInWindow(
            hideFromScreenSharing: settings.hideFromScreenSharing
        ) { [weak self] events in
            guard let self else { return }
            self.settings.calendarSource = .googleWebSession
            self.cachedEvents = events
            self.syncError = nil
            self.lastSyncedAt = Date()
            self.settingsNotice = "Google Calendar (Web) synced \(events.count) event\(events.count == 1 ? "" : "s")."
            self.recomputeSnapshot()
        }
    }

    public func applyStealthToAuxiliaryWindows(_ hide: Bool) {
        webSessionProvider.applyStealth(hide)
    }

    public func connectGoogleOAuth() async {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        settingsNotice = nil
        syncError = nil
        defer { isAuthenticating = false }

        do {
            try await googleProvider.authenticate(
                clientID: googleClientIDInput,
                clientSecret: googleClientSecretInput.isEmpty ? nil : googleClientSecretInput,
                openURL: { url in
                    _ = await MainActor.run {
                        NSWorkspace.shared.open(url)
                    }
                }
            )
            settings.calendarSource = .googleOAuth
            settingsNotice = "Google Calendar connected (read-only)."
            cachedEvents = []
            joinedMeetingIDs.removeAll()
            await syncNow()
        } catch let err as ProviderSyncError {
            syncError = err
            recomputeSnapshot()
        } catch {
            syncError = .authRequired(error.localizedDescription)
            recomputeSnapshot()
        }
    }

    public func saveAndConnectICS() async {
        let trimmed = icsURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            syncError = .invalidConfiguration("Paste your secret .ics calendar URL first.")
            recomputeSnapshot()
            return
        }

        do {
            try secrets.set(trimmed, for: .icsFeedURL)
        } catch {
            syncError = .invalidConfiguration("Could not save URL to Keychain: \(error.localizedDescription)")
            recomputeSnapshot()
            return
        }

        settingsNotice = nil
        syncError = nil
        settings.calendarSource = .icsFeed
        cachedEvents = []
        joinedMeetingIDs.removeAll()
        await syncNow()
        if syncError == nil {
            settingsNotice = "Secret .ics feed synced successfully."
        }
    }

    public func switchToICSFallback() {
        settingsFocusICS = true
        settingsNotice = "Paste your secret Google Calendar .ics URL below to continue."
        setMode(.settings)
    }

    public func useDemoMode() {
        settings.calendarSource = .demo
        syncError = nil
        settingsNotice = "Showing interactive demo schedule."
        let now = Date()
        cachedEvents = DemoDataGenerator.generateEvents(around: now, timeZone: timeZone)
        joinedMeetingIDs = [DemoDataGenerator.activeMeetingID]
        lastSyncedAt = now
        recomputeSnapshot(at: now)
    }

    public func disconnectAndClearCredentials() {
        secrets.deleteAll()
        Task { [webSessionProvider] in
            await webSessionProvider.clearSession()
        }
        googleClientIDInput = ""
        googleClientSecretInput = ""
        icsURLInput = ""
        settings.icsOwnerEmail = ""
        settings.calendarSource = .demo
        syncError = nil
        joinedMeetingIDs = [DemoDataGenerator.activeMeetingID]
        let now = Date()
        cachedEvents = DemoDataGenerator.generateEvents(around: now, timeZone: timeZone)
        lastSyncedAt = now
        settingsNotice = "Credentials removed from Keychain. Switched to Demo Preview."
        recomputeSnapshot(at: now)
    }

    public func resetHUDPosition() {
        settings.resetHUDPosition()
        onRequestResetPosition?()
    }

    public func quitApp() {
        onRequestQuit?()
    }

    public func handleTimeZoneDidChange() {
        timeZone = .current
        lastDayKey = MeetingEngine.dayKey(for: Date(), timeZone: timeZone)
        recomputeSnapshot()
        if settings.calendarSource != .demo {
            Task { [weak self] in
                await self?.syncNow()
            }
        }
    }

    public func handleSystemWake() {
        recomputeSnapshot()
        if settings.calendarSource != .demo {
            Task { [weak self] in
                await self?.syncNow()
            }
        }
    }

    public var isGoogleConnected: Bool {
        googleProvider.isConfigured
    }

    public var isWebSessionActive: Bool {
        settings.calendarSource == .googleWebSession
    }

    public var hasSavedICSURL: Bool {
        guard let url = secrets.get(.icsFeedURL) else { return false }
        return !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
