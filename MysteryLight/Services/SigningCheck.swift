import Foundation

/// A signing problem that stops the VPN from working.
nonisolated enum SigningProblem: String, Identifiable, Sendable {
    case missingTunnel
    case appNotEntitled
    case tunnelNotEntitled
    case noAppGroup
    case appGroupNotShared
    case keychainNotShared

    var id: String { rawValue }

    var title: String {
        switch self {
        case .missingTunnel: "Tunnel extension missing"
        case .appNotEntitled: "No Network Extension entitlement"
        case .tunnelNotEntitled: "Tunnel has no Network Extension entitlement"
        case .noAppGroup: "No App Group"
        case .appGroupNotShared: "App Group not shared"
        case .keychainNotShared: "Keychain group not shared"
        }
    }

    var detail: String {
        switch self {
        case .missingTunnel:
            "The signing tool removed MysteryLightTunnel.appex. Sign again and keep app extensions."
        case .appNotEntitled:
            "Free Apple accounts cannot sign Network Extensions. Sign with a paid developer account."
        case .tunnelNotEntitled:
            "The tunnel extension was signed without packet-tunnel-provider."
        case .noAppGroup:
            "The app cannot share your identity and settings with the tunnel."
        case .appGroupNotShared:
            "The app and the tunnel were signed with different App Groups."
        case .keychainNotShared:
            "The app and the tunnel were signed with different keychain groups, so the tunnel cannot unlock your identity."
        }
    }
}

/// Compares the entitlements the app and the tunnel were signed with against what the VPN needs.
nonisolated enum SigningCheck {
    static func run() -> [SigningProblem] {
        #if targetEnvironment(simulator)
        // Simulator builds keep entitlements outside the signature.
        return []
        #else
        guard let tunnelURL = AppGroup.tunnelExtensionURL else { return [.missingTunnel] }
        let app = SigningInfo.current
        let tunnel = SigningInfo(executable: Bundle(url: tunnelURL)?.executableURL)

        var problems: [SigningProblem] = []
        if !app.canRunPacketTunnel {
            problems.append(.appNotEntitled)
        }
        if !tunnel.canRunPacketTunnel {
            problems.append(.tunnelNotEntitled)
        }
        if !AppGroup.isAvailable {
            problems.append(.noAppGroup)
        } else if !tunnel.appGroups.contains(AppGroup.identifier) {
            problems.append(.appGroupNotShared)
        }
        // Keychain items go to the first group, so both need the same one.
        if app.keychainGroups.first == nil || app.keychainGroups.first != tunnel.keychainGroups.first {
            problems.append(.keychainNotShared)
        }
        return problems
        #endif
    }
}
