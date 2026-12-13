import Foundation
import MysteriumCore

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
    private let log = AppLog.app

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

            NodeLogForwarder.install(log)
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
        // Over a slow node the full list (several MB) can take well over 30 s.
        let data = try await run("proposals", timeout: 120) { try self.started().proposals() }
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

    /// Adds a new identity next to the existing ones.
    func createNewIdentity() async throws -> IdentityInfo {
        try await run("createNewIdentity") {
            let node = try self.started()
            let secret = try KeychainSecret.keystorePassphrase()
            var error: NSError?
            let address = node.createNewIdentity(secret, error: &error)
            if let error { throw NodeError.from(error) }
            return Self.info(try node.useIdentity(address, passphrase: secret))
        }
    }

    /// Addresses of all identities on this device.
    func identities() async throws -> [String] {
        let data = try await run("identities") { try self.started().identities() }
        return try JSONDecoder().decode([String].self, from: data)
    }

    func removeIdentity(_ address: String) async throws {
        try await run("removeIdentity") { try self.started().removeIdentity(address) }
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
            guard refresh else { return node.balance(address) }
            // Fails instead of reporting zero when the node could not fetch the balance yet.
            var balance: Double = 0
            try node.refreshBalance(address, ret0_: &balance)
            return balance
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

    /// Version of the Mysterium node built into the core.
    static var nodeVersion: String {
        MlcoreNodeVersion()
    }

    func topUpGateways() async throws -> [TopUpGateway] {
        let data = try await run("topUpGateways") { try self.started().topUpGateways() }
        return try JSONDecoder().decode([TopUpGateway].self, from: data)
    }

    /// Creates an order for `amountUSD` paid in `payCurrency`. An empty `country` uses the node's original location.
    func createTopUp(
        _ address: String,
        method: TopUpMethod,
        amountUSD: Double,
        payCurrency: String,
        country: String
    ) async throws -> TopUpOrder {
        let amount = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), amountUSD)
        let data = try await run("createTopUp") {
            try self.started().createTopUp(address, gateway: method.rawValue, amountUSD: amount, payCurrency: payCurrency, country: country)
        }
        return try JSONDecoder().decode(TopUpOrder.self, from: data)
    }

    func topUp(_ address: String, id: String) async throws -> TopUpOrder {
        let data = try await run("topUp") { try self.started().topUp(address, id_: id) }
        return try JSONDecoder().decode(TopUpOrder.self, from: data)
    }

    /// All orders of the identity, with their dates when the payment service gives them.
    func topUps(_ address: String) async throws -> [TopUpOrder] {
        let data = try await run("topUps") { try self.started().topUps(address) }
        return try JSONDecoder().decode([TopUpOrder].self, from: data)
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
        let log = log
        return try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            queue.async {
                let result = Result { try work() }
                let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))
                if case .failure(let error) = result {
                    log.error("\(name) failed after \(elapsed)s: \(error.localizedDescription)", category: "calls")
                } else {
                    log.debug("\(name) took \(elapsed)s", category: "calls")
                }
                once.resume(with: result)
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                if once.resume(with: .failure(NodeError.message("The node did not respond in time."))) {
                    log.error("\(name) timed out after \(Int(timeout))s", category: "calls")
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
        // The payment service answers with "... [error_code] Message for people".
        if let range = text.range(of: #"\[[a-z_]+\] "#, options: .regularExpression) {
            return .message(String(text[range.upperBound...]))
        }
        return .message(text)
    }
}
