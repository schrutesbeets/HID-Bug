import AppKit
import Foundation
import HIDBugCore
import WebKit

public final class GoogleWebSessionProvider: NSObject, CalendarProvider, @unchecked Sendable {
    public let sourceType: CalendarSourceType = .googleWebSession

    private static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"

    private static let allowedWebSchemes: Set<String> = [
        "http", "https", "about", "data", "blob", "javascript"
    ]

    private static let loginHostKeywords: [String] = [
        "okta", "sso", "login", "auth", "sts", "microsoftonline", "onelogin", "duosecurity", "pingidentity"
    ]

    @MainActor private var webView: WKWebView?
    @MainActor private var offscreenWindow: NSWindow?
    @MainActor private var signInWindow: NSWindow?
    @MainActor private var statusLabel: NSTextField?
    @MainActor private var webContainerView: NSView?
    @MainActor private var watcherTask: Task<Void, Never>?
    @MainActor private var onSyncedCallback: (@MainActor ([CalendarEvent]) -> Void)?
    @MainActor private var currentStealth: Bool = true
    @MainActor private var isFetching: Bool = false

    public override init() {
        super.init()
    }

    // MARK: - CalendarProvider

    public func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        _ = start
        _ = end
        return try await fetchTodayEventsOnMain()
    }

    // MARK: - Public Controls

    @MainActor
    public func applyStealth(_ hideFromSharing: Bool) {
        currentStealth = hideFromSharing
        signInWindow?.sharingType = hideFromSharing ? .none : .readOnly
        offscreenWindow?.sharingType = .none
    }

    @MainActor
    public func clearSession() async {
        let dataStore = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataStore.dataRecords(ofTypes: types)
        await dataStore.removeData(ofTypes: types, for: records)
        _ = await dataStore.removeData(ofTypes: types, modifiedSince: .distantPast)
        webView?.load(URLRequest(url: Self.todayDayViewURL(timeZone: .current)))
    }

    @MainActor
    public func openSignInWindow(
        hideFromScreenSharing: Bool,
        onSynced: @escaping @MainActor ([CalendarEvent]) -> Void
    ) {
        currentStealth = hideFromScreenSharing
        onSyncedCallback = onSynced

        let wv = ensureWebView()
        let window = ensureSignInWindow()
        window.sharingType = hideFromScreenSharing ? .none : .readOnly

        attachWebView(wv, to: webContainerView)

        statusLabel?.stringValue = "Loading Google Calendar sign-in..."
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)

        let todayURL = Self.todayDayViewURL(timeZone: .current)
        wv.load(URLRequest(url: todayURL))

        startInteractiveWatcher()
    }

    // MARK: - Background Sync

    @MainActor
    private func fetchTodayEventsOnMain() async throws -> [CalendarEvent] {
        if let signInWindow, signInWindow.isVisible {
            if let host = webView?.url?.host?.lowercased(), host != "calendar.google.com" {
                throw ProviderSyncError.authRequired("Finish signing in to Google Calendar in the sign-in window.")
            }
        }

        if isFetching {
            throw ProviderSyncError.networkError("A web calendar sync is already in progress.")
        }
        isFetching = true
        defer { isFetching = false }

        let wv = ensureWebView()
        if signInWindow?.isVisible != true {
            let offscreen = ensureOffscreenWindow()
            attachWebView(wv, to: offscreen.contentView)
        }

        let targetURL = Self.todayDayViewURL(timeZone: .current)
        wv.load(URLRequest(url: targetURL))

        let deadline = Date().addingTimeInterval(15.0)
        var calendarShellSeenAt: Date?

        while Date() < deadline {
            try? await Task.sleep(for: .milliseconds(400))
            if Task.isCancelled {
                throw ProviderSyncError.networkError("Web calendar sync was cancelled.")
            }

            guard let probe = await probePageState(wv) else { continue }

            if Self.isLoginOrSSOHost(probe.host) {
                throw ProviderSyncError.authRequired(
                    "Google Calendar web session expired. Open Settings and click Sign In with Google / Okta."
                )
            }

            if probe.host == "calendar.google.com" && probe.hasCalendarShell {
                if calendarShellSeenAt == nil {
                    calendarShellSeenAt = Date()
                }
                let elapsedSinceShell = Date().timeIntervalSince(calendarShellSeenAt ?? Date())
                if probe.chipCount > 0 && elapsedSinceShell >= 0.6 {
                    return try await scrapeEvents(from: wv)
                }
                if elapsedSinceShell >= 2.5 {
                    return try await scrapeEvents(from: wv)
                }
            }
        }

        // One final check in case the page finished right at the deadline
        if let probe = await probePageState(wv) {
            if Self.isLoginOrSSOHost(probe.host) {
                throw ProviderSyncError.authRequired(
                    "Google Calendar web session expired. Open Settings and click Sign In with Google / Okta."
                )
            }
            if probe.host == "calendar.google.com" {
                return try await scrapeEvents(from: wv)
            }
        }

        throw ProviderSyncError.networkError("Timed out waiting for Google Calendar to load.")
    }

    // MARK: - Interactive Sign-In Watcher

    @MainActor
    private func startInteractiveWatcher() {
        watcherTask?.cancel()
        watcherTask = Task { [weak self] in
            var calendarReadyAt: Date?
            var didCompleteSync = false

            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, let window = self.signInWindow, window.isVisible, let wv = self.webView else {
                    break
                }
                guard let probe = await self.probePageState(wv) else { continue }

                if probe.host == "accounts.google.com" {
                    calendarReadyAt = nil
                    self.statusLabel?.stringValue = "Sign in with your Google account..."
                } else if Self.isLoginOrSSOHost(probe.host) {
                    calendarReadyAt = nil
                    self.statusLabel?.stringValue = "Completing SSO / Okta authentication (\(probe.host))..."
                } else if probe.host == "calendar.google.com" && probe.path.hasPrefix("/calendar/") {
                    if probe.hasCalendarShell {
                        if calendarReadyAt == nil {
                            calendarReadyAt = Date()
                            self.statusLabel?.stringValue = "Google Calendar loaded — syncing today's events..."
                        }
                        let settled = Date().timeIntervalSince(calendarReadyAt ?? Date())
                        let readyToScrape = (probe.chipCount > 0 && settled >= 0.8) || settled >= 2.8
                        if readyToScrape && !didCompleteSync {
                            didCompleteSync = true
                            do {
                                let events = try await self.scrapeEvents(from: wv)
                                self.onSyncedCallback?(events)
                                self.statusLabel?.stringValue =
                                    "Connected — synced \(events.count) event\(events.count == 1 ? "" : "s")"
                                try? await Task.sleep(for: .seconds(1))
                                if self.signInWindow?.isVisible == true {
                                    self.signInWindow?.close()
                                }
                                break
                            } catch {
                                didCompleteSync = false
                                self.statusLabel?.stringValue = "Could not read events yet — click Reload or Sync & Close."
                            }
                        }
                    } else {
                        calendarReadyAt = nil
                        self.statusLabel?.stringValue = "Loading Google Calendar..."
                    }
                } else if !probe.host.isEmpty {
                    calendarReadyAt = nil
                    self.statusLabel?.stringValue = "Waiting on \(probe.host)..."
                }
            }
        }
    }

    // MARK: - Window & WebView Setup

    @MainActor
    private func ensureWebView() -> WKWebView {
        if let existing = webView {
            return existing
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let controller = WKUserContentController()
        let script = WKUserScript(
            source: Self.meetInterceptorScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        controller.addUserScript(script)
        config.userContentController = controller

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 900), configuration: config)
        wv.customUserAgent = Self.safariUserAgent
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.autoresizingMask = [.width, .height]
        self.webView = wv
        return wv
    }

    @MainActor
    private func ensureOffscreenWindow() -> NSWindow {
        if let existing = offscreenWindow {
            return existing
        }

        let window = NSWindow(
            contentRect: NSRect(x: -16000, y: -16000, width: 1280, height: 900),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.sharingType = .none
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        self.offscreenWindow = window
        return window
    }

    @MainActor
    private func ensureSignInWindow() -> NSWindow {
        if let existing = signInWindow {
            return existing
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 740),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Sign in to Google Calendar — HID Bug"
        window.minSize = NSSize(width: 680, height: 500)
        window.isReleasedWhenClosed = false
        window.sharingType = currentStealth ? .none : .readOnly
        window.delegate = self

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 980, height: 740))
        root.autoresizingMask = [.width, .height]

        let toolbarHeight: CGFloat = 44
        let toolbar = NSVisualEffectView(frame: NSRect(x: 0, y: 740 - toolbarHeight, width: 980, height: toolbarHeight))
        toolbar.material = .titlebar
        toolbar.blendingMode = .withinWindow
        toolbar.state = .active
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        let status = NSTextField(labelWithString: "Loading Google Calendar...")
        status.font = .systemFont(ofSize: 12, weight: .medium)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.translatesAutoresizingMaskIntoConstraints = false
        self.statusLabel = status

        let reloadButton = NSButton(title: "Reload", target: self, action: #selector(handleReloadClicked))
        reloadButton.bezelStyle = .rounded
        reloadButton.controlSize = .small
        reloadButton.translatesAutoresizingMaskIntoConstraints = false

        let syncButton = NSButton(title: "Sync & Close", target: self, action: #selector(handleSyncAndCloseClicked))
        syncButton.bezelStyle = .rounded
        syncButton.controlSize = .small
        syncButton.keyEquivalent = ""
        syncButton.translatesAutoresizingMaskIntoConstraints = false

        let resetButton = NSButton(title: "Reset Session", target: self, action: #selector(handleResetSessionClicked))
        resetButton.bezelStyle = .rounded
        resetButton.controlSize = .small
        resetButton.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        let webContainer = NSView(frame: NSRect(x: 0, y: 0, width: 980, height: 740 - toolbarHeight))
        webContainer.translatesAutoresizingMaskIntoConstraints = false
        self.webContainerView = webContainer

        toolbar.addSubview(status)
        toolbar.addSubview(reloadButton)
        toolbar.addSubview(syncButton)
        toolbar.addSubview(resetButton)

        root.addSubview(toolbar)
        root.addSubview(divider)
        root.addSubview(webContainer)

        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: root.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: toolbarHeight),

            status.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 12),
            status.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
            status.trailingAnchor.constraint(lessThanOrEqualTo: reloadButton.leadingAnchor, constant: -10),

            resetButton.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -12),
            resetButton.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),

            syncButton.trailingAnchor.constraint(equalTo: resetButton.leadingAnchor, constant: -8),
            syncButton.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),

            reloadButton.trailingAnchor.constraint(equalTo: syncButton.leadingAnchor, constant: -8),
            reloadButton.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),

            divider.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            webContainer.topAnchor.constraint(equalTo: divider.bottomAnchor),
            webContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            webContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            webContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        window.contentView = root
        self.signInWindow = window
        return window
    }

    @MainActor
    private func attachWebView(_ wv: WKWebView, to container: NSView?) {
        guard let container else { return }
        if wv.superview !== container {
            wv.removeFromSuperview()
            wv.translatesAutoresizingMaskIntoConstraints = true
            wv.autoresizingMask = [.width, .height]
            wv.frame = container.bounds
            container.addSubview(wv)
        }
    }

    @MainActor
    @objc private func handleReloadClicked() {
        webView?.reload()
    }

    @MainActor
    @objc private func handleSyncAndCloseClicked() {
        guard let wv = webView else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let probe = await self.probePageState(wv), probe.host == "calendar.google.com" else {
                self.statusLabel?.stringValue = "Finish signing in until Google Calendar opens first."
                return
            }
            do {
                let events = try await self.scrapeEvents(from: wv)
                self.onSyncedCallback?(events)
                self.statusLabel?.stringValue =
                    "Connected — synced \(events.count) event\(events.count == 1 ? "" : "s")"
                self.signInWindow?.close()
            } catch {
                self.statusLabel?.stringValue = "Sync failed: \(error.localizedDescription)"
            }
        }
    }

    @MainActor
    @objc private func handleResetSessionClicked() {
        statusLabel?.stringValue = "Clearing web session..."
        Task { @MainActor [weak self] in
            await self?.clearSession()
            self?.statusLabel?.stringValue = "Session cleared. Please sign in again."
        }
    }

    // MARK: - JavaScript Bridge

    private struct PageProbe: Sendable {
        let host: String
        let path: String
        let hasCalendarShell: Bool
        let chipCount: Int
    }

    @MainActor
    private func probePageState(_ wv: WKWebView) async -> PageProbe? {
        let js = """
        (function() {
          try {
            var host = (location.hostname || '').toLowerCase();
            var path = location.pathname || '';
            var hasMain = !!document.querySelector('[role="main"]');
            var hasGrid = !!document.querySelector('[role="grid"]');
            var chips = document.querySelectorAll('[data-eventchip], [data-eventid]').length;
            return {
              host: host,
              path: path,
              hasCalendarShell: hasMain || hasGrid,
              chipCount: chips
            };
          } catch (e) {
            return { host: '', path: '', hasCalendarShell: false, chipCount: 0 };
          }
        })();
        """

        guard let raw = try? await wv.evaluateJavaScript(js) as? [String: Any] else {
            return nil
        }

        let host = (raw["host"] as? String) ?? ""
        let path = (raw["path"] as? String) ?? ""
        let hasShell = (raw["hasCalendarShell"] as? Bool) ?? false
        let chipCount: Int
        if let n = raw["chipCount"] as? NSNumber {
            chipCount = n.intValue
        } else {
            chipCount = 0
        }
        return PageProbe(host: host, path: path, hasCalendarShell: hasShell, chipCount: chipCount)
    }

    @MainActor
    private func scrapeEvents(from wv: WKWebView) async throws -> [CalendarEvent] {
        guard let jsonString = try? await wv.evaluateJavaScript(Self.extractionScript) as? String,
              let data = jsonString.data(using: .utf8) else {
            throw ProviderSyncError.networkError("Could not read events from Google Calendar page.")
        }

        let scrapedItems: [ScrapedWebCalendarItem]
        do {
            scrapedItems = try JSONDecoder().decode([ScrapedWebCalendarItem].self, from: data)
        } catch {
            throw ProviderSyncError.networkError("Failed to decode calendar events from web view.")
        }

        return GoogleCalendarWebParser.parse(
            items: scrapedItems,
            referenceDate: Date(),
            timeZone: .current
        )
    }

    private static func isLoginOrSSOHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        guard !lower.isEmpty, lower != "calendar.google.com" else { return false }
        if lower == "accounts.google.com" { return true }
        return loginHostKeywords.contains { lower.contains($0) }
    }

    private static func todayDayViewURL(timeZone: TimeZone) -> URL {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month, .day], from: Date())
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return URL(string: "https://calendar.google.com/calendar/u/0/r/day/\(y)/\(m)/\(d)")!
    }

    // MARK: - Injected JavaScript

    private static let meetInterceptorScript = #"""
    (function() {
      if (location.hostname !== 'calendar.google.com') { return; }
      try {
        if (window.__hidbugMeetHookInstalled) { return; }
        window.__hidbugMeetHookInstalled = true;
        window.__hidbugMeetMap = window.__hidbugMeetMap || Object.create(null);

        var meetRegex = /https:\/\/meet\.google\.com\/(?:[a-z]{3}-[a-z]{4}-[a-z]{3}|lookup\/[A-Za-z0-9_-]+)/gi;

        function indexMeetLinks(text) {
          if (!text || typeof text !== 'string' || text.indexOf('meet.google.com/') === -1) {
            return;
          }
          var match;
          meetRegex.lastIndex = 0;
          while ((match = meetRegex.exec(text)) !== null) {
            var url = match[0];
            var start = Math.max(0, match.index - 220);
            var end = Math.min(text.length, match.index + url.length + 220);
            var windowText = text.slice(start, end);
            var tokens = windowText.match(/[A-Za-z0-9_@.-]{6,80}/g) || [];
            for (var i = 0; i < tokens.length; i++) {
              var tok = tokens[i].toLowerCase();
              if (tok.indexOf('meet.google.com') !== -1 || tok.indexOf('https') === 0) {
                continue;
              }
              if (!window.__hidbugMeetMap[tok]) {
                window.__hidbugMeetMap[tok] = url;
              }
            }
          }
        }

        if (typeof window.fetch === 'function') {
          var originalFetch = window.fetch;
          window.fetch = function() {
            return originalFetch.apply(this, arguments).then(function(response) {
              try {
                var clone = response.clone();
                clone.text().then(indexMeetLinks).catch(function() {});
              } catch (e) {}
              return response;
            });
          };
        }

        if (typeof XMLHttpRequest === 'function') {
          var originalSend = XMLHttpRequest.prototype.send;
          XMLHttpRequest.prototype.send = function() {
            var xhr = this;
            try {
              xhr.addEventListener('load', function() {
                try {
                  if (xhr.responseType === '' || xhr.responseType === 'text') {
                    indexMeetLinks(xhr.responseText);
                  }
                } catch (e) {}
              });
            } catch (e) {}
            return originalSend.apply(this, arguments);
          };
        }
      } catch (e) {}
    })();
    """#

    private static let extractionScript = #"""
    (function() {
      try {
        var meetMap = window.__hidbugMeetMap || {};
        var timeRangePattern = /\d{1,2}(?::\d{2})?\s*(?:a\.?m\.?|p\.?m\.?)?\s*(?:to|–|—|-)\s*\d{1,2}(?::\d{2})?\s*(?:a\.?m\.?|p\.?m\.?)?/i;

        function decodeEventId(rawId) {
          if (!rawId) { return null; }
          try {
            var padded = rawId.replace(/-/g, '+').replace(/_/g, '/');
            while (padded.length % 4 !== 0) { padded += '='; }
            var decoded = atob(padded);
            var first = decoded.split(/\s+/)[0];
            if (first && first.length >= 6) {
              return first;
            }
          } catch (e) {}
          return rawId;
        }

        function hasLineThrough(el) {
          var nodes = [el];
          var children = el.querySelectorAll('span, div');
          for (var i = 0; i < Math.min(children.length, 10); i++) {
            nodes.push(children[i]);
          }
          for (var j = 0; j < nodes.length; j++) {
            var style = window.getComputedStyle(nodes[j]);
            var dec = (style.textDecorationLine || style.textDecoration || '').toLowerCase();
            if (dec.indexOf('line-through') !== -1) {
              return true;
            }
          }
          return false;
        }

        function isInAllDayArea(el) {
          var cur = el;
          var depth = 0;
          while (cur && depth < 8) {
            var role = (cur.getAttribute && cur.getAttribute('role')) || '';
            var aria = (cur.getAttribute && cur.getAttribute('aria-label')) || '';
            if (aria.toLowerCase().indexOf('all day') !== -1) {
              return true;
            }
            if (role === 'row' && (cur.textContent || '').toLowerCase().indexOf('all day') !== -1) {
              return true;
            }
            cur = cur.parentElement;
            depth++;
          }
          return false;
        }

        function collectMeetURL(rawId, decodedId, text) {
          var candidates = [];
          if (decodedId) { candidates.push(decodedId.toLowerCase()); }
          if (rawId) { candidates.push(rawId.toLowerCase()); }
          for (var i = 0; i < candidates.length; i++) {
            if (meetMap[candidates[i]]) {
              return meetMap[candidates[i]];
            }
          }
          if (text) {
            var words = text.toLowerCase().match(/[a-z0-9]{6,}/g) || [];
            for (var j = 0; j < words.length; j++) {
              if (meetMap[words[j]]) {
                return meetMap[words[j]];
              }
            }
          }
          return null;
        }

        function buildItem(el) {
          var rawId = el.getAttribute('data-eventid') || null;
          if (!rawId) {
            var nestedWithId = el.querySelector('[data-eventid]');
            if (nestedWithId) { rawId = nestedWithId.getAttribute('data-eventid'); }
          }
          var decodedId = decodeEventId(rawId);
          var ariaLabel = el.getAttribute('aria-label') || null;
          var srNode = el.querySelector('.ynRLnc, [aria-hidden="false"].sr-only');
          var srText = srNode ? (srNode.textContent || '').trim() : null;
          if (!srText) { srText = null; }
          var text = (el.innerText || el.textContent || '').trim() || null;

          var links = [];
          var anchors = el.querySelectorAll('a[href]');
          for (var k = 0; k < anchors.length; k++) {
            var href = anchors[k].getAttribute('href');
            if (href) { links.push(href); }
          }

          var combined = [srText, ariaLabel, text].filter(Boolean).join(' ');
          return {
            id: decodedId || rawId,
            ariaLabel: ariaLabel,
            srText: srText,
            text: text,
            isStrikethrough: hasLineThrough(el),
            isAllDayArea: isInAllDayArea(el),
            links: links,
            capturedMeetURL: collectMeetURL(rawId, decodedId, combined)
          };
        }

        var selector = '[data-eventchip], [data-eventid]';
        var rawNodes = Array.prototype.slice.call(document.querySelectorAll(selector));
        var selected = [];
        for (var i = 0; i < rawNodes.length; i++) {
          var node = rawNodes[i];
          var parent = node.parentElement;
          var isNested = false;
          while (parent) {
            if (parent.matches && parent.matches(selector)) {
              isNested = true;
              break;
            }
            parent = parent.parentElement;
          }
          if (!isNested) {
            selected.push(node);
          }
        }

        if (selected.length === 0) {
          var fallbackButtons = document.querySelectorAll('[role="main"] [role="button"]');
          for (var f = 0; f < fallbackButtons.length; f++) {
            var btn = fallbackButtons[f];
            var btnText = (btn.getAttribute('aria-label') || '') + ' ' + (btn.innerText || '');
            if (timeRangePattern.test(btnText)) {
              selected.push(btn);
            }
          }
        }

        var items = selected.map(buildItem);
        return JSON.stringify(items);
      } catch (e) {
        return '[]';
      }
    })();
    """#
}

// MARK: - WKNavigationDelegate, WKUIDelegate, NSWindowDelegate

extension GoogleWebSessionProvider: WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    @MainActor
    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        let scheme = url.scheme?.lowercased() ?? ""
        if scheme.isEmpty || Self.allowedWebSchemes.contains(scheme) {
            decisionHandler(.allow)
            return
        }

        // Forward custom schemes (e.g. com-okta-authenticator://, okta-verify://) to macOS
        NSWorkspace.shared.open(url)
        decisionHandler(.cancel)
    }

    @MainActor
    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    @MainActor
    public func windowWillClose(_ notification: Notification) {
        watcherTask?.cancel()
        watcherTask = nil
        if let wv = webView {
            let offscreen = ensureOffscreenWindow()
            attachWebView(wv, to: offscreen.contentView)
        }
    }
}
