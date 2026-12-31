import Foundation

public enum MeetLinkExtractor {
    private static let meetingCodeRegex = try! NSRegularExpression(
        pattern: #"^/(?:[a-z]{3}-[a-z]{4}-[a-z]{3}|lookup/[A-Za-z0-9_-]+)/?$"#,
        options: [.caseInsensitive]
    )

    private static let urlCandidateRegex = try! NSRegularExpression(
        pattern: #"https?://meet\.google\.com/(?:[a-z]{3}-[a-z]{4}-[a-z]{3}|lookup/[A-Za-z0-9_-]+)"#,
        options: [.caseInsensitive]
    )

    private static let trailingTrimSet = CharacterSet(charactersIn: ".,;)>]\"'}")
    private static let leadingTrimSet = CharacterSet(charactersIn: "<([\"'{")

    /// Extracts the first valid Google Meet URL following strict source precedence.
    public static func extractMeetURL(
        hangoutLink: String?,
        conferenceEntryPoints: [String] = [],
        location: String? = nil,
        description: String? = nil
    ) -> URL? {
        if let hangoutLink, let url = validateSingleOrExtract(hangoutLink) {
            return url
        }
        for entry in conferenceEntryPoints {
            if let url = validateSingleOrExtract(entry) {
                return url
            }
        }
        if let location, let url = extractMeetURL(from: location) {
            return url
        }
        if let description, let url = extractMeetURL(from: description) {
            return url
        }
        return nil
    }

    /// Scans arbitrary text (plain text or HTML) for a valid `meet.google.com` meeting link.
    public static func extractMeetURL(from text: String) -> URL? {
        guard !text.isEmpty else { return nil }

        // Decode common HTML entities before matching
        let normalized = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")

        let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        let matches = urlCandidateRegex.matches(in: normalized, options: [], range: range)

        for match in matches {
            guard let swiftRange = Range(match.range, in: normalized) else { continue }
            let candidate = String(normalized[swiftRange])
            // Ensure the match isn't part of a spoofed host prefix/suffix (e.g. `evil-meet.google.com/abc-defg-hij` or `meet.google.com.evil.com/...`)
            if let url = validateStrictMeetURL(candidate) {
                // Verify character immediately before match is not alphanumeric/hyphen/dot
                if swiftRange.lowerBound > normalized.startIndex {
                    let prevChar = normalized[normalized.index(before: swiftRange.lowerBound)]
                    if prevChar.isLetter || prevChar.isNumber || prevChar == "." || prevChar == "-" {
                        continue
                    }
                }
                return url
            }
        }
        return nil
    }

    private static func validateSingleOrExtract(_ raw: String) -> URL? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: leadingTrimSet)
            .trimmingCharacters(in: trailingTrimSet)

        if let direct = validateStrictMeetURL(trimmed) {
            return direct
        }
        return extractMeetURL(from: raw)
    }

    private static func validateStrictMeetURL(_ raw: String) -> URL? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: leadingTrimSet)
            .trimmingCharacters(in: trailingTrimSet)

        guard var components = URLComponents(string: cleaned),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host?.lowercased(),
              host == "meet.google.com" else {
            return nil
        }

        let path = components.path
        let pathRange = NSRange(path.startIndex..<path.endIndex, in: path)
        guard meetingCodeRegex.firstMatch(in: path, options: [], range: pathRange) != nil else {
            return nil
        }

        components.scheme = "https"
        components.host = "meet.google.com"
        return components.url
    }
}
