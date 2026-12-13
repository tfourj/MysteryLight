import Foundation

/// Keys of the options dictionary passed to `startVPNTunnel(options:)`.
nonisolated enum TunnelStartOption {
    static let identityPassphrase = "identityPassphrase"
    static let providers = "providers"
    static let country = "country"
    static let dns = "dns"
}

/// Messages the app sends with `sendProviderMessage`.
nonisolated enum TunnelCommand: String, Codable, Sendable {
    case snapshot
    case freeMemory
}

/// State of the tunnel, returned for `TunnelCommand.snapshot` and written to the App Group.
nonisolated struct TunnelSnapshot: Codable, Sendable, Equatable {
    var phase: String = "Idle"
    var nodeState: String = ""
    var identity: String = ""
    var providerID: String = ""
    var country: String = ""
    var seconds: Int64 = 0
    var bytesReceived: Int64 = 0
    var bytesSent: Int64 = 0
    var spent: Double = 0
    var lastError: String = ""
    var memory = TunnelMemory()
    var updatedAt = Date()
}

/// Memory numbers of the extension process, in bytes.
nonisolated struct TunnelMemory: Codable, Sendable, Equatable {
    var footprint: Int64 = 0
    var peakFootprint: Int64 = 0
    var goHeapInuse: Int64 = 0
    var goSys: Int64 = 0
    var goroutines: Int64 = 0
    var numGC: Int64 = 0
}
