import Foundation

/// A payment gateway that can top up the balance, with its suggested amounts in USD.
nonisolated struct TopUpGateway: Codable, Sendable, Equatable, Identifiable {
    var name: String
    var minimum: Double
    var suggested: [Double]
    var currencies: [String]

    var id: String { name }
}

/// A top-up order and the page where it is paid.
nonisolated struct TopUpOrder: Codable, Sendable, Equatable, Identifiable {
    var id: String
    var status: String
    var gateway: String
    var receiveMYST: String
    var payAmount: String
    var payCurrency: String
    var orderTotal: String
    var currency: String
    var paymentURL: String
    /// When the order was made, in RFC 3339. Only orders from the history list have it.
    var createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, status, gateway
        case receiveMYST = "receive_myst"
        case payAmount = "pay_amount"
        case payCurrency = "pay_currency"
        case orderTotal = "order_total"
        case currency
        case paymentURL = "payment_url"
        case createdAt = "created_at"
    }

    var isPaid: Bool { status == "paid" }
    var isFailed: Bool { status == "failed" }
    var isFinished: Bool { isPaid || isFailed }

    var createdDate: Date? {
        guard let createdAt else { return nil }
        return (try? Date(createdAt, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
            ?? (try? Date(createdAt, strategy: .iso8601))
    }
}

/// A paid top-up, kept on this device so the wallet lists it without the network.
nonisolated struct TopUpRecord: Codable, Identifiable, Sendable, Equatable {
    /// The order ID.
    var id: String
    var identity: String
    var gateway: String
    var myst: Double
    /// When the order was made, or when the app first saw it paid. Nil if neither is known.
    var date: Date?

    var title: String {
        TopUpMethod(rawValue: gateway)?.title ?? gateway.capitalized
    }
}

/// A session or a top-up in the wallet's history.
nonisolated enum WalletEntry: Identifiable, Sendable, Equatable {
    case session(SessionRecord)
    case topUp(TopUpRecord)

    var id: String {
        switch self {
        case .session(let session): "session-\(session.id)"
        case .topUp(let topUp): "topup-\(topUp.id)"
        }
    }

    var date: Date? {
        switch self {
        case .session(let session): session.endedAt
        case .topUp(let topUp): topUp.date
        }
    }
}

/// The ways to top up that open a checkout page.
nonisolated enum TopUpMethod: String, CaseIterable, Identifiable, Sendable {
    case paypal
    case card = "stripe"
    case crypto = "coingate"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .paypal: "PayPal"
        case .card: "Card"
        case .crypto: "Crypto"
        }
    }
}
