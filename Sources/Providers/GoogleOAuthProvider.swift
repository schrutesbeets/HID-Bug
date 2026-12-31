import CryptoKit
import Foundation
import HIDBugCore
import Network
import Security

public enum PKCEHelper {
    public static func generateCodeVerifier() -> String {
        randomBase64URL(byteCount: 32)
    }

    public static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    public static func generateState() -> String {
        randomBase64URL(byteCount: 16)
    }

    private static func randomBase64URL(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private struct OAuthCallbackResult: Sendable {
    let code: String?
    let state: String?
    let error: String?
    let errorDescription: String?
}

/// Ephemeral HTTP loopback server bound strictly to 127.0.0.1 on an OS-assigned port.
private final class LoopbackAuthServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.hidbug.oauth.loopback")
    private var listener: NWListener?
    private var portContinuation: CheckedContinuation<UInt16, Error>?
    private var resultContinuation: CheckedContinuation<OAuthCallbackResult, Error>?
    private var portResolved = false
    private var resultResolved = false
    private var timeoutWorkItem: DispatchWorkItem?

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: .any
        )

        let listener = try NWListener(using: params)
        self.listener = listener

        return try await withCheckedThrowingContinuation { continuation in
            self.portContinuation = continuation

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let assignedPort = listener.port?.rawValue, !self.portResolved {
                        self.portResolved = true
                        let cont = self.portContinuation
                        self.portContinuation = nil
                        cont?.resume(returning: assignedPort)
                    }
                case .failed(let error):
                    self.failPort(error)
                    self.failResult(ProviderSyncError.networkError("Loopback listener failed: \(error.localizedDescription)"))
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            listener.start(queue: self.queue)
        }
    }

    func waitForCallback(timeoutSeconds: TimeInterval = 180) async throws -> OAuthCallbackResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: ProviderSyncError.authRequired("OAuth cancelled."))
                    return
                }
                self.resultContinuation = continuation

                let item = DispatchWorkItem { [weak self] in
                    self?.failResult(ProviderSyncError.authRequired("Sign-in timed out. Please try again."))
                    self?.stop()
                }
                self.timeoutWorkItem = item
                self.queue.asyncAfter(deadline: .now() + timeoutSeconds, execute: item)
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.timeoutWorkItem?.cancel()
            self?.timeoutWorkItem = nil
            self?.listener?.cancel()
            self?.listener = nil
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            guard let data, let requestText = String(data: data, encoding: .utf8),
                  let firstLine = requestText.components(separatedBy: "\r\n").first else {
                self.sendResponse(connection: connection, status: "400 Bad Request", html: Self.htmlPage(title: "Invalid Request", body: "Please return to HID Bug and try again."))
                return
            }

            let parts = firstLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.sendResponse(connection: connection, status: "400 Bad Request", html: Self.htmlPage(title: "Invalid Request", body: "Could not read OAuth callback."))
                return
            }

            let target = String(parts[1])
            guard target.hasPrefix("/callback") else {
                // Ignore browser requests like /favicon.ico
                self.sendResponse(connection: connection, status: "404 Not Found", html: Self.htmlPage(title: "Not Found", body: "Ignored request."))
                return
            }

            let components = URLComponents(string: "http://127.0.0.1\(target)")
            let queryItems = components?.queryItems ?? []
            func queryValue(_ name: String) -> String? {
                queryItems.first(where: { $0.name == name })?.value
            }

            let result = OAuthCallbackResult(
                code: queryValue("code"),
                state: queryValue("state"),
                error: queryValue("error"),
                errorDescription: queryValue("error_description")
            )

            if let error = result.error {
                let message = result.errorDescription ?? error
                self.sendResponse(
                    connection: connection,
                    status: "200 OK",
                    html: Self.htmlPage(
                        title: "Sign-in Not Completed",
                        body: "Google returned: \(Self.escapeHTML(message)). You can close this tab and return to HID Bug."
                    )
                )
            } else {
                self.sendResponse(
                    connection: connection,
                    status: "200 OK",
                    html: Self.htmlPage(
                        title: "Connected to HID Bug",
                        body: "Authorization succeeded. You can close this tab and return to HID Bug."
                    )
                )
            }

            self.resolveResult(result)
            self.stop()
        }
    }

    private func sendResponse(connection: NWConnection, status: String, html: String) {
        let bodyData = Data(html.utf8)
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: text/html; charset=utf-8\r
        Content-Length: \(bodyData.count)\r
        Connection: close\r
        \r

        """
        var payload = Data(header.utf8)
        payload.append(bodyData)

        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func failPort(_ error: Error) {
        guard !portResolved else { return }
        portResolved = true
        let cont = portContinuation
        portContinuation = nil
        cont?.resume(throwing: error)
    }

    private func resolveResult(_ result: OAuthCallbackResult) {
        guard !resultResolved else { return }
        resultResolved = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        let cont = resultContinuation
        resultContinuation = nil
        cont?.resume(returning: result)
    }

    private func failResult(_ error: Error) {
        guard !resultResolved else { return }
        resultResolved = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        let cont = resultContinuation
        resultContinuation = nil
        cont?.resume(throwing: error)
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func htmlPage(title: String, body: String) -> String {
        """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8" />
          <title>HID Bug</title>
          <style>
            body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #141518; color: #f4f5f7; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }
            .card { background: #1e2025; border: 1px solid #30333b; border-radius: 14px; padding: 28px 32px; max-width: 400px; text-align: center; }
            h1 { font-size: 18px; margin: 0 0 10px; }
            p { font-size: 13px; line-height: 1.5; color: #b4b8c2; margin: 0; }
          </style>
        </head>
        <body>
          <div class="card">
            <h1>\(title)</h1>
            <p>\(body)</p>
          </div>
        </body>
        </html>
        """
    }
}

public final class GoogleOAuthProvider: CalendarProvider, @unchecked Sendable {
    public let sourceType: CalendarSourceType = .googleOAuth
    public static let readOnlyScope = "https://www.googleapis.com/auth/calendar.readonly"

    private let secrets: SecretStoring
    private let session: URLSession

    public init(secrets: SecretStoring, session: URLSession = .shared) {
        self.secrets = secrets
        self.session = session
    }

    public var isConfigured: Bool {
        guard let clientID = secrets.get(.googleClientID), !clientID.isEmpty else { return false }
        return secrets.get(.googleRefreshToken) != nil || secrets.get(.googleAccessToken) != nil
    }

    public func authenticate(
        clientID: String,
        clientSecret: String?,
        openURL: @Sendable (URL) async -> Void
    ) async throws {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            throw ProviderSyncError.invalidConfiguration("Enter a Google OAuth Desktop Client ID first.")
        }
        guard trimmedID.lowercased().hasSuffix(".apps.googleusercontent.com") else {
            throw ProviderSyncError.invalidConfiguration(
                "Desktop Client ID must end with .apps.googleusercontent.com (from Google Cloud Console). For work Okta SSO without OAuth setup, use Google Calendar Web Sign-In."
            )
        }

        let trimmedSecret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines)
        try secrets.set(trimmedID, for: .googleClientID)
        if let trimmedSecret, !trimmedSecret.isEmpty {
            try secrets.set(trimmedSecret, for: .googleClientSecret)
        } else {
            secrets.delete(.googleClientSecret)
        }

        let verifier = PKCEHelper.generateCodeVerifier()
        let challenge = PKCEHelper.codeChallenge(for: verifier)
        let state = PKCEHelper.generateState()

        let server = LoopbackAuthServer()
        defer { server.stop() }
        let port = try await server.start()
        let redirectURI = "http://127.0.0.1:\(port)/callback"

        var authComponents = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        authComponents.queryItems = [
            URLQueryItem(name: "client_id", value: trimmedID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.readOnlyScope),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent")
        ]

        guard let authURL = authComponents.url else {
            throw ProviderSyncError.invalidConfiguration("Could not construct Google OAuth authorization URL.")
        }

        await openURL(authURL)

        let callback = try await server.waitForCallback(timeoutSeconds: 180)

        if let error = callback.error {
            let desc = callback.errorDescription ?? ""
            if Self.looksLikeWorkspaceBlock(error: error, description: desc) {
                throw ProviderSyncError.workspaceBlocked(
                    "Your Google Workspace organization appears to block unverified OAuth apps (\(error)). Switch to the Secret .ics URL fallback instead."
                )
            }
            throw ProviderSyncError.authRequired("Google sign-in was not completed: \(desc.isEmpty ? error : desc)")
        }

        guard callback.state == state else {
            throw ProviderSyncError.authRequired("OAuth state mismatch. Please try connecting again.")
        }

        guard let code = callback.code, !code.isEmpty else {
            throw ProviderSyncError.authRequired("Google did not return an authorization code.")
        }

        try await exchangeAuthorizationCode(
            code: code,
            clientID: trimmedID,
            clientSecret: trimmedSecret,
            codeVerifier: verifier,
            redirectURI: redirectURI
        )
    }

    public func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        let token = try await validAccessToken(forceRefresh: false)
        do {
            return try await performEventsRequest(accessToken: token, from: start, to: end)
        } catch ProviderSyncError.authRequired {
            // Retry once with a refreshed token
            let refreshed = try await validAccessToken(forceRefresh: true)
            return try await performEventsRequest(accessToken: refreshed, from: start, to: end)
        }
    }

    // MARK: - Token Exchange & Refresh

    private func exchangeAuthorizationCode(
        code: String,
        clientID: String,
        clientSecret: String?,
        codeVerifier: String,
        redirectURI: String
    ) async throws {
        var params: [String: String] = [
            "client_id": clientID,
            "code": code,
            "code_verifier": codeVerifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI
        ]
        if let clientSecret, !clientSecret.isEmpty {
            params["client_secret"] = clientSecret
        }

        let tokenResponse = try await postTokenForm(params)
        try secrets.set(tokenResponse.accessToken, for: .googleAccessToken)
        if let refresh = tokenResponse.refreshToken, !refresh.isEmpty {
            try secrets.set(refresh, for: .googleRefreshToken)
        }
        let expiry = Date().timeIntervalSince1970 + TimeInterval(tokenResponse.expiresIn)
        try secrets.set(String(expiry), for: .googleTokenExpiry)
    }

    public func refreshAccessTokenIfNeeded() async throws -> String {
        try await validAccessToken(forceRefresh: false)
    }

    private func validAccessToken(forceRefresh: Bool) async throws -> String {
        if !forceRefresh,
           let access = secrets.get(.googleAccessToken), !access.isEmpty,
           let expiryRaw = secrets.get(.googleTokenExpiry),
           let expiry = TimeInterval(expiryRaw),
           expiry - Date().timeIntervalSince1970 > 60 {
            return access
        }

        guard let clientID = secrets.get(.googleClientID), !clientID.isEmpty,
              let refreshToken = secrets.get(.googleRefreshToken), !refreshToken.isEmpty else {
            throw ProviderSyncError.authRequired("Google Calendar is not connected. Open Settings to sign in.")
        }

        var params: [String: String] = [
            "client_id": clientID,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        if let secret = secrets.get(.googleClientSecret), !secret.isEmpty {
            params["client_secret"] = secret
        }

        let tokenResponse = try await postTokenForm(params)
        try secrets.set(tokenResponse.accessToken, for: .googleAccessToken)
        let expiry = Date().timeIntervalSince1970 + TimeInterval(tokenResponse.expiresIn)
        try secrets.set(String(expiry), for: .googleTokenExpiry)
        return tokenResponse.accessToken
    }

    private struct TokenPayload: Decodable {
        let accessToken: String
        let expiresIn: Int
        let refreshToken: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
        }
    }

    private struct TokenErrorPayload: Decodable {
        let error: String?
        let errorDescription: String?

        enum CodingKeys: String, CodingKey {
            case error
            case errorDescription = "error_description"
        }
    }

    private func postTokenForm(_ params: [String: String]) async throws -> TokenPayload {
        guard let url = URL(string: "https://oauth2.googleapis.com/token") else {
            throw ProviderSyncError.invalidConfiguration("Invalid OAuth token URL.")
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        let body = params.map { key, value in
            let ek = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let ev = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
        request.httpBody = Data(body.utf8)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw ProviderSyncError.networkError("Could not reach Google OAuth token endpoint.")
        }

        guard let http = response as? HTTPURLResponse else {
            throw ProviderSyncError.networkError("Invalid response from Google OAuth.")
        }

        guard (200...299).contains(http.statusCode) else {
            if let errPayload = try? JSONDecoder().decode(TokenErrorPayload.self, from: data) {
                let err = errPayload.error ?? "token_error"
                let desc = errPayload.errorDescription ?? ""
                if Self.looksLikeWorkspaceBlock(error: err, description: desc) {
                    throw ProviderSyncError.workspaceBlocked(
                        "Google Workspace blocked token access (\(err)). Use the Secret .ics URL fallback instead."
                    )
                }
                if err == "invalid_grant" {
                    throw ProviderSyncError.tokenRefreshFailed("Google session expired. Please reconnect in Settings.")
                }
                throw ProviderSyncError.authRequired("Google OAuth failed: \(desc.isEmpty ? err : desc)")
            }
            throw ProviderSyncError.authRequired("Google OAuth token exchange failed (HTTP \(http.statusCode)).")
        }

        do {
            return try JSONDecoder().decode(TokenPayload.self, from: data)
        } catch {
            throw ProviderSyncError.authRequired("Unexpected response while reading Google OAuth tokens.")
        }
    }

    // MARK: - Google Calendar Events API

    private struct GoogleEventsResponse: Decodable {
        let items: [GoogleEventItem]?
    }

    private struct GoogleEventItem: Decodable {
        let id: String
        let status: String?
        let summary: String?
        let description: String?
        let location: String?
        let eventType: String?
        let hangoutLink: String?
        let start: GoogleEventDateTime?
        let end: GoogleEventDateTime?
        let attendees: [GoogleAttendee]?
        let conferenceData: GoogleConferenceData?
    }

    private struct GoogleEventDateTime: Decodable {
        let date: String?
        let dateTime: String?
    }

    private struct GoogleAttendee: Decodable {
        let isSelf: Bool?
        let responseStatus: String?

        enum CodingKeys: String, CodingKey {
            case isSelf = "self"
            case responseStatus
        }
    }

    private struct GoogleConferenceData: Decodable {
        let entryPoints: [GoogleEntryPoint]?
    }

    private struct GoogleEntryPoint: Decodable {
        let uri: String?
        let entryPointType: String?
    }

    private func performEventsRequest(accessToken: String, from start: Date, to end: Date) async throws -> [CalendarEvent] {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]

        var components = URLComponents(string: "https://www.googleapis.com/calendar/v3/calendars/primary/events")!
        components.queryItems = [
            URLQueryItem(name: "singleEvents", value: "true"),
            URLQueryItem(name: "orderBy", value: "startTime"),
            URLQueryItem(name: "timeMin", value: isoFormatter.string(from: start)),
            URLQueryItem(name: "timeMax", value: isoFormatter.string(from: end)),
            URLQueryItem(name: "maxResults", value: "250")
        ]

        guard let url = components.url else {
            throw ProviderSyncError.invalidConfiguration("Invalid Google Calendar API URL.")
        }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw ProviderSyncError.networkError("Could not reach Google Calendar API.")
        }

        guard let http = response as? HTTPURLResponse else {
            throw ProviderSyncError.networkError("Invalid response from Google Calendar API.")
        }

        if http.statusCode == 401 {
            throw ProviderSyncError.authRequired("Google session expired. Re-authenticating...")
        }
        if http.statusCode == 403 {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            if Self.looksLikeWorkspaceBlock(error: "forbidden", description: bodyText) {
                throw ProviderSyncError.workspaceBlocked(
                    "Your Google Workspace org denied Calendar API access. Switch to the Secret .ics URL fallback."
                )
            }
            throw ProviderSyncError.authRequired("Google Calendar access denied (HTTP 403). Check calendar.readonly scope.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw ProviderSyncError.networkError("Google Calendar API returned HTTP \(http.statusCode).")
        }

        let decoded: GoogleEventsResponse
        do {
            decoded = try JSONDecoder().decode(GoogleEventsResponse.self, from: data)
        } catch {
            throw ProviderSyncError.networkError("Failed to decode Google Calendar events.")
        }

        let fractionalISO = ISO8601DateFormatter()
        fractionalISO.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let dayFormatter = DateFormatter()
        dayFormatter.calendar = Calendar(identifier: .gregorian)
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.timeZone = .current
        dayFormatter.dateFormat = "yyyy-MM-dd"

        return (decoded.items ?? []).compactMap { item in
            guard let startInfo = item.start, let endInfo = item.end else { return nil }

            let isAllDay = startInfo.date != nil && startInfo.dateTime == nil
            let startDate: Date?
            let endDate: Date?

            if isAllDay {
                startDate = startInfo.date.flatMap { dayFormatter.date(from: $0) }
                endDate = endInfo.date.flatMap { dayFormatter.date(from: $0) }
            } else {
                startDate = startInfo.dateTime.flatMap { fractionalISO.date(from: $0) ?? isoFormatter.date(from: $0) }
                endDate = endInfo.dateTime.flatMap { fractionalISO.date(from: $0) ?? isoFormatter.date(from: $0) }
            }

            guard let startDate, let endDate, endDate > startDate else { return nil }

            let eventType: CalendarEventType
            switch item.eventType {
            case "outOfOffice": eventType = .outOfOffice
            case "workingLocation": eventType = .workingLocation
            case "focusTime": eventType = .focusTime
            default: eventType = .standard
            }

            let responseStatus: AttendeeResponseStatus
            if let selfAttendee = item.attendees?.first(where: { $0.isSelf == true }) {
                switch selfAttendee.responseStatus {
                case "accepted": responseStatus = .accepted
                case "tentative": responseStatus = .tentative
                case "needsAction": responseStatus = .needsAction
                case "declined": responseStatus = .declined
                default: responseStatus = .unknown
                }
            } else {
                responseStatus = .accepted
            }

            let conferenceEntries = item.conferenceData?.entryPoints?.compactMap(\.uri) ?? []
            let meetURL = MeetLinkExtractor.extractMeetURL(
                hangoutLink: item.hangoutLink,
                conferenceEntryPoints: conferenceEntries,
                location: item.location,
                description: item.description
            )

            return CalendarEvent(
                id: item.id,
                title: item.summary ?? "Untitled Meeting",
                startDate: startDate,
                endDate: endDate,
                isAllDay: isAllDay,
                isCancelled: item.status == "cancelled",
                responseStatus: responseStatus,
                eventType: eventType,
                meetURL: meetURL,
                location: item.location,
                calendarName: "Primary"
            )
        }
    }

    private static func looksLikeWorkspaceBlock(error: String, description: String) -> Bool {
        let haystack = (error + " " + description).lowercased()
        let signals = [
            "org_internal",
            "admin_policy_enforced",
            "access_denied",
            "blocked",
            "unverified",
            "organization",
            "policy",
            "not approved"
        ]
        return signals.contains { haystack.contains($0) }
    }
}
