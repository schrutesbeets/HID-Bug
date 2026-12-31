# HID Bug

An ultra-lightweight native macOS floating meeting HUD inspired by [exelban/stats](https://github.com/exelban/stats) (MIT). Zero external dependencies, no Dock icon (`LSUIElement = true`), built with Swift 6, AppKit (`NSPanel`), and SwiftUI targeting macOS 14+.

## Features

- **Ultra-compact floating pill**: Left-aligned status dot/glyph + softened meeting counter (`3/8`) paired with a right-aligned bold tabular countdown and quick-quit power button (`● 3/8  09:22 ⏻`). Always on top across all Spaces and full-screen apps, draggable anywhere, persisted and clamped to visible screen bounds.
- **Click vs Drag**: Drag ≥ 4pt moves the pill; click < 4pt morphs smoothly into the expanded agenda (no hover-to-expand).
- **Clear HUD states**: In Meeting (amber warning at ≤ 2 min), Between Meetings, On Break (gaps ≥ 15 min), Late (> 0 min past start until joined), Overlap, Done for Today, No Meetings, and Sync/Auth Error.
- **Expanded agenda**: Today's date and `TimeZone.current` badge, summary (`3 of 8 meetings`), chronological list with inline Break chips, one-click **Join** Google Meet button, sync footer, refresh, and Settings. Dismiss with Esc, collapse button, or clicking outside.
- **Screen-share stealth & polished Settings**: Enabled by default (`NSWindow.sharingType = .none`), with right-aligned switches and subtle row hover states across Settings.
- **Appearance & Theme**: System / Dark / Light plus Slack-inspired accent presets and custom `ColorPicker`.
- **Dual calendar support**:
  - **Primary**: Google Calendar OAuth 2.0 + PKCE (`S256`) over ephemeral `127.0.0.1` loopback (`calendar.readonly` scope).
  - **Fallback**: Secret `.ics` URL (RFC 5545 parser with line unfolding, `TZID`/UTC, `VALARM` isolation, cancelled/declined filtering, Meet link extraction, and basic `RRULE` support).
- **Demo Preview Mode**: Launches immediately with a realistic 8-meeting sample schedule until a calendar is connected.

## Architecture

- `Sources/Core` (`HIDBugCore`): Models, pure `MeetingEngine`, `KeychainStore`, `SettingsStore`, `DemoDataGenerator`.
- `Sources/Providers` (`HIDBugProviders`): `CalendarProvider`, `GoogleOAuthProvider` (PKCE + loopback `NWListener`), `ICSFeedProvider` & `ICSParser`, `MeetLinkExtractor`.
- `Sources/UI` (`HIDBugUI`): `Theme`, `HUDViewModel`, `HUDRootView`, `CompactPillView`, `ExpandedAgendaView`, `SettingsView`.
- `Sources/App` (`HIDBug`): `HUDPanel`, `AppDelegate`, `main.swift`.
- `Tests/HIDBugTests`: Unit tests for `MeetingEngine`, `ICSParser`, and `MeetLinkExtractor`.

## Build, Test, and Bundle

```bash
# Run unit tests
swift test

# Build and package HIDBug.app (LSUIElement = true, ad-hoc signed)
./scripts/bundle-app.sh

# Launch the app
open HIDBug.app

# Scan for accidental secret leaks
./scripts/security-audit.sh
python3 scripts/security_audit.py
```

## Google Calendar OAuth Setup

1. Open [Google Cloud Console](https://console.cloud.google.com/) and create a project.
2. Enable the **Google Calendar API**.
3. Configure the **OAuth consent screen** (External / Internal) with the read-only scope:
   `https://www.googleapis.com/auth/calendar.readonly`
4. Create an OAuth Client ID of type **Desktop app**.
5. Launch HID Bug → click pill → gear icon (**Settings**) → paste your **Desktop Client ID** (and optional Client Secret if your OAuth client requires it) → click **Connect Google Calendar**.
6. Credentials and tokens are stored exclusively in macOS Keychain under service `com.hidbug.app`.

### Workspace Fallback (Secret `.ics` URL)

If your Google Workspace organization blocks unverified OAuth apps (`access_denied`, `org_internal`, `admin_policy_enforced`), HID Bug surfaces an inline notice with a one-click **Switch to ICS Feed** button.

1. In Google Calendar web: **Settings → Settings for my calendars → [Your Calendar] → Integrate calendar**.
2. Copy the **Secret address in iCal format** (`https://.../basic.ics`).
3. Paste it into **Settings → Secret .ics URL Fallback** (stored in macOS Keychain) and click **Save & Sync ICS Feed**.
4. Optionally enter your email address so declined RSVPs are filtered accurately without dropping meetings declined by other guests.

> **Security**: Never commit `.ics` URLs, OAuth Client IDs/secrets, tokens, or real meeting exports.

## Screen-Share Stealth Verification

**Hide from screen sharing & screenshots** defaults to **ON** (`NSWindow.sharingType = .none`). Because capture behavior can vary across macOS releases and conferencing apps, verify before relying on it:

1. Take a quick test screenshot (`⌘⇧3` or `⌘⇧4`) and confirm the HID Bug pill does not appear.
2. Start a test Google Meet screen share (entire screen or window) and confirm viewers cannot see the pill.

## Inspiration & License

Architecture inspired by [exelban/stats](https://github.com/exelban/stats) (MIT).
