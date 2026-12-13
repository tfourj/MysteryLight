import SwiftUI
import UniformTypeIdentifiers

struct ImportIdentityView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    /// Opened from the identities screen rather than onboarding: Done goes back there.
    var adding = false

    private enum Source: String, CaseIterable {
        case keystore = "Keystore file"
        case privateKey = "Private key"
        case code = "QR code"
    }

    @State private var source = Source.keystore
    @State private var keystore: (name: String, data: Data)?
    @State private var passphrase = ""
    @State private var privateKey = ""
    @State private var scanned: IdentityTransfer?
    @State private var pickingFile = false
    @State private var importing = false
    @State private var error: String?
    @State private var imported = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if imported, let identity = model.identity {
                    IdentityPreview(identity: identity, balance: model.balance)
                } else {
                    form
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            footer
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
                .background(background)
        }
        .background(background)
        .navigationTitle(imported ? "Identity" : "Import identity")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(imported)
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.json, .data]) { result in
            load(result)
        }
    }

    // MARK: Form

    @ViewBuilder
    private var form: some View {
        Picker("Source", selection: $source) {
            ForEach(Source.allCases, id: \.self) { Text($0.rawValue) }
        }
        .pickerStyle(.segmented)

        switch source {
        case .keystore:
            Button {
                pickingFile = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: keystore == nil ? "doc.badge.plus" : "doc.text")
                        .foregroundStyle(Color.textSecondary)
                    Text(keystore?.name ?? "Choose keystore file")
                        .foregroundStyle(keystore == nil ? Color.textSecondary : Color.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 52)
                .background(Color.row, in: .rect(cornerRadius: 14))
            }
            field {
                SecureField("Passphrase", text: $passphrase)
                    .textContentType(.password)
            }
        case .privateKey:
            field {
                SecureField("Private key (hex)", text: $privateKey)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        case .code:
            QRScannerView { scan($0) }
                .overlay {
                    if importing {
                        ProgressView()
                            .tint(Color.textPrimary)
                            .padding(16)
                            .background(.ultraThinMaterial, in: .rect(cornerRadius: 12))
                    }
                }
        }

        if let error {
            Text(error)
                .font(.footnote)
                .foregroundStyle(Color.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func field<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .foregroundStyle(Color.textPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(Color.row, in: .rect(cornerRadius: 14))
    }

    @ViewBuilder
    private var footer: some View {
        if imported {
            Button(adding ? "Done" : "Continue") {
                if adding {
                    dismiss()
                } else {
                    Task { await model.finishOnboarding() }
                }
            }
            .buttonStyle(PrimaryButtonStyle())
        } else if source != .code {
            Button {
                Task { await runImport() }
            } label: {
                if importing {
                    ProgressView().tint(Color.ground)
                } else {
                    Text("Import")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canImport || importing)
            .opacity(canImport ? 1 : 0.4)
        }
    }

    private var background: Color {
        adding && !inTab ? Color.sheet : Color.ground
    }

    // MARK: Actions

    private var canImport: Bool {
        switch source {
        case .keystore: keystore != nil
        case .privateKey: privateKey.trimmingCharacters(in: .whitespaces).count >= 64
        case .code: scanned != nil
        }
    }

    /// A MysteryLight code imports right away; any other QR code shows an error.
    private func scan(_ text: String) {
        guard !importing else { return }
        guard let transfer = IdentityTransfer(code: text) else {
            error = "This is not a MysteryLight identity code."
            return
        }
        scanned = transfer
        Task { await runImport() }
    }

    private func load(_ result: Result<URL, Error>) {
        error = nil
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            keystore = (url.lastPathComponent, try Data(contentsOf: url))
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runImport() async {
        importing = true
        error = nil
        do {
            switch source {
            case .keystore:
                guard let keystore else { return }
                try await model.importKeystore(keystore.data, passphrase: passphrase)
            case .privateKey:
                try await model.importPrivateKey(privateKey)
            case .code:
                guard let scanned else { return }
                try await model.importTransfer(scanned)
            }
            passphrase = ""
            privateKey = ""
            scanned = nil
            imported = true
        } catch {
            self.error = error.localizedDescription
        }
        importing = false
    }
}

/// Address, registration and balance of a just imported identity.
private struct IdentityPreview: View {
    var identity: IdentityInfo
    var balance: Double?

    var body: some View {
        VStack(spacing: 6) {
            Text(balance.map { Format.myst($0) } ?? "–")
                .font(.system(size: 34, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Color.textPrimary)
            Text("Balance")
                .font(.subheadline)
                .foregroundStyle(Color.textTertiary)
        }
        .padding(.vertical, 24)

        RowGroup {
            ValueRow(label: "Address", value: identity.address, monospaced: true)
            ValueRow(label: "Registration", value: RegistrationLabel.text(identity))
        }
    }
}

enum RegistrationLabel {
    static func text(_ identity: IdentityInfo) -> String {
        switch identity.registrationStatus {
        case "Registered": "Registered"
        case "InProgress": "In progress"
        case "Unregistered": "Not registered"
        case "RegistrationError": "Failed"
        default: "Unknown"
        }
    }
}
