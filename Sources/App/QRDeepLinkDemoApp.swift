import SwiftUI

@main
struct QRDeepLinkDemoApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .onOpenURL { model.handleOpenURL($0) }
        }
        // The pasteboard reads as empty until the app is in the foreground, so the
        // first-launch check waits for the scene to become active.
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { model.runFirstLaunchCheck() }
        }
    }
}
