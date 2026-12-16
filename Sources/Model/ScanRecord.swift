import Foundation

/// How the QR data reached the app.
enum ArrivalChannel: String, Sendable {
    case inAppCamera = "In-app camera scan"
    case photo = "Scanned from photo"
    case deepLink = "Link opened the app (iPhone Camera / Safari)"
    case universalLink = "Short link opened the app (Universal Link)"
    case appClip = "First launch after the App Clip (App Group handoff)"
    case deferredClipboard = "First launch after install (clipboard handoff)"
}

/// Facts about the device and moment the payload arrived.
struct ScanContext: Equatable, Sendable {
    var receivedAt: Date
    var deviceModel: String
    var systemVersion: String
    var appVersion: String
    var isFirstLaunch: Bool
    var linkHost: String?
}

struct ScanRecord: Identifiable, Equatable, Sendable {
    let id = UUID()
    var payload: QRPayload
    var channel: ArrivalChannel
    var context: ScanContext
}
