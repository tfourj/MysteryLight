import Foundation
import MysteriumCore
import os

/// Identity details from the node.
nonisolated struct IdentityInfo: Codable, Sendable, Equatable {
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
/// Go calls block, so they run on a concurrent queue, and each one gives up after a timeout so a
/// stuck network call can never hold the UI.
nonisolated final class NodeService: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.tfourj.MysteryLight.node", attributes: .concurrent)
    private let condition = NSCondition()
    private var startedNode: MlcoreNode?
    private let logger = Logger(subsystem: "com.tfourj.MysteryLight", category: "node")

    private var node: MlcoreNode? {
        get { condition.withLock { startedNode } }
        set {
            condition.withLock {
                startedNode = newValue
                condition.broadcast()
            }
        }
    }

    /// Node data stays out of the App Group: iOS kills a suspended app that holds a file lock
    /// in a shared container, and the node's database keeps one open.
    static var dataDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "node", directoryHint: .isDirectory)
    }

    func start() async throws {
        try await run("start", timeout: 60) { [self] in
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
        let data = try await run("proposals") { try self.started().proposals() }
        return try JSONDecoder().decode([Proposal].self, from: data)
    }

    /// Creates an identity, or returns the existing one when the keystore already has one.
    func createIdentity() async throws -> IdentityInfo {
        try await run("createIdentity") {
            let identity = try self.started().useIdentity("", passphrase: try KeychainSecret.keystorePassphrase())
            return Self.info(identity)
        }
    }

    func importKeystore(_ data: Data, passphrase: String) async throws -> IdentityInfo {
        try await run("importKeystore") {
            let node = try self.started()
            let secret = try KeychainSecret.keystorePassphrase()
            var error: NSError?
            let address = node.importIdentity(data, passphrase: passphrase, newPassphrase: secret, error: &error)
            if let error { throw NodeError.from(error) }
            return Self.info(try node.useIdentity(address, passphrase: secret))
        }
    }

    func importPrivateKey(_ hexKey: String) async throws -> IdentityInfo {
        try await run("importPrivateKey") {
            let node = try self.started()
            let secret = try KeychainSecret.keystorePassphrase()
            var error: NSError?
            let address = node.importPrivateKey(hexKey, newPassphrase: secret, error: &error)
            if let error { throw NodeError.from(error) }
            return Self.info(try node.useIdentity(address, passphrase: secret))
        }
    }

    func identity(_ address: String) async throws -> IdentityInfo {
        try await run("identity") {
            Self.info(try self.started().useIdentity(address, passphrase: try KeychainSecret.keystorePassphrase()))
        }
    }

    /// Keystore JSON of the identity, encrypted with `passphrase`.
    func exportKeystore(_ address: String, passphrase: String) async throws -> Data {
        try await run("exportKeystore") {
            try self.started().exportIdentity(address, passphrase: try KeychainSecret.keystorePassphrase(), newPassphrase: passphrase)
        }
    }

    func balance(_ address: String, refresh: Bool) async throws -> Double {
        try await run("balance") {
            let node = try self.started()
            return refresh ? node.refreshBalance(address) : node.balance(address)
        }
    }

    func registrationFee() async throws -> Double {
        try await run("registrationFee") {
            var fee: Double = 0
            try self.started().registrationFee(&fee)
            return fee
        }
    }

    func register(_ address: String) async throws {
        try await run("register") { try self.started().registerIdentity(address) }
    }

    /// Waits for `start`, so screens opened during startup load once the node is up.
    private func started() throws -> MlcoreNode {
        condition.lock()
        defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(60)
        while startedNode == nil, condition.wait(until: deadline) {}
        guard let startedNode else { throw NodeError.message("The node is not running") }
        return startedNode
    }

    /// Runs a Go call off the main thread. After `timeout` seconds the caller gets an error; the
    /// Go call keeps running and its result is dropped.
    private func run<T: Sendable>(
        _ name: String,
        timeout: TimeInterval = 30,
        _ work: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let started = Date()
        let logger = logger
        return try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            queue.async {
                let result = Result { try work() }
                let elapsed = Date().timeIntervalSince(started)
                if case .failure(let error) = result {
                    logger.error("\(name, privacy: .public) failed after \(elapsed, format: .fixed(precision: 1))s: \(error.localizedDescription, privacy: .public)")
                } else {
                    logger.info("\(name, privacy: .public) took \(elapsed, format: .fixed(precision: 1))s")
                }
                once.resume(with: result)
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                if once.resume(with: .failure(NodeError.message("The node did not respond in time."))) {
                    logger.error("\(name, privacy: .public) timed out after \(timeout, format: .fixed(precision: 0))s")
                }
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

/// Resumes a continuation once, from whichever of the call or its timeout finishes first.
nonisolated private final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    @discardableResult
    func resume(with result: Result<T, Error>) -> Bool {
        let pending = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(with: result)
        return pending != nil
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
