import Foundation
@testable import HIDBugProviders
import XCTest

final class MeetLinkExtractorTests: XCTestCase {
    func testPrecedenceOrder() {
        let result = MeetLinkExtractor.extractMeetURL(
            hangoutLink: "https://meet.google.com/aaa-bbbb-ccc",
            conferenceEntryPoints: ["https://meet.google.com/ddd-eeee-fff"],
            location: "https://meet.google.com/ggg-hhhh-iii",
            description: "https://meet.google.com/jjj-kkkk-lll"
        )
        XCTAssertEqual(result?.absoluteString, "https://meet.google.com/aaa-bbbb-ccc")

        let fromConf = MeetLinkExtractor.extractMeetURL(
            hangoutLink: nil,
            conferenceEntryPoints: ["https://zoom.us/j/123456", "https://meet.google.com/ddd-eeee-fff"],
            location: "https://meet.google.com/ggg-hhhh-iii"
        )
        XCTAssertEqual(fromConf?.absoluteString, "https://meet.google.com/ddd-eeee-fff")
    }

    func testExtractionFromNoisyTextAndHTML() {
        let html = #"<p>Join (<a href="https://meet.google.com/abc-defg-hij">link</a>).</p>"#
        XCTAssertEqual(MeetLinkExtractor.extractMeetURL(from: html)?.absoluteString, "https://meet.google.com/abc-defg-hij")

        let lookup = "Call: <https://meet.google.com/lookup/a1b2c3d4_xyz>, thanks!"
        XCTAssertEqual(MeetLinkExtractor.extractMeetURL(from: lookup)?.absoluteString, "https://meet.google.com/lookup/a1b2c3d4_xyz")

        let trailingPunct = "https://meet.google.com/mno-pqrs-tuv);"
        XCTAssertEqual(MeetLinkExtractor.extractMeetURL(from: trailingPunct)?.absoluteString, "https://meet.google.com/mno-pqrs-tuv")
    }

    func testRejectsSpoofedAndNonMeetDomains() {
        XCTAssertNil(MeetLinkExtractor.extractMeetURL(from: "https://evil-meet.google.com/abc-defg-hij"))
        XCTAssertNil(MeetLinkExtractor.extractMeetURL(from: "https://meet.google.com.attacker.com/abc-defg-hij"))
        XCTAssertNil(MeetLinkExtractor.extractMeetURL(from: "https://zoom.us/j/987654321"))
        XCTAssertNil(MeetLinkExtractor.extractMeetURL(from: "https://meet.google.com/not-a-valid-code"))
        XCTAssertNil(MeetLinkExtractor.extractMeetURL(from: ""))
    }
}
