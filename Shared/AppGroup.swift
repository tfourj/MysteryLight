import Foundation

/// Paths shared by the app and the packet tunnel extension.
nonisolated enum AppGroup {
    static let defaultIdentifier = "group.com.tfourj.MysteryLight"
    private static let defaultTunnelBundleIdentifier = "com.tfourj.MysteryLight.Tunnel"
    static let tunnelExtensionName = "MysteryLightTunnel.appex"

    /// The group the build was signed with. Sideloading tools often rename it, for example by
    /// adding a team ID, so the project's name is only the fallback.
    static let identifier: String = {
        let groups = SigningInfo.current.appGroups
        return groups.first { $0.hasPrefix(defaultIdentifier) } ?? groups.first ?? defaultIdentifier
    }()

    /// The embedded extension's identifier, which signing tools may also have renamed.
    static var tunnelBundleIdentifier: String {
        tunnelExtensionURL.flatMap { Bundle(url: $0)?.bundleIdentifier } ?? defaultTunnelBundleIdentifier
    }

    /// The tunnel extension inside the app bundle. Nil from the extension itself.
    static var tunnelExtensionURL: URL? {
        guard let plugIns = Bundle.main.builtInPlugInsURL else { return nil }
        let url = plugIns.appending(path: tunnelExtensionName, directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static var isAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) != nil
    }

    /// Without the group, the app keeps running on its own storage so it can explain what is
    /// wrong. The tunnel cannot share data with it then.
    static var container: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
            ?? URL.applicationSupportDirectory.appending(path: "AppGroupFallback", directoryHint: .isDirectory)
    }

    /// Keystore read by both nodes, encrypted with `KeychainSecret.keystorePassphrase()`.
    static var keystoreDirectory: URL {
        container.appending(path: "keystore", directoryHint: .isDirectory)
    }

    /// Old data dir of the app node. Its database lock got the suspended app killed, so the app
    /// node now keeps its data in the app's own container and this is only cleaned up.
    static var legacyAppNodeDirectory: URL {
        container.appending(path: "node-app", directoryHint: .isDirectory)
    }

    /// Data dir of the node that runs in the tunnel extension.
    static var tunnelNodeDirectory: URL {
        container.appending(path: "node-tunnel", directoryHint: .isDirectory)
    }

    /// Latest tunnel snapshot, written by the extension.
    static var tunnelSnapshot: URL {
        container.appending(path: "tunnel-snapshot.json")
    }
}
