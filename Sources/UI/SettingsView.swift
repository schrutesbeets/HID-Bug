import HIDBugCore
import SwiftUI

public struct SettingsView: View {
    @ObservedObject var viewModel: HUDViewModel
    let palette: ThemePalette

    @State private var customColor: Color = Color(hex: "#611F69")
    @State private var didSyncCustomColor = false

    public init(viewModel: HUDViewModel, palette: ThemePalette) {
        self.viewModel = viewModel
        self.palette = palette
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider().overlay(palette.subtleDivider)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let notice = viewModel.settingsNotice {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(palette.inMeeting)
                            Text(notice)
                                .font(.system(size: 11))
                                .foregroundStyle(.primary)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.inMeeting.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    if let error = viewModel.syncError {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(palette.error)
                                Text(error.userMessage)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if error.isWorkspaceBlock {
                                Button("Use Secret .ics URL Instead") {
                                    viewModel.switchToICSFallback()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(palette.accent)
                                .controlSize(.small)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.error.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    privacySection
                    appearanceSection
                    timeZoneSection
                    calendarConnectionSection
                    meetingRulesSection
                    syncAndAppSection
                }
                .padding(12)
            }
        }
        .background(HUDSurfaceBackground(palette: palette))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.panelBorder, lineWidth: 1)
        }
        .onAppear {
            if !didSyncCustomColor {
                customColor = Color(hex: viewModel.settings.customAccentHex)
                didSyncCustomColor = true
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button {
                viewModel.backToAgenda()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Agenda")
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.accent)

            Spacer()

            Text("Settings")
                .font(.system(size: 13, weight: .semibold))

            Spacer()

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

    private func sectionCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
                .tracking(0.4)

            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(palette.subtleDivider, lineWidth: 1)
            }
        }
    }

    private var privacySection: some View {
        sectionCard("Screen Sharing Privacy") {
            SettingsToggleRow(
                title: "Hide from screen sharing & screenshots",
                fontWeight: .medium,
                fontSize: 12,
                isOn: Binding(
                    get: { viewModel.settings.hideFromScreenSharing },
                    set: { viewModel.settings.hideFromScreenSharing = $0 }
                ),
                palette: palette
            )

            Text("Uses NSWindow.sharingType = .none. Verify with a test screenshot (⌘⇧3) and a Google Meet share before important calls — some macOS capture APIs can vary across OS versions.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var appearanceSection: some View {
        sectionCard("Appearance & Theme") {
            Picker("Appearance", selection: Binding(
                get: { viewModel.settings.appearanceMode },
                set: { viewModel.settings.appearanceMode = $0 }
            )) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 8) {
                ForEach(AccentPreset.presetCases) { preset in
                    let color = Color(hex: palette.isDark ? preset.hexDark : preset.hexLight)
                    let isSelected = viewModel.settings.accentPreset == preset
                    Button {
                        viewModel.settings.accentPreset = preset
                    } label: {
                        Circle()
                            .fill(color)
                            .frame(width: 20, height: 20)
                            .overlay {
                                if isSelected {
                                    Circle()
                                        .strokeBorder(Color.primary, lineWidth: 2)
                                        .padding(-2)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .help(preset.displayName)
                }

                Spacer()

                ColorPicker("", selection: Binding(
                    get: { customColor },
                    set: { newValue in
                        customColor = newValue
                        viewModel.settings.customAccentHex = newValue.toHexString()
                        viewModel.settings.accentPreset = .custom
                    }
                ), supportsOpacity: false)
                .labelsHidden()
                .help("Custom accent color")
            }
            .padding(.top, 2)
        }
    }

    private var timeZoneSection: some View {
        sectionCard("Time Zone") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.timeZone.identifier)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    Text("\(viewModel.timeZone.abbreviation() ?? "TZ") · \(TimeZoneFormatter.offsetText(for: viewModel.timeZone))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("Auto")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(palette.accent.opacity(0.16))
                    .clipShape(Capsule())
            }
            Text("Follows macOS TimeZone.current automatically on system changes.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }

    private var calendarConnectionSection: some View {
        sectionCard("Calendar Connection") {
            // Option 4: Embedded Web Session (Okta / SSO friendly)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Google Calendar Web Sign-In (Okta / SSO)")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    if viewModel.isWebSessionActive {
                        Text("Active")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(palette.inMeeting)
                    }
                }

                Button {
                    viewModel.openGoogleWebSignIn()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "globe")
                        Text(viewModel.isWebSessionActive ? "Open Calendar Window" : "Sign In with Google / Okta")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
                .controlSize(.small)

                Text("Uses an embedded browser window so Okta SSO works without Google Cloud OAuth setup or secret .ics URLs.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().overlay(palette.subtleDivider)

            // Primary: Google OAuth 2.0 + PKCE
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Google Calendar OAuth 2.0 (PKCE)")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    if viewModel.settings.calendarSource == .googleOAuth && viewModel.isGoogleConnected {
                        Text("Active")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(palette.inMeeting)
                    }
                }

                TextField("Desktop Client ID (stored in Keychain)", text: $viewModel.googleClientIDInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))

                SecureField("Client Secret (optional for Desktop app)", text: $viewModel.googleClientSecretInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))

                Button {
                    Task { await viewModel.connectGoogleOAuth() }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isAuthenticating {
                            ProgressView().controlSize(.small).scaleEffect(0.75)
                        } else {
                            Image(systemName: "person.badge.key.fill")
                        }
                        Text(viewModel.isAuthenticating ? "Waiting for Browser..." : "Connect Google Calendar")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
                .controlSize(.small)
                .disabled(viewModel.isAuthenticating)

                Text("Read-only scope (`calendar.readonly`) via ephemeral `127.0.0.1` loopback.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Divider().overlay(palette.subtleDivider)

            // Fallback: Secret .ics URL
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Secret .ics URL Fallback")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    if viewModel.settings.calendarSource == .icsFeed && viewModel.hasSavedICSURL {
                        Text("Active")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(palette.inMeeting)
                    }
                }

                if viewModel.settingsFocusICS {
                    Text("Recommended if your Google Workspace blocks unverified OAuth apps.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.accent)
                }

                SecureField("https://calendar.google.com/.../basic.ics", text: $viewModel.icsURLInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))

                TextField("Your email (optional, for declined RSVP filter)", text: Binding(
                    get: { viewModel.settings.icsOwnerEmail },
                    set: { viewModel.settings.icsOwnerEmail = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11))

                Button {
                    Task { await viewModel.saveAndConnectICS() }
                } label: {
                    Label("Save & Sync ICS Feed", systemImage: "link")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.isSyncing)
            }

            Divider().overlay(palette.subtleDivider)

            Button {
                viewModel.useDemoMode()
            } label: {
                HStack {
                    Image(systemName: "sparkles")
                    Text("Preview Demo Schedule")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var meetingRulesSection: some View {
        sectionCard("Meeting Rules") {
            ruleToggle("Exclude declined meetings", keyPath: \.excludeDeclined)
            ruleToggle("Exclude all-day events", keyPath: \.excludeAllDay)
            ruleToggle("Exclude Out of Office", keyPath: \.excludeOutOfOffice)
            ruleToggle("Exclude Working Location", keyPath: \.excludeWorkingLocation)

            Divider().overlay(palette.subtleDivider)

            HStack {
                Text("Break threshold")
                    .font(.system(size: 11.5))
                Spacer()
                Stepper(
                    "\(viewModel.settings.rules.breakThresholdMinutes) min",
                    value: Binding(
                        get: { viewModel.settings.rules.breakThresholdMinutes },
                        set: { viewModel.settings.rules.breakThresholdMinutes = max(5, min(120, $0)) }
                    ),
                    in: 5...120,
                    step: 5
                )
                .font(.system(size: 11.5, design: .monospaced))
                .controlSize(.small)
            }

            HStack {
                Text("Late threshold")
                    .font(.system(size: 11.5))
                Spacer()
                Stepper(
                    "\(viewModel.settings.rules.lateThresholdMinutes) min",
                    value: Binding(
                        get: { viewModel.settings.rules.lateThresholdMinutes },
                        set: { viewModel.settings.rules.lateThresholdMinutes = max(0, min(15, $0)) }
                    ),
                    in: 0...15,
                    step: 1
                )
                .font(.system(size: 11.5, design: .monospaced))
                .controlSize(.small)
            }
        }
    }

    private func ruleToggle(_ label: String, keyPath: WritableKeyPath<MeetingRules, Bool>) -> some View {
        SettingsToggleRow(
            title: label,
            fontWeight: .regular,
            fontSize: 11.5,
            isOn: Binding(
                get: { viewModel.settings.rules[keyPath: keyPath] },
                set: { viewModel.settings.rules[keyPath: keyPath] = $0 }
            ),
            palette: palette
        )
    }

    private var syncAndAppSection: some View {
        sectionCard("Sync & App") {
            HStack {
                Text("Sync cadence")
                    .font(.system(size: 11.5))
                Spacer()
                Picker("Sync cadence", selection: Binding(
                    get: { viewModel.settings.syncCadence },
                    set: { viewModel.settings.syncCadence = $0 }
                )) {
                    ForEach(SyncCadence.allCases) { cadence in
                        Text(cadence.displayName).tag(cadence)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 128)
            }

            Divider().overlay(palette.subtleDivider)

            HStack(spacing: 8) {
                Button("Reset HUD Position") {
                    viewModel.resetHUDPosition()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("Quit HID Bug") {
                    viewModel.quitApp()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button(role: .destructive) {
                viewModel.disconnectAndClearCredentials()
            } label: {
                Label("Disconnect / Clear Credentials", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}

private struct SettingsToggleRow: View {
    let title: String
    var fontWeight: Font.Weight = .regular
    var fontSize: CGFloat = 11.5
    @Binding var isOn: Bool
    let palette: ThemePalette

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: fontSize, weight: fontWeight))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? palette.cardHoverBackground : Color.clear)
        )
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onHover { isHovered = $0 }
        .padding(.horizontal, -6)
    }
}
