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

    /// Data dir of the node that runs in the app.
    static var appNodeDirectory: URL {
        container.appending(path: "node-app", directoryHint: .isDirectory)
    }

    /// Data dir of the node that runs in the tunnel extension.
    static var tunnelNodeDirectory: URL {
        container.appending(path: "node-tunnel", directoryHint: .isDirectory)
    }

    /// Keystore JSON picked on the phase 0 spike screen.
    static var importedKeystore: URL {
        container.appending(path: "identity/keystore.json")
    }

    /// Latest tunnel snapshot, written by the extension.
    static var tunnelSnapshot: URL {
        container.appending(path: "tunnel-snapshot.json")
    }
}
