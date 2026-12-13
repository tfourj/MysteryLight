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

    enum CodingKeys: String, CodingKey {
        case id, status, gateway
        case receiveMYST = "receive_myst"
        case payAmount = "pay_amount"
        case payCurrency = "pay_currency"
        case orderTotal = "order_total"
        case currency
        case paymentURL = "payment_url"
    }

    var isPaid: Bool { status == "paid" }
    var isFailed: Bool { status == "failed" }
    var isFinished: Bool { isPaid || isFailed }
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
