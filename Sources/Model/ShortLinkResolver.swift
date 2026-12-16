import Foundation

/// Turns a short QR link (`https://<host>/qr/<id>`) into a payload by asking the link's
/// server for the data behind the ID (`/api/links/<id>`).
///
/// Short links arrive as Universal Links or from the in-app scanner. Only hosts the app
/// trusts are contacted: the `QRLinkHosts` Info.plist list (the Universal Links domain)
/// and, in debug builds, localhost and private LAN addresses for the local demo server.
struct ShortLinkResolver: Sendable {
    enum ResolveError: Error, Equatable {
        case unknownLink
        case badResponse
    }

    typealias Fetch = @Sendable (URL) async throws -> (Data, URLResponse)

    let allowedHosts: Set<String>
    let allowsLocalHosts: Bool
    let fetch: Fetch

    init(allowedHosts: Set<String>, allowsLocalHosts: Bool, fetch: @escaping Fetch) {
        self.allowedHosts = Set(allowedHosts.map { $0.lowercased() })
        self.allowsLocalHosts = allowsLocalHosts
        self.fetch = fetch
    }

    /// The app's resolver: hosts from Info.plist, local hosts in debug builds only.
    static func live(bundle: Bundle = .main) -> ShortLinkResolver {
        let hosts = (bundle.object(forInfoDictionaryKey: "QRLinkHosts") as? String ?? "")
            .split(separator: " ").map(String.init)
        #if DEBUG
        let local = true
        #else
        let local = false
        #endif
        return ShortLinkResolver(allowedHosts: Set(hosts), allowsLocalHosts: local) {
            try await URLSession.shared.data(from: $0)
        }
    }

    /// The link ID, if `url` is a short link on a trusted host.
    func linkID(in url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host()?.lowercased(), isTrusted(host) else { return nil }
        let parts = url.path().split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0] == "qr" else { return nil }
        let id = String(parts[1])
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        guard (1...64).contains(id.count), id.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return id
    }

    func resolve(_ url: URL) async throws -> QRPayload {
        guard let id = linkID(in: url),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw ResolveError.unknownLink
        }
        components.path = "/api/links/\(id)"
        components.query = nil
        components.fragment = nil
        guard let apiURL = components.url else { throw ResolveError.unknownLink }

        let (data, response) = try await fetch(apiURL)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw ResolveError.badResponse }
        if status == 404 { throw ResolveError.unknownLink }
        guard status == 200, data.count <= QRPayload.maxTokenLength,
              let fields = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw ResolveError.badResponse
        }
        let items = fields.map { URLQueryItem(name: $0.key, value: $0.value) } + [URLQueryItem(name: "id", value: id)]
        guard let payload = QRPayload(queryItems: items, rawLink: url.absoluteString) else {
            throw ResolveError.badResponse
        }
        return payload
    }

    /// `scheme://host[:port]` of `url` when the app may talk to that host, else nil.
    func trustedOrigin(of url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host()?.lowercased(), isTrusted(host) else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = url.port
        return components.url
    }

    private func isTrusted(_ host: String) -> Bool {
        if allowedHosts.contains(host) { return true }
        guard allowsLocalHosts else { return false }
        if host == "localhost" || host.hasSuffix(".local") { return true }
        let octets = host.split(separator: ".").compactMap { UInt8($0) }
        guard octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (192, 168): return true
        case (172, 16...31): return true
        default: return false
        }
    }
}
