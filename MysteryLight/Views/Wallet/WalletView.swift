import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

struct WalletView: View {
    @Environment(AppModel.self) private var model
    @State private var fee: Double?
    @State private var registering = false
    @State private var registerError: String?
    /// The Account tab also shows the identity, which is in Settings otherwise.
    var showsIdentity = false

    var body: some View {
        SheetScaffold(title: "Wallet") {
            ScrollView {
                VStack(spacing: 24) {
                    balance
                    if let identity = model.identity {
                        NavigationLink("Top up") {
                            TopUpView(identity: identity)
                        }
                        .buttonStyle(PrimaryButtonStyle(height: 48))
                    }
                    if let identity = model.identity, !identity.isRegistered {
                        registration(identity)
                    }
                    history
                    if showsIdentity {
                        IdentitySection(showsRegistration: model.identity?.isRegistered != false)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable {
                async let balance: Void = model.refreshBalance()
                async let topUps: Void = model.loadTopUps()
                _ = await (balance, topUps)
            }
        }
        .task { await model.loadTopUps() }
        .task {
            await model.refreshBalance()
            if model.identity?.isRegistered == false {
                fee = try? await model.registrationFee()
            }
        }
    }

    // MARK: Parts

    private var balance: some View {
        VStack(spacing: 4) {
            Text(model.balance.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "–")
                .font(.system(size: 44, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Color.textPrimary)
                .contentTransition(.numericText())
            HStack(spacing: 6) {
                Text("MYST")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.textTertiary)
                if model.balanceRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Color.textTertiary)
                }
            }
        }
        .padding(.top, 12)
    }

    private func registration(_ identity: IdentityInfo) -> some View {
        VStack(spacing: 8) {
            SectionLabel("Registration")
            RowGroup {
                ValueRow(label: "Status", value: RegistrationLabel.text(identity))
                if let fee {
                    ValueRow(label: "Fee", value: Format.myst(fee, digits: 4))
                }
            }
            if !identity.isRegistering {
                Button {
                    Task { await register() }
                } label: {
                    if registering {
                        ProgressView().tint(Color.ground)
                    } else {
                        Text("Register")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(height: 48))
                .disabled(!canRegister || registering)
                .opacity(canRegister ? 1 : 0.4)
                .padding(.top, 4)
            }
            if let registerError {
                Text(registerError)
                    .font(.footnote)
                    .foregroundStyle(Color.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var canRegister: Bool {
        guard let fee, let balance = model.balance else { return false }
        return balance >= fee
    }

    @ViewBuilder
    private var history: some View {
        let entries = model.walletEntries
        if !entries.isEmpty {
            VStack(spacing: 8) {
                SectionLabel("Recent activity")
                RowGroup {
                    ForEach(entries.prefix(Self.recentCount)) { entry in
                        WalletEntryRow(entry: entry)
                    }
                    if entries.count > Self.recentCount {
                        NavigationLink {
                            HistoryView()
                        } label: {
                            HStack {
                                Text("Show all")
                                    .foregroundStyle(Color.textPrimary)
                                Spacer()
                                Text("\(entries.count)")
                                    .foregroundStyle(Color.textSecondary)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(Color.textTertiary)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)
                            .contentShape(.rect)
                        }
                    }
                }
            }
        }
    }

    /// Entries shown here. The rest are on the history screen.
    private static let recentCount = 5

    private func register() async {
        registering = true
        registerError = nil
        do {
            try await model.register()
        } catch {
            registerError = error.localizedDescription
        }
        registering = false
    }
}

struct WalletEntryRow: View {
    var entry: WalletEntry

    var body: some View {
        switch entry {
        case .session(let session): SessionRow(session: session)
        case .topUp(let topUp): TopUpRow(topUp: topUp)
        }
    }
}

private struct TopUpRow: View {
    var topUp: TopUpRecord

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.textPrimary)
                .frame(width: 32, height: 24)
                .background(Color.line, in: .rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                if let date = topUp.date {
                    Text(date.formatted(.relative(presentation: .named)))
                        .font(.subheadline)
                        .foregroundStyle(Color.textPrimary)
                }
                Text("\(topUp.title) top-up")
                    .font(topUp.date == nil ? .subheadline : .caption)
                    .foregroundStyle(topUp.date == nil ? Color.textPrimary : Color.textTertiary)
            }
            Spacer()
            Text("+\(Format.myst(topUp.myst, digits: 2))")
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Color.textSecondary)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 56)
    }
}

private struct SessionRow: View {
    var session: SessionRecord

    var body: some View {
        HStack(spacing: 12) {
            CountryBadge(code: session.country)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.endedAt.formatted(.relative(presentation: .named)))
                    .font(.subheadline)
                    .foregroundStyle(Color.textPrimary)
                Text("\(Format.duration(session.seconds)) · \(Format.bytes(session.bytesReceived + session.bytesSent))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Color.textTertiary)
            }
            Spacer()
            Text(Format.myst(session.spent, digits: 4))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Color.textSecondary)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 56)
    }
}

enum QRCode {
    static func image(_ text: String) -> UIImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard
            let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
            let cgImage = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
