import Foundation

/// Sends funnel events (`clip_open`, `install`, `open`) to the link server's `/api/events`.
/// Fire and forget: a lost event must never block or break the user's flow.
struct EventClient: Sendable {
    typealias Send = @Sendable (URLRequest) async throws -> Void

    let send: Send

    static let live = EventClient { request in
        _ = try await URLSession.shared.data(for: request)
    }

    /// Builds the request. `origin` must already be a trusted host (see `ShortLinkResolver`).
    static func request(
        type: String, origin: URL, installID: String, linkID: String?, props: [String: String]
    ) -> URLRequest? {
        guard let url = URL(string: "/api/events", relativeTo: origin)?.absoluteURL else { return nil }
        var body: [String: Any] = ["type": type, "install_id": installID, "props": props]
        body["link_id"] = linkID
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    func post(type: String, origin: URL, installID: String, linkID: String?, props: [String: String]) {
        guard let request = Self.request(type: type, origin: origin, installID: installID, linkID: linkID, props: props)
        else { return }
        let send = send
        Task.detached { try? await send(request) }
    }
}
