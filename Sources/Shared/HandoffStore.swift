import Foundation

/// Data the App Clip leaves for the full app, in the shared App Group container.
///
/// The App Clip and the full app both list the App Group in their entitlements, so they
/// read the same `UserDefaults` suite. When the user installs the full app after using the
/// App Clip, the full app finds the scanned link and the install ID here on first launch.
/// Without the entitlement (free Personal Team builds) the suite is simply not shared.
struct HandoffStore: @unchecked Sendable {
    static let appGroup = "group.com.rajatslakhina.QRDeepLinkDemo"
    private static let installIDKey = "handoff.installID"
    private static let pendingKey = "handoff.pending"

    struct Pending: Equatable {
        var payload: QRPayload
        /// Where the App Clip found the data: the link server's origin, for events.
        var origin: URL?
    }

    let defaults: UserDefaults

    init(defaults: UserDefaults = UserDefaults(suiteName: HandoffStore.appGroup) ?? .standard) {
        self.defaults = defaults
    }

    /// One random ID per device, created by whichever runs first (App Clip or app). It ties
    /// App Clip events to the later install without any device fingerprinting.
    var installID: String {
        if let id = defaults.string(forKey: Self.installIDKey) { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: Self.installIDKey)
        return id
    }

    func save(_ pending: Pending) {
        var components = URLComponents()
        components.queryItems = pending.payload.queryItems
        var record = ["query": components.percentEncodedQuery ?? "", "rawLink": pending.payload.rawLink]
        record["origin"] = pending.origin?.absoluteString
        defaults.set(record, forKey: Self.pendingKey)
    }

    /// Reads the App Clip's data once and removes it.
    func takePending() -> Pending? {
        guard let record = defaults.dictionary(forKey: Self.pendingKey) as? [String: String] else { return nil }
        defaults.removeObject(forKey: Self.pendingKey)
        var components = URLComponents()
        components.percentEncodedQuery = record["query"]
        guard let payload = QRPayload(queryItems: components.queryItems ?? [], rawLink: record["rawLink"] ?? "")
        else { return nil }
        return Pending(payload: payload, origin: record["origin"].flatMap(URL.init(string:)))
    }
}
