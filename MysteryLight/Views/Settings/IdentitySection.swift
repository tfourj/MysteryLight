import SwiftUI
import UIKit

/// The active identity: its address and registration, the identity list, export and transfer.
struct IdentitySection: View {
    @Environment(AppModel.self) private var model
    @State private var askingExportPassphrase = false
    @State private var exportPassphrase = ""
    @State private var exportedFile: URL?
    @State private var exportError: String?
    @State private var showingTransfer = false
    /// Off where the page already shows the registration.
    var showsRegistration = true

    var body: some View {
        identity
            .task { await model.loadIdentities() }
            .sheet(isPresented: $showingTransfer) {
                TransferCodeView()
                    .environment(\.inTab, false)
            }
            .alert("Export keystore", isPresented: $askingExportPassphrase) {
                SecureField("New passphrase", text: $exportPassphrase)
                Button("Cancel", role: .cancel) { exportPassphrase = "" }
                Button("Export") { Task { await export() } }
            }
    }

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
                    if showsRegistration {
                        ValueRow(label: "Registration", value: RegistrationLabel.text(identity))
                    }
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
}
