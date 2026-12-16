import StoreKit
import SwiftUI

struct ClipView: View {
    @Bindable var model: ClipModel

    var body: some View {
        NavigationStack {
            List {
                if let p = model.payload {
                    Section("From the QR code") {
                        row("Source", p.source)
                        row("Campaign", p.campaign)
                        row("Medium", p.medium)
                        row("Referrer", p.referrer)
                        row("QR created", p.createdAt?.formatted(date: .abbreviated, time: .shortened))
                        ForEach(p.extras.sorted { $0.key < $1.key }, id: \.key) { row($0.key, $0.value) }
                    }
                    Section {
                        Text("Get the full app to keep going. It opens with these details, no need to scan again.")
                            .foregroundStyle(.secondary)
                    }
                }
                if let message = model.message {
                    Section { Text(message) }
                }
            }
            .navigationTitle("QR Demo")
            // The system "Get the app" banner for the parent app.
            .appStoreOverlay(isPresented: $model.showInstallOverlay) {
                SKOverlay.AppClipConfiguration(position: .bottom)
            }
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String?) -> some View {
        if let value { LabeledContent(title, value: value) }
    }
}
