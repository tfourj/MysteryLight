import SafariServices
import SwiftUI
import UIKit

/// Top up with PayPal, a card or crypto through Mysterium's payment service, or by sending MYST directly.
struct TopUpView: View {
    @Environment(AppModel.self) private var model
    var identity: IdentityInfo

    @State private var gateways: [TopUpGateway]?
    @State private var choice = Choice.myst
    @State private var amount: Double?
    @State private var coin: String?
    @State private var creating = false
    @State private var error: String?
    @State private var order: TopUpOrder?
    @State private var checkout: Checkout?

    enum Choice: Hashable {
        case method(TopUpMethod)
        case myst

        var title: String {
            switch self {
            case .method(let method): method.title
            case .myst: "MYST"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    SectionLabel("Method")
                    picker
                }
                switch choice {
                case .method(let method):
                    checkoutForm(method)
                case .myst:
                    MystDeposit(identity: identity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color.sheet)
        .navigationTitle("Top up")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadGateways() }
        .task(id: order?.id) { await trackOrder() }
        .sheet(item: $checkout) { page in
            if page.inApp {
                CheckoutView(url: page.url) {
                    checkout = nil
                    Task { await checkOrder() }
                }
            } else {
                SafariView(url: page.url)
                    .ignoresSafeArea()
            }
        }
    }

    // MARK: Parts

    private var choices: [Choice] {
        let names = Set(gateways?.map(\.name) ?? [])
        return TopUpMethod.allCases.filter { names.contains($0.rawValue) }.map(Choice.method) + [.myst]
    }

