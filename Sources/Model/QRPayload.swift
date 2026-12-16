import Foundation

/// The data a QR code carries for this app.
///
/// One parser serves every way in: a QR scanned in the app, a `qrdemo://` link opened by
/// the iPhone Camera or Safari, a landing-page link, and the clipboard token the landing
/// page leaves for the first launch after install. All of them end up as the same query
/// string (`src=..&cmp=..&med=..&ref=..&ts=..&any=extra`).
struct QRPayload: Equatable, Sendable {
    static let scheme = "qrdemo"
    static let tokenPrefix = "qrdemo-v1:"
    static let tokenLifetime: TimeInterval = 24 * 60 * 60
    static let maxExtras = 20
    static let maxKeyLength = 64
    static let maxValueLength = 256
    static let maxTokenLength = 8192

    var source: String
    var campaign: String?
    var medium: String?
    var referrer: String?
    /// When the QR code was made (`ts`, Unix seconds), if the code says.
    var createdAt: Date?
    var extras: [String: String]
    /// The link as it arrived, for display.
    var rawLink: String
    /// The link server's origin (`_o`, set by the landing page), so the app knows where to
    /// report events for links that don't carry a host (`qrdemo://`, clipboard token).
    var origin: String?

    /// Builds a payload from query items. `src` is required; keys starting with `_` are
    /// internal markers and never shown. Input comes from untrusted QR codes, so keys and
    /// values are length-capped and the number of extras is limited.
    init?(queryItems: [URLQueryItem], rawLink: String) {
        var values: [String: String] = [:]
        for item in queryItems {
            guard let value = item.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty,
                  !item.name.isEmpty,
                  item.name.count <= Self.maxKeyLength else { continue }
            values[item.name] = String(value.prefix(Self.maxValueLength))
        }
        guard let source = values.removeValue(forKey: "src") else { return nil }
        origin = values["_o"]
        self.source = source
        campaign = values.removeValue(forKey: "cmp")
        medium = values.removeValue(forKey: "med")
        referrer = values.removeValue(forKey: "ref")
        createdAt = values.removeValue(forKey: "ts")
            .flatMap(TimeInterval.init)
            .map(Date.init(timeIntervalSince1970:))
        extras = Dictionary(
            uniqueKeysWithValues: values
                .filter { !$0.key.hasPrefix("_") }
                .sorted { $0.key < $1.key }
                .prefix(Self.maxExtras)
                .map { ($0.key, $0.value) }
        )
        self.rawLink = rawLink
    }

    /// The payload as query items, for storing it and rebuilding it with `init(queryItems:rawLink:)`.
    var queryItems: [URLQueryItem] {
        var items = [URLQueryItem(name: "src", value: source)]
        let named: [(String, String?)] = [
            ("cmp", campaign), ("med", medium), ("ref", referrer),
            ("ts", createdAt.map { String(Int($0.timeIntervalSince1970)) }), ("_o", origin),
        ]
        items += named.compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
        items += extras.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return items
    }

    /// Accepts `qrdemo://open?...` links and http(s) landing-page links.
    init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              [Self.scheme, "http", "https"].contains(scheme) else { return nil }
        self.init(queryItems: components.queryItems ?? [], rawLink: url.absoluteString)
    }

    /// Text read from a QR code.
    init?(scannedString: String) {
        let trimmed = scannedString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= Self.maxTokenLength, let url = URL(string: trimmed) else { return nil }
        self.init(url: url)
    }

    // MARK: - Clipboard token

    enum TokenResult: Equatable {
        /// The clipboard holds something else. Leave it alone.
        case notOurs
        /// Our prefix, but the rest is damaged.
        case invalid
        /// Ours, but copied more than `tokenLifetime` ago (or in the future).
        case expired
        case valid(QRPayload)

        var isOurs: Bool { self != .notOurs }
    }

    /// Token format, shared with `Web/index.html`:
    /// `qrdemo-v1:` + base64url(query string + `&_copied=<unix seconds>`).
    static func decodeToken(_ string: String, now: Date) -> TokenResult {
        guard string.hasPrefix(tokenPrefix) else { return .notOurs }
        let encoded = string.dropFirst(tokenPrefix.count)
        guard encoded.count <= maxTokenLength,
              let data = Data(base64URLEncoded: String(encoded)),
              let query = String(data: data, encoding: .utf8),
              let components = URLComponents(string: "\(scheme)://open?\(query)"),
              let items = components.queryItems,
              let copiedAt = items.first(where: { $0.name == "_copied" })?.value.flatMap(TimeInterval.init)
        else { return .invalid }

        let age = now.timeIntervalSince1970 - copiedAt
        // A few minutes of clock skew between the page and the app are tolerated.
        guard age <= tokenLifetime, age >= -300 else { return .expired }
        guard let payload = QRPayload(queryItems: items, rawLink: components.url?.absoluteString ?? query)
        else { return .invalid }
        return .valid(payload)
    }

    /// Mirrors the landing page's token writer. Used by tests and debug tools.
    static func makeToken(query: String, copiedAt: Date) -> String {
        let full = query + "&_copied=\(Int(copiedAt.timeIntervalSince1970))"
        return tokenPrefix + Data(full.utf8).base64URLEncodedString()
    }
}

extension Data {
    init?(base64URLEncoded string: String) {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        self.init(base64Encoded: base64)
    }

    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
