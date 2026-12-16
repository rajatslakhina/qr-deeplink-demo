import Foundation
import Testing
@testable import QRDeepLinkDemo

/// Collects the requests `EventClient` sends (it sends from a detached task).
actor SentRequests {
    private(set) var all: [URLRequest] = []
    func add(_ request: URLRequest) { all.append(request) }

    /// Waits up to a second for `count` requests.
    func waitFor(_ count: Int) async -> [URLRequest] {
        for _ in 0..<100 where all.count < count { try? await Task.sleep(for: .milliseconds(10)) }
        return all
    }
}

private func body(_ request: URLRequest) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
}

struct HandoffStoreTests {
    private func store() -> HandoffStore { HandoffStore(defaults: UserDefaults(suiteName: UUID().uuidString)!) }

    @Test func pendingRoundTripsOnceWithOriginAndExtras() throws {
        let store = store()
        let payload = try #require(QRPayload(scannedString: "https://go.example.com/?src=poster&cmp=a%20b&ts=1796860800&city=New%20Delhi&id=poster-042"))
        store.save(.init(payload: payload, origin: URL(string: "http://192.168.1.3:8000")))

        let pending = try #require(store.takePending())
        #expect(pending.payload.source == "poster")
        #expect(pending.payload.campaign == "a b")
        #expect(pending.payload.createdAt == payload.createdAt)
        #expect(pending.payload.extras == ["city": "New Delhi", "id": "poster-042"])
        #expect(pending.payload.rawLink == payload.rawLink)
        #expect(pending.origin?.absoluteString == "http://192.168.1.3:8000")
        #expect(store.takePending() == nil)
    }

    @Test func installIDIsStableLowercaseUUID() {
        let store = store()
        let id = store.installID
        #expect(UUID(uuidString: id) != nil)
        #expect(id == id.lowercased())
        #expect(store.installID == id)
    }

    @Test func damagedRecordIsDropped() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(["query": "cmp=no-source", "rawLink": "x"], forKey: "handoff.pending")
        #expect(HandoffStore(defaults: defaults).takePending() == nil)
    }
}

struct PayloadOriginTests {
    @Test func originComesFromUnderscoreOAndStaysOutOfExtras() throws {
        let p = try #require(QRPayload(scannedString: "qrdemo://open?src=poster&_o=http%3A%2F%2F192.168.1.3%3A8000&city=X"))
        #expect(p.origin == "http://192.168.1.3:8000")
        #expect(p.extras == ["city": "X"])
        let rebuilt = try #require(QRPayload(queryItems: p.queryItems, rawLink: p.rawLink))
        #expect(rebuilt == p)
    }

    @Test func trustedOriginKeepsPortAndRejectsOthers() {
        let resolver = ShortLinkResolver(allowedHosts: ["go.example.com"], allowsLocalHosts: true) { _ in throw URLError(.badURL) }
        #expect(resolver.trustedOrigin(of: URL(string: "http://192.168.1.3:8000/qr/x?y=1")!)?.absoluteString == "http://192.168.1.3:8000")
        #expect(resolver.trustedOrigin(of: URL(string: "https://go.example.com/qr/x")!)?.absoluteString == "https://go.example.com")
        #expect(resolver.trustedOrigin(of: URL(string: "https://evil.example.net/")!) == nil)
        #expect(resolver.trustedOrigin(of: URL(string: "qrdemo://open?src=x")!) == nil)
    }
}

struct EventClientTests {
    @Test func buildsJSONPostToEventsEndpoint() throws {
        let request = try #require(EventClient.request(
            type: "install", origin: URL(string: "http://192.168.1.3:8000")!,
            installID: "0b7d3c1e-9a52-4b1f-8f1e-2a6f3c9d4e10", linkID: "poster-042", props: ["device": "iPhone"]))
        #expect(request.url?.absoluteString == "http://192.168.1.3:8000/api/events")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let json = body(request)
        #expect(json["type"] as? String == "install")
        #expect(json["link_id"] as? String == "poster-042")
        #expect(json["install_id"] as? String == "0b7d3c1e-9a52-4b1f-8f1e-2a6f3c9d4e10")
        #expect(json["props"] as? [String: String] == ["device": "iPhone"])
    }

    @Test func omitsMissingLinkID() throws {
        let request = try #require(EventClient.request(
            type: "open", origin: URL(string: "https://go.example.com")!, installID: "x", linkID: nil, props: [:]))
        #expect(body(request)["link_id"] == nil)
    }
}

@MainActor
struct AppModelHandoffTests {
    private let resolver = ShortLinkResolver(allowedHosts: [], allowsLocalHosts: true) { _ in throw URLError(.badURL) }

    private func model(board: FakePasteboard, store: HandoffStore, sent: SentRequests) -> AppModel {
        let handoff = ClipboardHandoff(pasteboard: board, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        return AppModel(handoff: handoff, resolver: resolver, store: store, events: EventClient { await sent.add($0) })
    }

    @Test func firstLaunchTakesAppClipDataReportsInstallAndSkipsClipboard() async throws {
        let store = HandoffStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let clipInstallID = store.installID   // created by the App Clip
        let payload = try #require(QRPayload(scannedString: "http://192.168.1.3:8000/?src=poster&id=poster-042"))
        store.save(.init(payload: payload, origin: URL(string: "http://192.168.1.3:8000")))
        let board = FakePasteboard()
        board.denyRead = true   // any clipboard read would come back refused
        board.stored = "something"
        let sent = SentRequests()
        let model = model(board: board, store: store, sent: sent)

        model.runFirstLaunchCheck()

        #expect(model.latest?.channel == .appClip)
        #expect(model.latest?.payload.source == "poster")
        #expect(model.awaitingPaste == false)
        #expect(model.isFirstLaunch == false)
        let requests = await sent.waitFor(1)
        #expect(requests.count == 1)
        #expect(requests.first?.url?.absoluteString == "http://192.168.1.3:8000/api/events")
        let json = body(try #require(requests.first))
        #expect(json["type"] as? String == "install")
        #expect(json["install_id"] as? String == clipInstallID)
        #expect(json["link_id"] as? String == "poster-042")
    }

    @Test func clipboardInstallReportsToLandingPageOrigin() async throws {
        let board = FakePasteboard()
        board.stored = QRPayload.makeToken(query: "src=poster&id=poster-042&_o=http%3A%2F%2Flocalhost%3A8000", copiedAt: Date())
        let sent = SentRequests()
        let model = model(board: board, store: HandoffStore(defaults: UserDefaults(suiteName: UUID().uuidString)!), sent: sent)

        model.runFirstLaunchCheck()

        #expect(model.latest?.channel == .deferredClipboard)
        let requests = await sent.waitFor(1)
        #expect(requests.first?.url?.absoluteString == "http://localhost:8000/api/events")
        #expect(body(try #require(requests.first))["type"] as? String == "install")
    }

    @Test func untrustedOriginSendsNothing() async {
        let sent = SentRequests()
        let model = model(board: FakePasteboard(), store: HandoffStore(defaults: UserDefaults(suiteName: UUID().uuidString)!), sent: sent)
        model.handleOpenURL(URL(string: "https://evil.example.net/?src=poster")!)
        #expect(model.latest?.payload.source == "poster")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await sent.all.isEmpty)
    }
}
