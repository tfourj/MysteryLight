import Foundation

/// App settings. DNS, node type and the hotspot proxy also go to `SharedSettings` because the
/// tunnel reads them.
nonisolated struct Preferences: Codable, Equatable, Sendable {
    var maxPricePerGiB: Double?
    var maxPricePerHour: Double?
    var killSwitch = false
    var connectOnDemand = false
    var allowLAN = true
    var dns = DNSOption.auto
    var nodeType = NodeType.any
    var hideIPs = false
    var hotspotProxy = false
    var locationSort = LocationSort.name
    /// Account, Settings and Console as tabs instead of sheets opened from Home.
    var tabBar = false

    init() {}

    /// Missing keys keep their defaults, so adding a setting never resets the others.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Preferences()
        maxPricePerGiB = try c.decodeIfPresent(Double.self, forKey: .maxPricePerGiB)
        maxPricePerHour = try c.decodeIfPresent(Double.self, forKey: .maxPricePerHour)
        killSwitch = try c.decodeIfPresent(Bool.self, forKey: .killSwitch) ?? defaults.killSwitch
        connectOnDemand = try c.decodeIfPresent(Bool.self, forKey: .connectOnDemand) ?? defaults.connectOnDemand
        allowLAN = try c.decodeIfPresent(Bool.self, forKey: .allowLAN) ?? defaults.allowLAN
        dns = (try? c.decodeIfPresent(DNSOption.self, forKey: .dns)) ?? defaults.dns
        nodeType = (try? c.decodeIfPresent(NodeType.self, forKey: .nodeType)) ?? defaults.nodeType
        hideIPs = try c.decodeIfPresent(Bool.self, forKey: .hideIPs) ?? defaults.hideIPs
        hotspotProxy = try c.decodeIfPresent(Bool.self, forKey: .hotspotProxy) ?? defaults.hotspotProxy
        locationSort = (try? c.decodeIfPresent(LocationSort.self, forKey: .locationSort)) ?? defaults.locationSort
        tabBar = try c.decodeIfPresent(Bool.self, forKey: .tabBar) ?? defaults.tabBar
    }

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

/// Order of countries and nodes in Locations.
nonisolated enum LocationSort: String, Codable, CaseIterable, Sendable {
    case name, price, quality, nodes

    var label: String {
        switch self {
        case .name: "Name"
        case .price: "Lowest price"
        case .quality: "Best quality"
        case .nodes: "Most nodes"
        }
    }
}

/// Which kind of IP the nodes have. Raw values are the discovery API's `ip_type`; empty means any.
nonisolated enum NodeType: String, Codable, CaseIterable, Sendable {
    case any = ""
    case residential
    case hosting

    var label: String {
        switch self {
        case .any: "Both"
        case .residential: "Residential"
        case .hosting: "Hosting"
        }
    }

    func matches(_ ipType: String) -> Bool {
        self == .any || ipType == rawValue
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
    /// Address of the identity that paid. Nil for sessions recorded before identities could be switched.
    var identity: String?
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
