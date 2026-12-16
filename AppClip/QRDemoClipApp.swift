import SwiftUI

/// The App Clip: opens straight from the QR code (App Clip card) without installing the app.
@main
struct QRDemoClipApp: App {
    @State private var model = ClipModel()

    var body: some Scene {
        WindowGroup {
            ClipView(model: model)
                // The invocation URL (the scanned QR link) arrives as a web browsing activity.
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { model.handle(url) }
                }
                #if DEBUG
                // Xcode's "App Clip URL" (_XCAppClipURL) for runs that don't deliver the activity.
                .task {
                    if let link = ProcessInfo.processInfo.environment["_XCAppClipURL"], let url = URL(string: link) {
                        model.handle(url)
                    }
                }
                #endif
        }
    }
}
