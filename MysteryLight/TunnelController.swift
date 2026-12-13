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
            try manager.connection.startVPNTunnel(options: options)
        } catch {
            fail(error)
        }
    }

    func disconnect() async {
        guard let manager else { return }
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
        onStatusChange?(newStatus)

        if newStatus == .connected {
            wasConnected = true
        }
        if isActive {
            startPolling()
        } else {
            pollTask?.cancel()
            pollTask = nil
        }
        if newStatus == .disconnected {
            Task { await finishSession() }
        }
    }

    private func finishSession() async {
        await send(.snapshot)
        if wasConnected, snapshot.seconds > 0 {
            onSessionEnded?(snapshot)
        }
        wasConnected = false
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.send(.snapshot)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func send(_ command: TunnelCommand) async {
        guard let session = manager?.connection as? NETunnelProviderSession else { return }

        if session.status == .disconnected || session.status == .invalid {
            readSnapshotFile()
            return
        }

        let data: Data? = await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(Data(command.rawValue.utf8)) { response in
                    continuation.resume(returning: response)
                }
            } catch {
                continuation.resume(returning: nil)
            }
        }
        if let data, let decoded = try? JSONDecoder().decode(TunnelSnapshot.self, from: data) {
            snapshot = decoded
        }
    }

    /// After the extension exits, its last snapshot still holds the error and totals.
    private func readSnapshotFile() {
        guard
            let data = try? Data(contentsOf: AppGroup.tunnelSnapshot),
            let decoded = try? JSONDecoder().decode(TunnelSnapshot.self, from: data)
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
