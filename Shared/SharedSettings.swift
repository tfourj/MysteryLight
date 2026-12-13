import Foundation

/// What the tunnel connects to. An empty provider list means the best node in `country`.
nonisolated struct ConnectTarget: Codable, Sendable, Equatable, Hashable {
    var country: String
    var providerIDs: [String] = []
}

/// Settings the tunnel needs when it starts without the app, for example on demand.
nonisolated enum SharedSettings {
    private static let defaults = UserDefaults(suiteName: AppGroup.identifier) ?? .standard

    private enum Key {
        static let identityAddress = "identityAddress"
        static let dnsOption = "dnsOption"
        static let lastTarget = "lastTarget"
    }

    static var identityAddress: String? {
        get { defaults.string(forKey: Key.identityAddress) }
        set { defaults.set(newValue, forKey: Key.identityAddress) }
    }

    /// Node DNS option: auto, provider or system.
    static var dnsOption: String {
        get { defaults.string(forKey: Key.dnsOption) ?? "auto" }
        set { defaults.set(newValue, forKey: Key.dnsOption) }
    }

    static var lastTarget: ConnectTarget? {
        get {
            defaults.data(forKey: Key.lastTarget).flatMap { try? JSONDecoder().decode(ConnectTarget.self, from: $0) }
        }
        set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.lastTarget)
        }
    }
}
