import SwiftUI
import UIKit

/// All identities on this device: switch between them, add one, or remove one that is not in use.
struct IdentitiesView: View {
    @Environment(AppModel.self) private var model
    @State private var busy: String?
    @State private var confirmingSwitch: String?
    @State private var confirmingRemove: String?
    @State private var error: String?

    private static let creating = "creating"

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    RowGroup {
                        ForEach(addresses, id: \.self) { address in
                            identityRow(address)
                        }
                    }
                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Color.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                RowGroup {
                    Button {
                        Task { await create() }
                    } label: {
                        actionRow("New identity", systemImage: "plus", busy: busy == Self.creating)
                    }
                    .disabled(busy != nil)
                    NavigationLink {
                        ImportIdentityView(adding: true)
                    } label: {
                        actionRow("Import identity", systemImage: "square.and.arrow.down", busy: false)
                    }
                    .disabled(busy != nil)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color.sheet)
        .navigationTitle("Identities")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.loadIdentities() }
        .confirmationDialog(
            "Switch identity?",
            isPresented: isPresented($confirmingSwitch),
            titleVisibility: .visible,
            presenting: confirmingSwitch
        ) { address in
            Button("Disconnect and switch") {
                Task { await switchTo(address) }
            }
        } message: { _ in
            Text("The current connection is paid by this identity, so it ends first.")
        }
        .confirmationDialog(
            "Remove identity?",
            isPresented: isPresented($confirmingRemove),
            titleVisibility: .visible,
            presenting: confirmingRemove
        ) { address in
            Button("Remove", role: .destructive) {
                Task { await remove(address) }
            }
        } message: { _ in
            Text("It is deleted from this device. Switch to it and export it first to keep it.")
        }
    }

    // MARK: Rows

    /// The current identity alone until the node is up and lists them all.
    private var addresses: [String] {
        if !model.identities.isEmpty { return model.identities }
        return model.identity.map { [$0.address] } ?? []
    }

    private func identityRow(_ address: String) -> some View {
        let current = address == model.identity?.address
        return Button {
            if current {
                return
            } else if model.tunnel.isActive {
                confirmingSwitch = address
            } else {
                Task { await switchTo(address) }
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.shortAddress(address))
                        .font(.subheadline.monospaced())
                        .foregroundStyle(Color.textPrimary)
                    if let balance = current ? model.balance : model.cachedBalance(of: address) {
                        Text(Format.myst(balance))
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(Color.textTertiary)
                    }
                }
                Spacer()
                if busy == address {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color.textSecondary)
                } else if current {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.textPrimary)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            .contentShape(.rect)
        }
        .disabled(busy != nil)
        .contextMenu {
            Button {
                UIPasteboard.general.string = address
            } label: {
                Label("Copy address", systemImage: "doc.on.doc")
            }
            if !current {
                Button(role: .destructive) {
                    confirmingRemove = address
                } label: {
                    Label("Remove", systemImage: "trash")
                }
            }
        }
    }

    private func actionRow(_ title: String, systemImage: String, busy: Bool) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(Color.textPrimary)
            Spacer()
            if busy {
                ProgressView()
                    .controlSize(.small)
                    .tint(Color.textSecondary)
            } else {
                Image(systemName: systemImage)
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .contentShape(.rect)
    }

    private func isPresented(_ value: Binding<String?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    // MARK: Actions

    private func switchTo(_ address: String) async {
        await perform(address) { try await model.switchIdentity(to: address) }
    }

    private func create() async {
        await perform(Self.creating) { try await model.addIdentity() }
    }

    private func remove(_ address: String) async {
        await perform(address) { try await model.removeIdentity(address) }
    }

    private func perform(_ key: String, _ action: () async throws -> Void) async {
        busy = key
        error = nil
        do {
            try await action()
        } catch {
            self.error = error.localizedDescription
        }
        busy = nil
    }
}
