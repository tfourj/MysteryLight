import Foundation
import NetworkExtension
import Observation

/// Owns the VPN configuration and talks to the packet tunnel extension.
@Observable
final class TunnelController {
    private(set) var status: NEVPNStatus = .invalid
    private(set) var snapshot = TunnelSnapshot()
    private(set) var errorMessage = ""

    /// Called with the last snapshot when a connected session ends.
    var onSessionEnded: ((TunnelSnapshot) -> Void)?
    /// Called on every VPN status change.
    var onStatusChange: ((NEVPNStatus) -> Void)?

    var isActive: Bool {
        [.connected, .connecting, .reasserting].contains(status)
    }

    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?
    private var pollTask: Task<Void, Never>?
    private var wasConnected = false
    /// Whether a status request went unanswered this session, so it is logged once.
    private var loggedTimeout = false
    /// Set once the extension left a status request unanswered. Polls then read its file,
    /// which is quicker, and ask it again only every tenth poll.
    private var readsFile = false
    private var polls = 0
    /// When the app last started a connection. Snapshot files from before it belong to an
    /// earlier session, and their errors and totals would be shown as this one's.
    private var connectStartedAt = Date.distantPast
    private var stopRequested = false
    /// Options of the last connect, for starting it again.
    private var startOptions: [String: NSObject] = [:]
    /// Whether the last connect was already started again after iOS failed it.
    private var restarted = false

