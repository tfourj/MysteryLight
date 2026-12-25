import Foundation

/// Looks up the newest Mysterium node release, to tell whether the bundled node is outdated.
enum NodeReleaseService {
    private static let url = URL(string: "https://api.github.com/repos/mysteriumnetwork/node/releases/latest")!
    private static let cacheLifetime: TimeInterval = 60 * 60
    private static var cached: (version: String, date: Date)?

    private struct Release: Decodable {
        var tagName: String
    }

    /// Whether the version is older than the newest release, or nil when that cannot be looked up.
    static func isOutdated(_ version: String) async -> Bool? {
        do {
            let latest = try await latestVersion()
            return version.compare(latest, options: .numeric) == .orderedAscending
        } catch {
            if !Task.isCancelled {
                AppLog.app.warning("Node release check failed: \(error.localizedDescription)", category: "node")
            }
            return nil
        }
    }

    private static func latestVersion() async throws -> String {
        if let cached, Date.now.timeIntervalSince(cached.date) < cacheLifetime {
            return cached.version
        }
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let version = try decoder.decode(Release.self, from: data).tagName
        cached = (version, .now)
        return version
    }
}