    private var picker: some View {
        HStack(spacing: 6) {
            ForEach(choices, id: \.self) { item in
                Button {
                    select(item)
                } label: {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(item == choice ? Color.ground : Color.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(item == choice ? Color.textPrimary : Color.control, in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func checkoutForm(_ method: TopUpMethod) -> some View {
        let gateway = gateways?.first { $0.name == method.rawValue }
        if let order, order.gateway == method.rawValue {
            orderStatus(order)
        } else if let balance = model.balance, balance >= Self.balanceLimit {
            Text("PayPal, card and crypto top-ups work while the balance is under \(Format.myst(Self.balanceLimit, digits: 0)).")
                .font(.subheadline)
                .foregroundStyle(Color.textSecondary)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.row, in: .rect(cornerRadius: 14))
        } else if let gateway {
            amounts(gateway)
            if method == .crypto {
                coins(gateway)
            }
            Button {
                Task { await pay(method) }
            } label: {
                if creating {
                    ProgressView().tint(Color.ground)
                } else {
                    Text(payTitle(method))
                }
            }
            .buttonStyle(PrimaryButtonStyle(height: 48))
            .disabled(!canPay(method) || creating)
            .opacity(canPay(method) ? 1 : 0.4)
        }
        if let error {
            Text(error)
                .font(.footnote)
                .foregroundStyle(Color.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func amounts(_ gateway: TopUpGateway) -> some View {
        VStack(spacing: 8) {
            SectionLabel("Amount")
            amountGrid(gateway)
        }
    }

    private func amountGrid(_ gateway: TopUpGateway) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(gateway.suggested, id: \.self) { value in
                Button {
                    amount = value
                } label: {
                    Text(Self.usd(value))
                        .font(.body.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.row, in: .rect(cornerRadius: 12))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(value == amount ? Color.textPrimary : Color.clear, lineWidth: 1.5)
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func coins(_ gateway: TopUpGateway) -> some View {
        VStack(spacing: 8) {
            SectionLabel("Coin")
            coinRow(gateway)
        }
    }

    private func coinRow(_ gateway: TopUpGateway) -> some View {
        HStack(spacing: 6) {
            ForEach(Self.coins(gateway), id: \.self) { value in
                Button {
                    coin = value
                } label: {
                    Text(value)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(value == coin ? Color.ground : Color.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(value == coin ? Color.textPrimary : Color.control, in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func orderStatus(_ order: TopUpOrder) -> some View {
        VStack(spacing: 8) {
            RowGroup {
                ValueRow(label: "Status", value: Self.statusText(order))
                if let myst = Double(order.receiveMYST) {
                    ValueRow(label: "You get", value: Format.myst(myst))
                }
                if !order.orderTotal.isEmpty {
                    ValueRow(label: "Total", value: "\(order.orderTotal) \(order.currency)")
                }
            }
            if order.isFinished {
                Button("New top-up") {
                    self.order = nil
                }
                .buttonStyle(SecondaryButtonStyle(height: 48))
            } else if let url = URL(string: order.paymentURL) {
                Button("Open checkout") {
                    checkout = Checkout(order: order, url: url)
                }
                .buttonStyle(PrimaryButtonStyle(height: 48))
            }
        }
    }

    private func payTitle(_ method: TopUpMethod) -> String {
        guard let amount else { return "Pay" }
        switch method {
        case .paypal: return "Pay \(Self.usd(amount)) with PayPal"
        case .card: return "Pay \(Self.usd(amount))"
        case .crypto: return coin.map { "Pay \(Self.usd(amount)) in \($0)" } ?? "Pay \(Self.usd(amount))"
        }
    }

    private func canPay(_ method: TopUpMethod) -> Bool {
        amount != nil && (method != .crypto || coin != nil)
    }

    // MARK: Actions

    private func select(_ item: Choice) {
        choice = item
        error = nil
        if case .method(let method) = item {
            let suggested = gateways?.first { $0.name == method.rawValue }?.suggested ?? []
            if method == .crypto, coin == nil, let gateway = gateways?.first(where: { $0.name == method.rawValue }) {
                coin = Self.coins(gateway).first
            }
            if let amount, suggested.contains(amount) { return }
            amount = suggested.dropFirst().first ?? suggested.first
        }
    }

    private func loadGateways() async {
        guard gateways == nil else { return }
        do {
            gateways = try await model.topUpGateways()
            if let first = choices.first, choice == .myst {
                select(first)
            }
        } catch {
            gateways = []
        }
    }

    private func pay(_ method: TopUpMethod) async {
        guard let amount else { return }
        creating = true
        error = nil
        do {
            let currency = method == .crypto ? coin ?? "BTC" : "USD"
            let created = try await model.createTopUp(method: method, amountUSD: amount, payCurrency: currency)
            order = created
            if let url = URL(string: created.paymentURL) {
                checkout = Checkout(order: created, url: url)
            } else {
                error = "The payment service did not return a checkout page."
            }
        } catch {
            self.error = error.localizedDescription
        }
        creating = false
    }

    /// Checks the order every few seconds until it is paid or failed, then refreshes the balance.
    private func trackOrder() async {
        guard let id = order?.id, order?.isFinished == false else { return }
        let deadline = Date().addingTimeInterval(30 * 60)
        while !Task.isCancelled, Date() < deadline {
            try? await Task.sleep(for: .seconds(5))
            guard let updated = try? await model.topUp(id: id), !Task.isCancelled else { continue }
            order = updated
            if updated.isPaid {
                checkout = nil
                await model.refreshBalance()
                return
            }
            if updated.isFailed { return }
        }
    }

    /// Checks the order once, right after the checkout page returns.
    private func checkOrder() async {
        guard let id = order?.id, let updated = try? await model.topUp(id: id), order?.id == id else { return }
        order = updated
        if updated.isPaid {
            await model.refreshBalance()
        }
    }

    /// The payment service refuses PayPal and card orders at or above this balance.
    private static let balanceLimit = 50.0

    // MARK: Formatting

    /// Coins to pay with. MYST has its own tab, so it is left out here.
    private static func coins(_ gateway: TopUpGateway) -> [String] {
        gateway.currencies.filter { $0 != "MYST" }
    }

    private static func usd(_ value: Double) -> String {
        value.formatted(.currency(code: "USD"))
    }

    private static func statusText(_ order: TopUpOrder) -> String {
        if order.isPaid { return "Paid" }
        if order.isFailed { return "Failed" }
        return "Waiting for payment"
    }
}

private struct Checkout: Identifiable {
    var id: String
    var url: URL
    /// Card and PayPal checkouts open in the app, which closes them when the payment ends.
    /// Crypto stays in Safari, where wallet links and saved logins work.
    var inApp: Bool

    init(order: TopUpOrder, url: URL) {
        id = order.id
        self.url = url
        inApp = order.gateway != TopUpMethod.crypto.rawValue
    }
}

/// Address and QR code for sending MYST on Polygon straight to the channel.
private struct MystDeposit: View {
    var identity: IdentityInfo
    @State private var copied = false

    var body: some View {
        VStack(spacing: 8) {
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
}

/// Crypto checkout page in Safari, so wallet links and saved logins work as usual.
private struct SafariView: UIViewControllerRepresentable {
    var url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .done
        controller.preferredControlTintColor = .white
        controller.preferredBarTintColor = .black
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
