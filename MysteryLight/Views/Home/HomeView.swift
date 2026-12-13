import NetworkExtension
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var sheet: HomeSheet?
    /// Set when Home is a tab: the wallet opens the Account tab, and Settings has its own tab.
    var openAccount: (() -> Void)?

    enum HomeSheet: String, Identifiable {
        case locations, wallet, settings, signing
        var id: String { rawValue }
    }

    private var status: NEVPNStatus { model.tunnel.status }
    private var connected: Bool { status == .connected }
    private var busy: Bool { [.connecting, .reasserting, .disconnecting].contains(status) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 24)
            if connected {
                ConnectedStatus(
                    snapshot: model.tunnel.snapshot,
                    original: model.originalLocation,
                    location: model.publicLocation,
                    ipType: model.connectedIPType,
                    hideIP: model.preferences.hideIPs
                )
            } else {
                DisconnectedStatus(
                    status: status,
                    phase: model.tunnel.snapshot.phase,
                    location: model.publicLocation,
                    hideIP: model.preferences.hideIPs
                )
            }
            Spacer(minLength: 24)

            if !model.signingProblems.isEmpty, !connected {
                signingNotice
                    .padding(.bottom, 12)
            }
            if let identity = model.identity, !identity.isRegistered, !connected {
                registrationNotice(identity)
                    .padding(.bottom, 12)
            }
            if !connected, !busy, !model.recentTargets.isEmpty {
                recents
                    .padding(.bottom, 12)
            }
            locationCard
                .padding(.bottom, 12)
            actionButton
            if let error = model.connectError, !connected {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Color.danger)
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .background(Color.ground)
        .sensoryFeedback(.success, trigger: connected) { _, new in new }
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .locations: LocationsView()
                case .wallet: WalletView()
                case .settings: SettingsView()
                case .signing: SigningProblemsView(problems: model.signingProblems)
                }
            }
            .environment(\.inTab, false)
        }
    }

    // MARK: Parts

    private var topBar: some View {
        HStack {
            Button {
                showAccount()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wallet.bifold")
                        .font(.footnote)
                    Text(model.balance.map { Format.myst($0) } ?? "–")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                    if model.balanceRefreshing {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(Color.textSecondary)
                    }
                }
                .foregroundStyle(Color.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Color.control, in: .capsule)
            }
            .accessibilityLabel("Wallet")

            Spacer()

            if openAccount == nil {
                Button {
                    sheet = .settings
                } label: {
                    Image(systemName: "gearshape")
                        .font(.body)
                        .foregroundStyle(Color.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(Color.control, in: .circle)
                }
                .accessibilityLabel("Settings")
            }
        }
        .overlay {
            Image("Mark")
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
        }
        .padding(.top, 8)
    }

    private func showAccount() {
        if let openAccount {
            openAccount()
        } else {
            sheet = .wallet
        }
    }

    private func registrationNotice(_ identity: IdentityInfo) -> some View {
        Button {
            showAccount()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: identity.isRegistering ? "clock" : "exclamationmark.circle")
                    .foregroundStyle(Color.textSecondary)
                Text(identity.isRegistering ? "Registration in progress" : "Identity not registered")
                    .font(.subheadline)
                    .foregroundStyle(Color.textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Color.surface, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.line))
        }
    }

    private var signingNotice: some View {
        Button {
            sheet = .signing
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(Color.danger)
                Text("VPN can't run in this build")
                    .font(.subheadline)
                    .foregroundStyle(Color.textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Color.surface, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.line))
        }
    }

    private var recents: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.recentTargets, id: \.self) { target in
                    Button {
                        model.select(target)
                        Task { await model.connect() }
                    } label: {
                        HStack(spacing: 8) {
                            CountryBadge(code: target.country)
                            Text(TargetLabel.short(target, model: model))
                                .font(.subheadline)
                                .foregroundStyle(Color.textPrimary)
                        }
                        .padding(.leading, 6)
                        .padding(.trailing, 12)
                        .frame(height: 36)
                        .background(Color.surface, in: .capsule)
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    private var locationCard: some View {
        Button {
            sheet = .locations
        } label: {
            HStack(spacing: 14) {
                CountryBadge(code: displayedCountry, size: .large)
                VStack(alignment: .leading, spacing: 3) {
                    Text(CountryName.name(for: displayedCountry))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.textPrimary)
                    Text(TargetLabel.detail(model.target, model: model))
                        .font(.footnote)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(14)
            .background(Color.surface, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.line))
        }
        .disabled(busy)
    }

    /// While connected, the node's country; otherwise the chosen one.
    private var displayedCountry: String {
        connected && !model.tunnel.snapshot.country.isEmpty ? model.tunnel.snapshot.country : model.target.country
    }

    @ViewBuilder
    private var actionButton: some View {
        switch status {
        case .connected:
            Button("Disconnect") {
                Task { await model.disconnect() }
            }
            .buttonStyle(SecondaryButtonStyle())
        case .connecting, .reasserting:
            Button {
                Task { await model.disconnect() }
            } label: {
                HStack(spacing: 10) {
                    ProgressView().tint(Color.textPrimary)
                    Text("Cancel")
                }
            }
            .buttonStyle(SecondaryButtonStyle())
        case .disconnecting:
            Button {} label: {
                ProgressView().tint(Color.textPrimary)
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(true)
        default:
            Button("Connect") {
                Task { await model.connect() }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }
}

/// Text for a connect target.
enum TargetLabel {
    static func short(_ target: ConnectTarget, model: AppModel) -> String {
        if let id = target.providerIDs.first, target.providerIDs.count == 1 {
            return model.proposal(id)?.placeName ?? Format.shortAddress(id)
        }
        return CountryName.name(for: target.country)
    }

    static func detail(_ target: ConnectTarget, model: AppModel) -> String {
        if let id = target.providerIDs.first, target.providerIDs.count == 1 {
            return Format.shortAddress(id)
        }
        let count = model.proposals(in: target.country).count
        return count == 0 ? "No nodes loaded" : NodeCount.text(count, type: model.preferences.nodeType)
    }
}
