import Foundation

/// The public IP and location as seen from the internet. App traffic goes through the tunnel,
/// so this shows the node's IP while connected.
nonisolated struct PublicLocation: Codable, Sendable, Equatable {
    var ip: String
    var country: String
    var city: String?
}

nonisolated enum PublicIPService {
    private static let url = URL(string: "https://location.mysterium.network/api/v1/location")!

    /// Retries by default: the first request through a just connected node can stall.
    static func fetch(attempts: Int = 2, timeout: TimeInterval = 20) async throws -> PublicLocation {
        var attempt = 1
        while true {
            do {
                return try await request(timeout: timeout)
            } catch where attempt < attempts && !Task.isCancelled {
                AppLog.app.warning("IP lookup failed, retrying: \(error.localizedDescription)", category: "ip")
                attempt += 1
            }
        }
    }

    private static func request(timeout: TimeInterval) async throws -> PublicLocation {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let (data, _) = try await URLSession(configuration: config).data(from: url)
        return try JSONDecoder().decode(PublicLocation.self, from: data)
    }
}