    func load() async {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            manager = managers.first
            if let manager {
                observe(manager)
                setStatus(manager.connection.status)
            }
        } catch {
            fail(error)
        }
    }

    func connect(to target: ConnectTarget, providers: [String], preferences: Preferences) async {
        errorMessage = ""
        SharedSettings.lastTarget = target
        SharedSettings.dnsOption = preferences.dns.rawValue
        SharedSettings.nodeType = preferences.nodeType.rawValue
        do {
            let manager = try await preparedManager(preferences)
            let options: [String: NSObject] = [
                TunnelStartOption.providers: providers.joined(separator: ",") as NSString,
                TunnelStartOption.country: target.country as NSString,
                TunnelStartOption.ipType: (target.providerIDs.isEmpty ? preferences.nodeType.rawValue : "") as NSString,
            ]
            connectStartedAt = Date()
            snapshot = TunnelSnapshot()
            loggedTimeout = false
            readsFile = false
            stopRequested = false
            startOptions = options
            restarted = false
            try manager.connection.startVPNTunnel(options: options)
        } catch {
            fail(error)
        }
    }

    func disconnect() async {
        guard let manager else { return }
        stopRequested = true
        // With on demand enabled the system would start the tunnel again right away.
        if manager.isOnDemandEnabled {
            manager.isOnDemandEnabled = false
            try? await manager.saveToPreferences()
        }
        manager.connection.stopVPNTunnel()
    }

    /// Stops the tunnel and waits until it is down, so another connection can start.
    /// Connecting again turns on demand back on if it is enabled.
    func disconnectAndWait() async {
        guard status != .disconnected, status != .invalid else { return }
        await disconnect()
        for _ in 0..<50 where status != .disconnected && status != .invalid {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Applies settings to an existing configuration. A new one gets them on first connect.
    func apply(_ preferences: Preferences) async {
        guard let manager else { return }
        configure(manager, preferences)
        do {
            try await manager.saveToPreferences()
        } catch {
            fail(error)
        }
    }

    func freeMemory() async {
        await send(.freeMemory)
    }

    /// Has a running tunnel start or stop the hotspot proxy after the setting changed.
    func updateProxy() async {
        await send(.updateProxy)
    }

    private func preparedManager(_ preferences: Preferences) async throws -> NETunnelProviderManager {
        let manager = manager ?? NETunnelProviderManager()
        configure(manager, preferences)
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()

        if self.manager == nil {
            self.manager = manager
            observe(manager)
        }
        return manager
    }

    private func configure(_ manager: NETunnelProviderManager, _ preferences: Preferences) {
        let proto = (manager.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = AppGroup.tunnelBundleIdentifier
        proto.serverAddress = "Mysterium network"
        proto.includeAllNetworks = preferences.killSwitch
        proto.excludeLocalNetworks = preferences.allowLAN
        manager.protocolConfiguration = proto
        manager.localizedDescription = "MysteryLight"
        manager.isEnabled = true

        let rule = NEOnDemandRuleConnect()
        rule.interfaceTypeMatch = .any
        manager.onDemandRules = [rule]
        manager.isOnDemandEnabled = preferences.connectOnDemand
    }

    private func observe(_ manager: NETunnelProviderManager) {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: manager.connection,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.setStatus(manager.connection.status)
            }
        }
    }

    private func fail(_ error: Error) {
        AppLog.app.error("VPN: \(error.localizedDescription)", category: "vpn")
        let nsError = error as NSError
        let refused = (nsError.domain == NEVPNErrorDomain && nsError.code == NEVPNError.configurationReadWriteFailed.rawValue)
            || nsError.domain == "NEConfigurationErrorDomain"
        errorMessage = refused
            ? "iOS did not save the VPN configuration. If you allowed it, this build is probably missing the Network Extension entitlement."
            : error.localizedDescription
    }

    private func setStatus(_ newStatus: NEVPNStatus) {
        if newStatus != status {
            AppLog.app.info("VPN status: \(newStatus.label)", category: "vpn")
        }
        status = newStatus
        if newStatus == .disconnected {
            // Listeners see the session's final snapshot, with its error if it failed.
            Task {
                if await finishSession() { return }
                onStatusChange?(newStatus)
            }
        } else {
            onStatusChange?(newStatus)
        }

        if newStatus == .connected {
            wasConnected = true
        }
        if isActive {
            startPolling()
        } else {
            pollTask?.cancel()
            pollTask = nil
        }
    }

    /// Returns true when it started the connection again.
    private func finishSession() async -> Bool {
        await send(.snapshot)
        if wasConnected, snapshot.seconds > 0 {
            onSessionEnded?(snapshot)
        }
        let failedBeforeConnecting = !wasConnected && !stopRequested
        wasConnected = false
        stopRequested = false

        // A connect iOS ended before the extension reported anything: use the reason iOS gives.
        let startedAt = connectStartedAt
        guard startedAt != .distantPast, failedBeforeConnecting, snapshot.phase != "Failed", let manager,
              let error = await Self.lastDisconnectError(manager.connection),
              connectStartedAt == startedAt
        else { return false }

        let nsError = error as NSError
        let reason = "\(error.localizedDescription) (\(nsError.domain) \(nsError.code))"
        // The first start after an app update can fail before the extension runs. A second one works.
        if snapshot.phase == "Idle", !restarted {
            restarted = true
            AppLog.app.warning("VPN start failed before the tunnel ran, starting again: \(reason)", category: "vpn")
            connectStartedAt = Date()
            snapshot = TunnelSnapshot()
            do {
                try manager.connection.startVPNTunnel(options: startOptions)
                return true
            } catch {
                AppLog.app.error("VPN: \(error.localizedDescription)", category: "vpn")
            }
        }
        AppLog.app.error("VPN start failed: \(reason)", category: "vpn")
        snapshot.phase = "Failed"
        snapshot.lastError = error.localizedDescription
        return false
    }

    private static func lastDisconnectError(_ connection: NEVPNConnection) async -> Error? {
        await withCheckedContinuation { continuation in
            connection.fetchLastDisconnectError { error in
                nonisolated(unsafe) let error = error
                continuation.resume(returning: error)
            }
        }
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.send(.snapshot)
                // The file is read more often: the extension writes it about once a second.
                let readsFile = self?.readsFile ?? false
                try? await Task.sleep(for: readsFile ? .milliseconds(500) : .seconds(1))
            }
        }
    }

    private func send(_ command: TunnelCommand) async {
        guard let session = manager?.connection as? NETunnelProviderSession else { return }

        if session.status == .disconnected || session.status == .invalid {
            readSnapshotFile()
            return
        }
        if command == .snapshot, readsFile {
            polls += 1
            if polls % 10 != 0 {
                readSnapshotFile()
                return
            }
        }

        let reply = await Self.message(command, to: session)
        if case .data(let data) = reply, let decoded = try? JSONDecoder().decode(TunnelSnapshot.self, from: data) {
            snapshot = decoded
            readsFile = false
            return
        }
        // The extension can miss messages, for example ones sent while it is still starting.
        // It writes its file on every change and at least every two seconds.
        if case .timedOut = reply {
            readsFile = true
            if !loggedTimeout {
                loggedTimeout = true
                AppLog.app.warning("Tunnel did not answer a status request, reading its file", category: "vpn")
            }
        }
        readSnapshotFile()
    }

    private enum Reply: Sendable {
        case data(Data)
        case empty
        case timedOut
    }

    /// Sends a message and waits up to two seconds: iOS may never call the reply handler.
    private static func message(_ command: TunnelCommand, to session: NETunnelProviderSession) async -> Reply {
        await withCheckedContinuation { continuation in
            let once = ReplyOnce(continuation)
            do {
                try session.sendProviderMessage(Data(command.rawValue.utf8)) { response in
                    once.resume(response.map(Reply.data) ?? .empty)
                }
            } catch {
                once.resume(.empty)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                once.resume(.timedOut)
            }
        }
    }

    /// After the extension exits, its last snapshot still holds the error and totals.
    private func readSnapshotFile() {
        guard
            let data = try? Data(contentsOf: AppGroup.tunnelSnapshot),
            let decoded = try? JSONDecoder().decode(TunnelSnapshot.self, from: data),
            decoded.updatedAt >= connectStartedAt
        else { return }
        snapshot = decoded
    }
}

extension NEVPNStatus {
    var label: String {
        switch self {
        case .invalid: "Not configured"
        case .disconnected: "Disconnected"
        case .connecting: "Connecting"
        case .connected: "Connected"
        case .reasserting: "Reconnecting"
        case .disconnecting: "Disconnecting"
        @unknown default: "Unknown"
        }
    }
}

/// Resumes a continuation once: with the reply, or after the timeout, whichever comes first.
nonisolated private final class ReplyOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: T) {
        let pending = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}
