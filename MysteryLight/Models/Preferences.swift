import Foundation

/// App settings. DNS also goes to `SharedSettings` because the tunnel reads it.
nonisolated struct Preferences: Codable, Equatable, Sendable {
    var maxPricePerGiB: Double?
    var maxPricePerHour: Double?
    var killSwitch = false
    var connectOnDemand = false
    var allowLAN = true
    var dns = DNSOption.auto

    /// Whether the change has to be saved to the VPN configuration.
    func affectsConfiguration(comparedTo other: Preferences) -> Bool {
        killSwitch != other.killSwitch || connectOnDemand != other.connectOnDemand || allowLAN != other.allowLAN
    }
}

nonisolated enum DNSOption: String, Codable, CaseIterable, Sendable {
    case auto, provider, system

    var label: String {
        switch self {
        case .auto: "Auto"
        case .provider: "Node"
        case .system: "System"
        }
    }
}

/// A finished session, recorded by the app from the last tunnel snapshot.
nonisolated struct SessionRecord: Codable, Identifiable, Sendable, Equatable {
    var id = UUID()
    var country: String
    var providerID: String
    var endedAt: Date
    var seconds: Int64
    var bytesReceived: Int64
    var bytesSent: Int64
    var spent: Double
}

/// Small JSON files in the app's own container.
nonisolated enum LocalStore {
    private static var directory: URL {
        URL.applicationSupportDirectory
    }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: directory.appending(path: name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: directory.appending(path: name), options: .atomic)
        } catch {
            assertionFailure("Could not save \(name): \(error)")
        }
    }
}
