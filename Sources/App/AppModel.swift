import Observation
import UIKit

@MainActor
@Observable
final class AppModel {
    private(set) var records: [ScanRecord] = []
    var message: String?

    private let handoff: ClipboardHandoff
    private let resolver: ShortLinkResolver
    private let store: HandoffStore
    private let events: EventClient
    /// True until the first-launch clipboard check has run for this install.
    private(set) var isFirstLaunch: Bool

    init(
        handoff: ClipboardHandoff = ClipboardHandoff(pasteboard: UIPasteboard.general, defaults: .standard),
        resolver: ShortLinkResolver = .live(),
        store: HandoffStore = HandoffStore(),
        events: EventClient = .live
    ) {
        self.handoff = handoff
        self.resolver = resolver
        self.store = store
        self.events = events
        isFirstLaunch = !handoff.hasChecked
    }

    var latest: ScanRecord? { records.first }

    /// True when the clipboard read was refused and the UI should offer a PasteButton.
    private(set) var awaitingPaste = false

    /// First launch after install: pick up what the App Clip left in the App Group, or else
    /// the token the landing page left on the clipboard.
    func runFirstLaunchCheck() {
        guard isFirstLaunch else { return }
        if let pending = store.takePending() {
            // Reading the clipboard as well would only show "Allow Paste" for data we have.
            handoff.markChecked()
            let record = add(pending.payload, channel: .appClip, firstLaunch: true)
            track("install", record, origin: pending.origin)
            message = "Picked up the QR you opened in the App Clip."
            isFirstLaunch = false
            return
        }
        switch handoff.claimOnFirstLaunch() {
        case .nothing:
            message = nil
        case .readDenied:
            awaitingPaste = true
            message = nil
        case .token(let result):
            apply(result)
        }
        isFirstLaunch = false
    }

    /// Text delivered by the system PasteButton.
    func handlePasted(_ text: String?) {
        awaitingPaste = false
        guard let text else { return }
        let result = handoff.claim(text)
        if result == .notOurs {
            message = "The clipboard didn't hold a QR Demo code."
        } else {
            apply(result, isFirstLaunch: true)
        }
    }

    func dismissPaste() { awaitingPaste = false }

    private func apply(_ result: QRPayload.TokenResult, isFirstLaunch: Bool? = nil) {
        switch result {
        case .valid(let payload):
            let record = add(payload, channel: .deferredClipboard, firstLaunch: isFirstLaunch)
            track("install", record)
            message = "Recovered QR data from the install handoff. Clipboard cleared."
        case .expired:
            message = "Found an expired handoff code (older than 24 h). Cleared it."
        case .invalid:
            message = "Found a damaged handoff code. Cleared it."
        case .notOurs:
            message = nil
        }
    }

    /// `qrdemo://` link from the iPhone Camera, Safari or the landing page, or a short
    /// `https://<host>/qr/<id>` Universal Link.
    func handleOpenURL(_ url: URL) {
        handoff.clearAfterDeepLink(url)
        if resolver.linkID(in: url) != nil {
            lookUp(url, channel: .universalLink)
            return
        }
        guard let payload = QRPayload(url: url) else {
            message = "This link has no QR Demo data (missing src)."
            return
        }
        message = nil
        track("open", add(payload, channel: .deepLink))
    }

    /// Text read by the in-app camera or from a photo.
    func handleScanned(_ text: String, channel: ArrivalChannel) {
        if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
           resolver.linkID(in: url) != nil {
            lookUp(url, channel: channel)
            return
        }
        guard let payload = QRPayload(scannedString: text) else {
            message = "Not a QR Demo code: \(text.prefix(120))"
            return
        }
        message = nil
        track("open", add(payload, channel: channel))
    }

    /// Short link: fetch the data behind the ID from the link's server.
    private func lookUp(_ url: URL, channel: ArrivalChannel) {
        message = "Looking up link \(url.lastPathComponent)…"
        Task {
            do {
                let payload = try await resolver.resolve(url)
                message = nil
                track("open", add(payload, channel: channel))
            } catch ShortLinkResolver.ResolveError.unknownLink {
                message = "This short link is unknown: \(url.lastPathComponent)"
            } catch {
                message = "Couldn't look up the link: \(error.localizedDescription)"
            }
        }
    }

    /// Debug: behave like a fresh install on the next check.
    func simulateFreshInstall() {
        handoff.reset()
        isFirstLaunch = true
        awaitingPaste = false
        message = "First-launch flag reset. Tap \"Run first-launch check\" or relaunch the app."
    }

    /// Reports a funnel event to the link server, if the payload names a trusted one.
    private func track(_ type: String, _ record: ScanRecord, origin: URL? = nil) {
        let p = record.payload
        let candidates = [origin, URL(string: p.rawLink), p.origin.flatMap(URL.init(string:))]
        guard let server = candidates.lazy.compactMap({ $0.flatMap(self.resolver.trustedOrigin(of:)) }).first
        else { return }
        let c = record.context
        events.post(type: type, origin: server, installID: store.installID, linkID: p.extras["id"], props: [
            "channel": record.channel.rawValue, "device": c.deviceModel, "os": c.systemVersion, "app_version": c.appVersion,
        ])
    }

    @discardableResult
    private func add(_ payload: QRPayload, channel: ArrivalChannel, firstLaunch: Bool? = nil) -> ScanRecord {
        let device = UIDevice.current
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        let context = ScanContext(
            receivedAt: Date(),
            deviceModel: device.model,
            systemVersion: "\(device.systemName) \(device.systemVersion)",
            appVersion: version,
            isFirstLaunch: firstLaunch ?? isFirstLaunch,
            linkHost: URL(string: payload.rawLink)?.host()
        )
        let record = ScanRecord(payload: payload, channel: channel, context: context)
        records.insert(record, at: 0)
        return record
    }
}
