import Foundation

/// A WireGuard node from the discovery API.
nonisolated struct Proposal: Codable, Sendable, Identifiable, Hashable {
    var providerId: String
    var country: String
    var region: String
    var city: String
    var ipType: String
    var isp: String
    var quality: Double
    var latency: Double
    var bandwidth: Double
    var pricePerGiB: Double
    var pricePerHour: Double

    var id: String { providerId }

    var isResidential: Bool {
        ipType == "residential"
    }

    /// 0 when unknown, otherwise 1 to 3, using the thresholds of the Android app.
    var qualityLevel: Int {
        if quality >= 2 { return 3 }
        if quality >= 1 { return 2 }
        return quality > 0 ? 1 : 0
    }

    var shortID: String {
        guard providerId.count > 12 else { return providerId }
        return "\(providerId.prefix(6))…\(providerId.suffix(4))"
    }

    /// City when known, otherwise the country name.
    var placeName: String {
        city.isEmpty ? CountryName.name(for: country) : city
    }
}

nonisolated enum NodeCount {
    static func text(_ count: Int) -> String {
        count == 1 ? "1 node" : "\(count.formatted()) nodes"
    }
}

nonisolated enum CountryName {
    static func name(for code: String) -> String {
        guard !code.isEmpty else { return "Best available" }
        return Locale.current.localizedString(forRegionCode: code) ?? code
    }
}
