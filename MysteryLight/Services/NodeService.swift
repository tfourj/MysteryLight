import Foundation
import MysteriumCore

/// Identity details from the node.
nonisolated struct IdentityInfo: Sendable, Equatable {
    var address: String
    var channelAddress: String
    var registrationStatus: String

    var isRegistered: Bool {
        registrationStatus == "Registered"
    }

    var isRegistering: Bool {
        registrationStatus == "InProgress"
    }
}

/// The node that runs in the app: discovery, identity and balance. Connections run in the tunnel.
/// Go calls block, so they run on a private queue.
nonisolated final class NodeService: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.tfourj.MysteryLight.node")
    private var node: MlcoreNode?

    /// Node data stays out of the App Group: iOS kills a suspended app that holds a file lock
    /// in a shared container, and the node's database keeps one open.
    static var dataDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "node", directoryHint: .isDirectory)
    }

    func start() async throws {
        try await run { [self] in
            guard node == nil else { return }
            let fm = FileManager.default
            try? fm.removeItem(at: AppGroup.legacyAppNodeDirectory)
            try fm.createDirectory(at: Self.dataDirectory, withIntermediateDirectories: true)
            try fm.createDirectory(at: AppGroup.keystoreDirectory, withIntermediateDirectories: true)

            let options = MlcoreNewOptions()
            options?.keystoreDir = AppGroup.keystoreDirectory.path

            var error: NSError?
            guard let node = MlcoreNewNode(Self.dataDirectory.path, options, nil, &error) else {
                throw error ?? NodeError.message("Could not start the node")
            }
            self.node = node
        }
    }

    func proposals() async throws -> [Proposal] {
        let data = try await run { try self.started().proposals() }
        return try JSONDecoder().decode([Proposal].self, from: data)
    }

    /// Creates an identity, or returns the existing one when the keystore already has one.
    func createIdentity() async throws -> IdentityInfo {
        try await run {
            let identity = try self.started().useIdentity("", passphrase: try KeychainSecret.keystorePassphrase())
            return Self.info(identity)
        }
    }

    func importKeystore(_ data: Data, passphrase: String) async throws -> IdentityInfo {
        try await run {
            let node = try self.started()
            let secret = try KeychainSecret.keystorePassphrase()
            var error: NSError?
            let address = node.importIdentity(data, passphrase: passphrase, newPassphrase: secret, error: &error)
            if let error { throw NodeError.from(error) }
            return Self.info(try node.useIdentity(address, passphrase: secret))
        }
    }

    func importPrivateKey(_ hexKey: String) async throws -> IdentityInfo {
        try await run {
            let node = try self.started()
            let secret = try KeychainSecret.keystorePassphrase()
            var error: NSError?
            let address = node.importPrivateKey(hexKey, newPassphrase: secret, error: &error)
            if let error { throw NodeError.from(error) }
            return Self.info(try node.useIdentity(address, passphrase: secret))
        }
    }

    func identity(_ address: String) async throws -> IdentityInfo {
        try await run {
            Self.info(try self.started().useIdentity(address, passphrase: try KeychainSecret.keystorePassphrase()))
        }
    }

    /// Keystore JSON of the identity, encrypted with `passphrase`.
    func exportKeystore(_ address: String, passphrase: String) async throws -> Data {
        try await run {
            try self.started().exportIdentity(address, passphrase: try KeychainSecret.keystorePassphrase(), newPassphrase: passphrase)
        }
    }

    func balance(_ address: String, refresh: Bool) async throws -> Double {
        try await run {
            let node = try self.started()
            return refresh ? node.refreshBalance(address) : node.balance(address)
        }
    }

    func registrationFee() async throws -> Double {
        try await run {
            var fee: Double = 0
            try self.started().registrationFee(&fee)
            return fee
        }
    }

    func register(_ address: String) async throws {
        try await run { try self.started().registerIdentity(address) }
    }

    private func started() throws -> MlcoreNode {
        guard let node else { throw NodeError.message("The node is not running") }
        return node
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    private static func info(_ identity: MlcoreIdentity) -> IdentityInfo {
        IdentityInfo(
            address: identity.address,
            channelAddress: identity.channelAddress,
            registrationStatus: identity.registrationStatus
        )
    }
}

nonisolated enum NodeError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let message): message
        }
    }

    /// Turns Go error strings into something a person can act on.
    static func from(_ error: Error) -> NodeError {
        let text = error.localizedDescription
        if text.contains("could not decrypt key") {
            return .message("Wrong passphrase for this keystore.")
        }
        return .message(text)
    }
}
