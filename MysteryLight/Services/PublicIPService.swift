import Foundation

/// The public IP and location as seen from the internet. App traffic goes through the tunnel,
/// so this shows the node's IP while connected.
nonisolated struct PublicLocation: Decodable, Sendable, Equatable {
    var ip: String
    var country: String
    var city: String?
}

nonisolated enum PublicIPService {
    private static let url = URL(string: "https://location.mysterium.network/api/v1/location")!

    static func fetch() async throws -> PublicLocation {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let (data, _) = try await URLSession(configuration: config).data(from: url)
        return try JSONDecoder().decode(PublicLocation.self, from: data)
    }
}
