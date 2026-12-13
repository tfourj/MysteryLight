import Foundation

/// Paths shared by the app and the packet tunnel extension.
nonisolated enum AppGroup {
    static let identifier = "group.com.tfourj.MysteryLight"
    static let tunnelBundleIdentifier = "com.tfourj.MysteryLight.Tunnel"

    static var container: URL {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) else {
            fatalError("App Group \(identifier) is not configured")
        }
        return url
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
