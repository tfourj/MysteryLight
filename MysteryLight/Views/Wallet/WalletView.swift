import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

struct WalletView: View {
    @Environment(AppModel.self) private var model
    @State private var fee: Double?
    @State private var registering = false
    @State private var registerError: String?
    @State private var copied = false

    var body: some View {
        SheetScaffold(title: "Wallet") {
            ScrollView {
                VStack(spacing: 24) {
                    balance
                    if let identity = model.identity, !identity.isRegistered {
                        registration(identity)
                    }
                    if let identity = model.identity {
                        topUp(identity)
                    }
                    sessions
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable { await model.refreshBalance() }
        }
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
            Text("MYST")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.textTertiary)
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

    private func topUp(_ identity: IdentityInfo) -> some View {
        VStack(spacing: 8) {
            SectionLabel("Top up")
            VStack(spacing: 16) {
                if let qr = QRCode.image(identity.channelAddress) {
                    Image(uiImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 168, height: 168)
                        .padding(12)
                        .background(Color.white, in: .rect(cornerRadius: 14))
                        .accessibilityLabel("Top-up address QR code")
                }
                Button {
                    UIPasteboard.general.string = identity.channelAddress
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(identity.channelAddress)
                            .font(.footnote.monospaced())
                            .foregroundStyle(Color.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Spacer(minLength: 4)
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.footnote)
                            .foregroundStyle(Color.textSecondary)
                    }
                    .padding(12)
                    .background(Color.control, in: .rect(cornerRadius: 12))
                }
                .sensoryFeedback(.success, trigger: copied) { _, new in new }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(Color.row, in: .rect(cornerRadius: 14))

            RowGroup {
                ValueRow(label: "Token", value: "MYST")
                ValueRow(label: "Network", value: "Polygon")
            }
        }
    }

    @ViewBuilder
    private var sessions: some View {
        if !model.sessions.isEmpty {
            VStack(spacing: 8) {
                SectionLabel("Recent sessions")
                RowGroup {
                    ForEach(model.sessions.prefix(20)) { session in
                        SessionRow(session: session)
                    }
                }
            }
        }
    }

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
