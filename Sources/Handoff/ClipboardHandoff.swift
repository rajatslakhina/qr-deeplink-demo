import OSLog
import UIKit

private let log = Logger(subsystem: "com.rajatslakhina.QRDeepLinkDemo", category: "handoff")

/// The pasteboard calls the handoff needs, so tests can swap in a fake.
@MainActor
protocol Pasteboard: AnyObject {
    /// Doesn't trigger the iOS paste prompt.
    var hasStrings: Bool { get }
    /// Reading triggers the "Allow Paste" prompt on iOS 16+.
    var string: String? { get }
    /// Writing doesn't prompt.
    func clear()
}

extension UIPasteboard: Pasteboard {
    func clear() { items = [] }
}

/// Recovers QR data across an App Store install.
///
/// The landing page copies a `qrdemo-v1:` token to the clipboard before sending the user
/// to the App Store. On the app's first launch this type reads it back once, then clears
/// the clipboard so the data doesn't linger. Content that isn't our token is left alone.
@MainActor
struct ClipboardHandoff {
    static let checkedKey = "clipboardHandoff.checked"

    let pasteboard: Pasteboard
    let defaults: UserDefaults
    var now: () -> Date = Date.init

    var hasChecked: Bool { defaults.bool(forKey: Self.checkedKey) }

    enum ClaimOutcome: Equatable {
        /// Clipboard empty, or this install already checked.
        case nothing
        /// The clipboard has text but iOS refused the read (the user tapped
        /// "Don't Allow", or the simulator couldn't show the alert). Offer a
        /// `PasteButton`: a tap on it is authorization without any alert.
        case readDenied
        case token(QRPayload.TokenResult)
    }

    /// Runs once per install.
    func claimOnFirstLaunch() -> ClaimOutcome {
        guard !hasChecked else { return .nothing }
        defaults.set(true, forKey: Self.checkedKey)
        // `hasStrings` doesn't prompt, so an empty clipboard never shows "Allow Paste".
        guard pasteboard.hasStrings else { return .nothing }
        guard let text = pasteboard.string else {
            log.notice("first-launch check: clipboard read refused")
            return .readDenied
        }
        return .token(claim(text))
    }

    /// Decodes text from the clipboard (direct read or `PasteButton`). Clears the
    /// clipboard if the text is our token; leaves anything else alone.
    func claim(_ text: String) -> QRPayload.TokenResult {
        let result = QRPayload.decodeToken(text, now: now())
        if result.isOurs { pasteboard.clear() }
        return result
    }

    /// The landing page adds `_h=1` to the `qrdemo://` link when it has just copied a
    /// token. The app was already installed, so the link carries the data and the token
    /// isn't needed: clear it without reading (no prompt).
    func clearAfterDeepLink(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.contains(where: { $0.name == "_h" && $0.value == "1" }), pasteboard.hasStrings else { return }
        pasteboard.clear()
    }

    /// Debug: make the next check behave like a fresh install.
    /// Skip the clipboard check for this install (the App Clip already handed the data over).
    func markChecked() { defaults.set(true, forKey: Self.checkedKey) }

    func reset() { defaults.removeObject(forKey: Self.checkedKey) }
}
