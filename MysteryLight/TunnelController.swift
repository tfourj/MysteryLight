import Foundation
import NetworkExtension
import Observation

/// Owns the VPN configuration and talks to the packet tunnel extension.
@Observable
final class TunnelController {
    private(set) var status: NEVPNStatus = .invalid
    private(set) var snapshot = TunnelSnapshot()
    private(set) var errorMessage = ""

    var isActive: Bool {
        [.connected, .connecting, .reasserting].contains(status)
    }

    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?
    private var pollTask: Task<Void, Never>?

    func load() async {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            manager = managers.first
            if let manager {
                observe(manager)
                status = manager.connection.status
                startPolling()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func connect(passphrase: String, providers: String, country: String) async {
        errorMessage = ""
        do {
            let manager = try await preparedManager()
            let options: [String: NSObject] = [
                TunnelStartOption.identityPassphrase: passphrase as NSString,
                TunnelStartOption.providers: providers as NSString,
                TunnelStartOption.country: country.uppercased() as NSString,
                TunnelStartOption.dns: "auto" as NSString,
            ]
            try manager.connection.startVPNTunnel(options: options)
            startPolling()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func disconnect() {
        manager?.connection.stopVPNTunnel()
    }

    func freeMemory() async {
        await send(.freeMemory)
    }

    private func preparedManager() async throws -> NETunnelProviderManager {
        let manager = manager ?? NETunnelProviderManager()

        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = AppGroup.tunnelBundleIdentifier
        proto.serverAddress = "Mysterium network"
        manager.protocolConfiguration = proto
        manager.localizedDescription = "MysteryLight"
        manager.isEnabled = true

        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()

        if self.manager == nil {
            self.manager = manager
            observe(manager)
        }
        return manager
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
                self?.status = manager.connection.status
            }
        }
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.send(.snapshot)
                try? await Task.sleep(for: .seconds(2))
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

    /// After the extension exits, its last snapshot still holds the error and peak memory.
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
