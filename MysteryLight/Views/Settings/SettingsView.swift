import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var askingExportPassphrase = false
    @State private var exportPassphrase = ""
    @State private var exportedFile: URL?
    @State private var exportError: String?
    @State private var confirmingReset = false
    @State private var showingTransfer = false

    var body: some View {
        @Bindable var model = model

        SheetScaffold(title: "Settings") {
            ScrollView {
                VStack(spacing: 24) {
                    identity
                    privacy($model)
                    connection($model)
                    priceLimits($model)
                    tunnelMemory
                    advanced
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .task { await model.loadIdentities() }
        .sheet(isPresented: $showingTransfer) {
            TransferCodeView()
        }
        .alert("Export keystore", isPresented: $askingExportPassphrase) {
            SecureField("New passphrase", text: $exportPassphrase)
            Button("Cancel", role: .cancel) { exportPassphrase = "" }
            Button("Export") { Task { await export() } }
        }
        .confirmationDialog("Reset MysteryLight?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Delete identity and data", role: .destructive) {
                Task { await model.resetAll() }
            }
        } message: {
            Text("The identity is deleted from this device. Export it first to keep it.")
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var identity: some View {
        if let identity = model.identity {
            VStack(spacing: 8) {
                SectionLabel("Identity")
                RowGroup {
                    Button {
                        UIPasteboard.general.string = identity.address
                    } label: {
                        ValueRow(label: "Address", value: identity.address, monospaced: true)
                    }
                    ValueRow(label: "Registration", value: RegistrationLabel.text(identity))
                    NavigationLink {
                        IdentitiesView()
                    } label: {
                        HStack {
                            Text("Identities")
                                .foregroundStyle(Color.textPrimary)
                            Spacer()
                            if model.identities.count > 1 {
                                Text("\(model.identities.count)")
                                    .foregroundStyle(Color.textSecondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.textTertiary)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 46)
                        .contentShape(.rect)
                    }
                    if let exportedFile {
                        ShareLink(item: exportedFile) {
                            actionRow("Share keystore file", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Button {
                            askingExportPassphrase = true
                        } label: {
                            actionRow("Export keystore", systemImage: "key")
                        }
                    }
                    Button {
                        Task {
                            if await OwnerCheck.confirm(reason: "Show the code that moves this identity to another phone.") {
                                showingTransfer = true
                            }
                        }
                    } label: {
                        actionRow("Transfer to another phone", systemImage: "qrcode")
                    }
                }
                if let exportError {
                    errorText(exportError)
                }
            }
        }
    }

    private func privacy(_ model: Bindable<AppModel>) -> some View {
        VStack(spacing: 8) {
            SectionLabel("Privacy")
            RowGroup {
                toggleRow("Hide IP addresses", isOn: model.preferences.hideIPs)
            }
        }
    }

    private func connection(_ model: Bindable<AppModel>) -> some View {
        VStack(spacing: 8) {
            SectionLabel("Connection")
            RowGroup {
                toggleRow("Kill switch", isOn: model.preferences.killSwitch)
                toggleRow("Connect on demand", isOn: model.preferences.connectOnDemand)
                toggleRow("Allow local network", isOn: model.preferences.allowLAN)
                toggleRow("Hotspot proxy", isOn: model.preferences.hotspotProxy)
                if model.wrappedValue.preferences.hotspotProxy {
                    ValueRow(label: "Proxy address", value: Self.proxyAddress, monospaced: true)
                }
                HStack {
                    Text("DNS")
                        .foregroundStyle(Color.textPrimary)
                    Spacer()
                    Picker("DNS", selection: model.preferences.dns) {
                        ForEach(DNSOption.allCases, id: \.self) { Text($0.label) }
                    }
                    .tint(Color.textSecondary)
                }
                .padding(.leading, 14)
                .padding(.trailing, 4)
                .frame(minHeight: 50)
            }
        }
    }

    private func priceLimits(_ model: Bindable<AppModel>) -> some View {
        VStack(spacing: 8) {
            SectionLabel("Price limits")
            RowGroup {
                priceRow("Per GiB", value: model.preferences.maxPricePerGiB)
                priceRow("Per hour", value: model.preferences.maxPricePerHour)
            }
        }
    }

    /// Memory of the tunnel extension, which runs the node while connected. Shown once the tunnel reports it.
    @ViewBuilder
    private var tunnelMemory: some View {
        let memory = model.tunnel.snapshot.memory
        if memory.footprint > 0 {
            VStack(spacing: 8) {
                SectionLabel("Tunnel memory")
                RowGroup {
                    ValueRow(label: "In use", value: Format.bytes(memory.footprint))
                    ValueRow(label: "Peak", value: Format.bytes(memory.peakFootprint))
                    ValueRow(label: "Go heap", value: Format.bytes(memory.goHeapInuse))
                    ValueRow(label: "Goroutines", value: "\(memory.goroutines)")
                    if model.tunnel.isActive {
                        Button {
                            Task { await model.tunnel.freeMemory() }
                        } label: {
                            actionRow("Free memory", systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
        }
    }

    private var advanced: some View {
        VStack(spacing: 8) {
            SectionLabel("Advanced")
            RowGroup {
                NavigationLink {
                    ConsoleView()
                } label: {
                    HStack {
                        Text("Console")
                            .foregroundStyle(Color.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 46)
                    .contentShape(.rect)
                }
                ValueRow(label: "Version", value: Self.version)
                ValueRow(label: "Node version", value: NodeService.nodeVersion)
                Button {
                    confirmingReset = true
                } label: {
                    HStack {
                        Text("Reset app")
                            .foregroundStyle(Color.danger)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 46)
                }
            }
        }
    }

    // MARK: Rows

    private static let proxyAddress = "\(HotspotProxyEndpoint.host):\(HotspotProxyEndpoint.port)"

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .foregroundStyle(Color.textPrimary)
            .tint(Color.textSecondary)
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
    }

    private func priceRow(_ title: String, value: Binding<Double?>) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(Color.textPrimary)
            Spacer()
            TextField("No limit", value: value, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(Color.textPrimary)
                .frame(maxWidth: 120)
            Text("MYST")
                .font(.footnote)
                .foregroundStyle(Color.textTertiary)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
    }

    private func actionRow(_ title: String, systemImage: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(Color.textPrimary)
            Spacer()
            Image(systemName: systemImage)
                .font(.footnote)
                .foregroundStyle(Color.textSecondary)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .contentShape(.rect)
    }

    private func errorText(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Color.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Actions

    private func export() async {
        exportError = nil
        let passphrase = exportPassphrase
        exportPassphrase = ""
        guard !passphrase.isEmpty else {
            exportError = "Enter a passphrase to protect the exported file."
            return
        }
        do {
            exportedFile = try await model.exportKeystore(passphrase: passphrase)
        } catch {
            exportError = error.localizedDescription
        }
    }

    /// "v1.0.0" for a tagged release, "v1.0.0 (abc1234)" for any other build.
    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let commit = info?["GIT_COMMIT_ID"] as? String
        let isFinal = info?["APP_FINAL"] as? Bool ?? false
        guard let commit, !isFinal else { return "v\(short)" }
        return "v\(short) (\(commit))"
    }
}
