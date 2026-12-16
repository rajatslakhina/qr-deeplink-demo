import Foundation
import Testing
@testable import QRDeepLinkDemo

struct QRPayloadTests {
    @Test func parsesLandingPageLink() throws {
        let url = try #require(URL(string: "http://192.168.1.5:8000/?src=poster&cmp=diwali&med=print&ref=store42&ts=1765000000&city=Gurugram"))
        let p = try #require(QRPayload(url: url))
        #expect(p.source == "poster")
        #expect(p.campaign == "diwali")
        #expect(p.medium == "print")
        #expect(p.referrer == "store42")
        #expect(p.createdAt == Date(timeIntervalSince1970: 1_765_000_000))
        #expect(p.extras == ["city": "Gurugram"])
    }

    @Test func parsesSchemeLinkAndHidesInternalKeys() throws {
        let p = try #require(QRPayload(scannedString: " qrdemo://open?src=flyer&_h=1&_copied=5 "))
        #expect(p.source == "flyer")
        #expect(p.extras.isEmpty)
    }

    @Test(arguments: ["https://example.com/?cmp=x", "hello world", "ftp://x/?src=a", "mailto:a@b.c"])
    func rejectsCodesWithoutOurData(_ text: String) {
        #expect(QRPayload(scannedString: text) == nil)
    }

    @Test func capsValuesAndExtras() throws {
        let long = String(repeating: "a", count: 1000)
        var items = [URLQueryItem(name: "src", value: long)]
        items += (0..<50).map { URLQueryItem(name: "k\($0)", value: "v") }
        let p = try #require(QRPayload(queryItems: items, rawLink: ""))
        #expect(p.source.count == QRPayload.maxValueLength)
        #expect(p.extras.count == QRPayload.maxExtras)
    }

    @Test func tokenRoundTrip() throws {
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let token = QRPayload.makeToken(query: "src=poster&cmp=diwali%20sale&ref=r1", copiedAt: now)
        guard case .valid(let p) = QRPayload.decodeToken(token, now: now.addingTimeInterval(60)) else {
            Issue.record("expected valid token"); return
        }
        #expect(p.source == "poster")
        #expect(p.campaign == "diwali sale")
        #expect(p.extras.isEmpty)
    }

    @Test func tokenMatchesLandingPageEncoding() {
        // Output of the page's JS: btoa("src=a&_copied=1765000000") made URL-safe.
        let token = "qrdemo-v1:c3JjPWEmX2NvcGllZD0xNzY1MDAwMDAw"
        #expect(QRPayload.makeToken(query: "src=a", copiedAt: Date(timeIntervalSince1970: 1_765_000_000)) == token)
    }

    @Test func expiredAndFutureTokens() {
        let copied = Date(timeIntervalSince1970: 1_765_000_000)
        let token = QRPayload.makeToken(query: "src=a", copiedAt: copied)
        #expect(QRPayload.decodeToken(token, now: copied.addingTimeInterval(QRPayload.tokenLifetime + 1)) == .expired)
        #expect(QRPayload.decodeToken(token, now: copied.addingTimeInterval(-600)) == .expired)
    }

    @Test func foreignAndDamagedTokens() {
        let now = Date()
        #expect(QRPayload.decodeToken("my password", now: now) == .notOurs)
        #expect(QRPayload.decodeToken("qrdemo-v1:!!!", now: now) == .invalid)
        // Valid base64 but no _copied marker.
        #expect(QRPayload.decodeToken("qrdemo-v1:" + Data("src=a".utf8).base64URLEncodedString(), now: now) == .invalid)
        // Fresh marker but no src.
        #expect(QRPayload.decodeToken(QRPayload.makeToken(query: "cmp=a", copiedAt: now), now: now) == .invalid)
    }
}
