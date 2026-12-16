import Observation
import UIKit

/// Captures the scan inside the App Clip: shows the QR data, reports `clip_open`, and leaves
/// the data plus the install ID in the App Group for the full app's first launch.
@MainActor
@Observable
final class ClipModel {
    private(set) var payload: QRPayload?
    var message: String? = "Open a QR Demo code with the iPhone Camera to start."
    var showInstallOverlay = false
    private var handledURL: URL?

    private let resolver: ShortLinkResolver
    private let store: HandoffStore
    private let events: EventClient

    init(resolver: ShortLinkResolver = .live(), store: HandoffStore = HandoffStore(), events: EventClient = .live) {
        self.resolver = resolver
        self.store = store
        self.events = events
    }

    func handle(_ url: URL) {
        guard url != handledURL else { return }   // the same invocation can arrive twice in debug
        handledURL = url
        if resolver.linkID(in: url) != nil {
            message = "Looking up link \(url.lastPathComponent)…"
            Task {
                do { show(try await resolver.resolve(url), from: url) } catch { message = "Couldn't look up this link." }
            }
        } else if let payload = QRPayload(url: url) {
            show(payload, from: url)
        } else {
            message = "This isn't a QR Demo link."
        }
    }

    private func show(_ payload: QRPayload, from url: URL) {
        self.payload = payload
        message = nil
        let origin = resolver.trustedOrigin(of: url)
            ?? payload.origin.flatMap(URL.init(string:)).flatMap(resolver.trustedOrigin(of:))
        store.save(.init(payload: payload, origin: origin))
        if let origin {
            let device = UIDevice.current
            events.post(type: "clip_open", origin: origin, installID: store.installID, linkID: payload.extras["id"], props: [
                "channel": "App Clip", "device": device.model, "os": "\(device.systemName) \(device.systemVersion)",
            ])
        }
        showInstallOverlay = true
    }
}
