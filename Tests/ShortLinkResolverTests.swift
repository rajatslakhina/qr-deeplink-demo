import Foundation
import Testing
@testable import QRDeepLinkDemo

struct ShortLinkResolverTests {
    private static func resolver(
        local: Bool = true,
        status: Int = 200,
        body: String = #"{"src":"poster","cmp":"launch-demo","ref":"store-042","city":"New Delhi"}"#,
        seen: URLBox = URLBox()
    ) -> ShortLinkResolver {
        ShortLinkResolver(allowedHosts: ["Go.Example.com"], allowsLocalHosts: local) { url in
            seen.url = url
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    @Test(arguments: [
        "https://go.example.com/qr/poster-042",
        "https://GO.EXAMPLE.COM/qr/poster-042/",
        "http://192.168.1.3:8000/qr/poster-042",
        "http://localhost:8000/qr/poster-042",
        "http://172.20.0.5/qr/poster-042",
    ])
    func acceptsShortLinksOnTrustedHosts(_ link: String) {
        #expect(Self.resolver().linkID(in: URL(string: link)!) == "poster-042")
    }

    @Test(arguments: [
        "https://evil.example.net/qr/poster-042",   // untrusted host
        "https://go.example.com/qr/",               // no ID
        "https://go.example.com/qr/a/b",            // extra path
        "https://go.example.com/x/poster-042",      // wrong prefix
        "https://go.example.com/qr/poster%20042",   // bad characters
        "qrdemo://open?src=poster",                 // custom scheme
        "http://8.8.8.8/qr/poster-042",             // public IP
        "http://172.32.0.1/qr/poster-042",          // outside 172.16/12
    ])
    func rejectsOtherLinks(_ link: String) {
        #expect(Self.resolver().linkID(in: URL(string: link)!) == nil)
    }

    @Test func releaseBuildsTrustOnlyListedHosts() {
        let resolver = Self.resolver(local: false)
        #expect(resolver.linkID(in: URL(string: "http://192.168.1.3:8000/qr/poster-042")!) == nil)
        #expect(resolver.linkID(in: URL(string: "https://go.example.com/qr/poster-042")!) == "poster-042")
    }

    @Test func resolvesFieldsFromTheLinkServer() async throws {
        let seen = URLBox()
        let link = URL(string: "http://192.168.1.3:8000/qr/poster-042?utm=x#frag")!
        let payload = try await Self.resolver(seen: seen).resolve(link)
        #expect(seen.url?.absoluteString == "http://192.168.1.3:8000/api/links/poster-042")
        #expect(payload.source == "poster")
        #expect(payload.campaign == "launch-demo")
        #expect(payload.referrer == "store-042")
        #expect(payload.extras == ["city": "New Delhi", "id": "poster-042"])
        #expect(payload.rawLink == link.absoluteString)
    }

    @Test func unknownLinkThrows() async {
        await #expect(throws: ShortLinkResolver.ResolveError.unknownLink) {
            try await Self.resolver(status: 404, body: #"{"error":"unknown link"}"#)
                .resolve(URL(string: "https://go.example.com/qr/nope")!)
        }
    }

    @Test(arguments: [
        (500, #"{"src":"poster"}"#),        // server error
        (200, #"{"src":1}"#),               // non-string value
        (200, #"{"cmp":"no-source"}"#),     // missing src
        (200, "not json"),
    ])
    func badResponsesThrow(_ status: Int, _ body: String) async {
        await #expect(throws: ShortLinkResolver.ResolveError.badResponse) {
            try await Self.resolver(status: status, body: body)
                .resolve(URL(string: "https://go.example.com/qr/poster-042")!)
        }
    }
}

/// Records the URL the resolver fetched.
final class URLBox: @unchecked Sendable {
    var url: URL?
}
