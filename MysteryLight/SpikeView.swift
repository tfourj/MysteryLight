import SwiftUI
import UniformTypeIdentifiers

/// Phase 0 test screen: import a keystore, connect to a node, and watch the extension's memory.
struct SpikeView: View {
    @State private var tunnel = TunnelController()
    @State private var keystoreAddress = ""
    @State private var passphrase = ""
    @State private var providers = ""
    @State private var country = "DE"
    @State private var showingImporter = false
    @State private var importError = ""

    var body: some View {
        NavigationStack {
            Form {
                identitySection
                targetSection
                connectSection
                tunnelSection
                memorySection
            }
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.item]) { result in
                importKeystore(result)
            }
            .task {
                await tunnel.load()
                keystoreAddress = Self.readKeystoreAddress() ?? ""
            }
        }
    }

    private var identitySection: some View {
        Section("Identity") {
            Button(keystoreAddress.isEmpty ? "Choose keystore file" : "Replace keystore file") {
                showingImporter = true
            }
            if !keystoreAddress.isEmpty {
                LabeledContent("Address") {
                    Text(keystoreAddress)
                        .font(.footnote.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            SecureField("Keystore passphrase", text: $passphrase)
            if !importError.isEmpty {
                Text(importError).foregroundStyle(.red)
            }
        }
    }

    private var targetSection: some View {
        Section("Node") {
            TextField("Provider ID, empty for best available", text: $providers)
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Country code", text: $country)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
        }
    }

    private var connectSection: some View {
        Section {
            if tunnel.isActive {
                Button("Disconnect", role: .destructive) {
                    Task { await tunnel.disconnect() }
                }
            } else {
                Button("Connect") {
                    Task {
                        await tunnel.connect(passphrase: passphrase, providers: providers, country: country)
                    }
                }
                .disabled(keystoreAddress.isEmpty)
            }
            LabeledContent("VPN", value: tunnel.status.label)
            if !tunnel.errorMessage.isEmpty {
                Text(tunnel.errorMessage).foregroundStyle(.red)
            }
        }
    }

    private var tunnelSection: some View {
        let s = tunnel.snapshot
        return Section("Tunnel") {
            LabeledContent("Phase", value: s.phase)
            LabeledContent("Node state", value: s.nodeState)
            LabeledContent("Provider") {
                Text(s.providerID)
                    .font(.footnote.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            LabeledContent("Country", value: s.country)
            LabeledContent("Duration", value: Duration.seconds(s.seconds).formatted(.time(pattern: .hourMinuteSecond)))
            LabeledContent("Download", value: Self.bytes(s.bytesReceived))
            LabeledContent("Upload", value: Self.bytes(s.bytesSent))
            LabeledContent("Spent", value: String(format: "%.4f MYST", s.spent))
            if !s.lastError.isEmpty {
                Text(s.lastError).foregroundStyle(.red)
            }
        }
    }

    private var memorySection: some View {
        let m = tunnel.snapshot.memory
        return Section {
            LabeledContent("Footprint", value: Self.bytes(m.footprint))
            LabeledContent("Peak footprint", value: Self.bytes(m.peakFootprint))
            LabeledContent("Go heap in use", value: Self.bytes(m.goHeapInuse))
            LabeledContent("Go runtime total", value: Self.bytes(m.goSys))
            LabeledContent("Goroutines", value: "\(m.goroutines)")
            LabeledContent("GC cycles", value: "\(m.numGC)")
            Button("Free memory") {
                Task { await tunnel.freeMemory() }
            }
            .disabled(!tunnel.isActive)
        } header: {
            Text("Extension memory")
        } footer: {
            Text("iOS stops the extension at about 50 MB. Target is under 35 MB steady.")
        }
    }

    private func importKeystore(_ result: Result<URL, Error>) {
        importError = ""
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }

            let data = try Data(contentsOf: url)
            guard let address = Self.address(fromKeystore: data) else {
                importError = "This file is not a keystore."
                return
            }

            let destination = AppGroup.importedKeystore
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            keystoreAddress = address
        } catch {
            importError = error.localizedDescription
        }
    }

    private static func readKeystoreAddress() -> String? {
        guard let data = try? Data(contentsOf: AppGroup.importedKeystore) else { return nil }
        return address(fromKeystore: data)
    }

    private static func address(fromKeystore data: Data) -> String? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let address = json["address"] as? String,
            json["crypto"] != nil || json["Crypto"] != nil
        else { return nil }
        return address.hasPrefix("0x") ? address.lowercased() : "0x" + address.lowercased()
    }

    private static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .memory)
    }
}

#Preview {
    SpikeView()
}
