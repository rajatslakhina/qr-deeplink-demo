import PhotosUI
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var showingScanner = false
    @State private var photoItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Scan with camera", systemImage: "qrcode.viewfinder") { showingScanner = true }
                        .disabled(!LiveScannerView.isAvailable)
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Scan from photo", systemImage: "photo")
                    }
                } header: {
                    Text("In-app scanner")
                } footer: {
                    if !LiveScannerView.isAvailable {
                        Text("The camera scanner needs a real iPhone. Scan from photo works on the simulator.")
                    }
                }

                if model.awaitingPaste {
                    Section {
                        Text("Continue where you left off? Tap Paste to bring in the details from the QR code you scanned before installing.")
                        PasteButton(payloadType: String.self) { strings in
                            Task { @MainActor in model.handlePasted(strings.first) }
                        }
                        Button("Not now", role: .cancel) { model.dismissPaste() }
                    } header: {
                        Text("Welcome")
                    }
                }

                if let message = model.message {
                    Section { Text(message).font(.callout) }
                }

                if let latest = model.latest {
                    Section("Latest") { RecordView(record: latest) }
                } else {
                    Section("Latest") {
                        Text("No QR data yet. Scan a code here, scan one with the iPhone Camera app, or install from the landing page.")
                            .foregroundStyle(.secondary)
                    }
                }

                if model.records.count > 1 {
                    Section("Earlier") {
                        ForEach(model.records.dropFirst()) { record in
                            NavigationLink {
                                List { RecordView(record: record) }.navigationTitle("Scan")
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(record.payload.source).font(.headline)
                                    Text(record.channel.rawValue).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Section("Debug") {
                    Button("Simulate fresh install", systemImage: "arrow.counterclockwise") { model.simulateFreshInstall() }
                    Button("Run first-launch check", systemImage: "doc.on.clipboard") { model.runFirstLaunchCheck() }
                        .disabled(!model.isFirstLaunch)
                }
            }
            .navigationTitle("QR Demo")
            .sheet(isPresented: $showingScanner) {
                LiveScannerView { text in
                    showingScanner = false
                    model.handleScanned(text, channel: .inAppCamera)
                }
                .ignoresSafeArea()
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task { await scan(item) }
            }
        }
    }

    private func scan(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            if let text = try await ImageQRDecoder.decode(data) {
                model.handleScanned(text, channel: .photo)
            } else {
                model.message = "No QR code found in that photo."
            }
        } catch {
            model.message = "Couldn't read the photo: \(error.localizedDescription)"
        }
    }
}

struct RecordView: View {
    let record: ScanRecord

    var body: some View {
        let p = record.payload
        let c = record.context
        Group {
            row("Channel", record.channel.rawValue)
            row("Source", p.source)
            row("Campaign", p.campaign)
            row("Medium", p.medium)
            row("Referrer", p.referrer)
            row("QR created", p.createdAt?.formatted(date: .abbreviated, time: .shortened))
            ForEach(p.extras.sorted { $0.key < $1.key }, id: \.key) { row($0.key, $0.value) }
            row("Received", c.receivedAt.formatted(date: .abbreviated, time: .standard))
            row("First launch", c.isFirstLaunch ? "Yes" : "No")
            row("Device", c.deviceModel)
            row("OS", c.systemVersion)
            row("App version", c.appVersion)
            row("Link host", c.linkHost)
            row("Raw link", p.rawLink)
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String?) -> some View {
        if let value {
            LabeledContent(title) {
                Text(value).textSelection(.enabled).multilineTextAlignment(.trailing)
            }
        }
    }
}
