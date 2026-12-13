import Foundation
import MysteriumCore
import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let log = AppLog.tunnel
    private var memorySamples = 0
    private let stateQueue = DispatchQueue(label: "com.tfourj.MysteryLight.Tunnel.state")
    private let workQueue = DispatchQueue(label: "com.tfourj.MysteryLight.Tunnel.work")
    /// Samples memory and writes the snapshot file. Separate from the work queue, which a
    /// connect can hold for many seconds.
    private let snapshotQueue = DispatchQueue(label: "com.tfourj.MysteryLight.Tunnel.snapshot")

    private var node: MlcoreNode?
    private var snapshot = TunnelSnapshot()
    private var memoryTimer: DispatchSourceTimer?
    private var proxy: HotspotProxy?

    // Soft Go heap limit, well below the roughly 50 MB the system allows the extension.
    private static let goMemoryLimitMB = 30
    private static let goGCPercent = 50

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        // Options come from the app. On demand starts have none, so fall back to the last target.
        let target = SharedSettings.lastTarget
        let request = MlcoreConnectRequest()
        request.providers = options?[TunnelStartOption.providers] as? String
            ?? target?.providerIDs.joined(separator: ",") ?? ""
        request.country = options?[TunnelStartOption.country] as? String ?? target?.country ?? ""
        request.ipType = options?[TunnelStartOption.ipType] as? String
            ?? (target?.providerIDs.isEmpty == false ? "" : SharedSettings.nodeType)
        request.dnsOption = SharedSettings.dnsOption

        startMemoryTimer()
        update { $0 = TunnelSnapshot(phase: "Starting node") }

        workQueue.async { [self] in
            do {
                let node = try startNode()
                update { $0.phase = "Unlocking identity" }
                let address = try unlockIdentity(node: node)
                request.identityAddress = address
                update {
                    $0.identity = address
                    $0.phase = "Connecting"
                }

                log.info("Connecting, providers: \(request.providers), country: \(request.country), type: \(request.ipType)")
                if let result = node.connect(request), !result.errorCode.isEmpty {
                    throw Self.error("\(result.errorCode): \(result.errorMessage)")
                }

                let status = node.status()
                update {
                    $0.phase = "Connected"
                    $0.providerID = status?.providerID ?? ""
                    $0.country = status?.country ?? ""
                }
                log.info("Connected to \(status?.providerID ?? "") in \(status?.country ?? "")")
                updateProxy()
                completionHandler(nil)
            } catch {
                log.error("Start failed: \(error.localizedDescription)")
                update {
                    $0.phase = "Failed"
                    $0.lastError = error.localizedDescription
                }
                stopNode()
                completionHandler(error)
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        log.info("Stopping tunnel, reason \(reason.rawValue)")
        workQueue.async { [self] in
            proxy?.stop()
            proxy = nil
            stopNode()
            update { $0.phase = "Stopped" }
            // Written before the extension exits, so the app reads the final totals.
            snapshotQueue.sync { writeSnapshot() }
            memoryTimer?.cancel()
            memoryTimer = nil
            completionHandler()
        }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        let command = TunnelCommand(rawValue: String(decoding: messageData, as: UTF8.self)) ?? .snapshot
        switch command {
        case .freeMemory:
            MlcoreFreeMemory()
        case .updateProxy:
            workQueue.async { [self] in
                if node != nil {
                    updateProxy()
                }
            }
        case .snapshot:
            break
        }
        let data = stateQueue.sync { try? JSONEncoder().encode(snapshot) }
        completionHandler?(data)
    }

    // MARK: Node

    private func startNode() throws -> MlcoreNode {
        NodeLogForwarder.install(log)
        MlcoreConfigureMemory(Self.goMemoryLimitMB, Self.goGCPercent)

        let directory = AppGroup.tunnelNodeDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let options = MlcoreNewOptions()
        options?.keystoreDir = AppGroup.keystoreDirectory.path
        var error: NSError?
        guard let node = MlcoreNewNode(directory.path, options, TunnelSettingsBuilder(provider: self), &error) else {
            throw error ?? Self.error("Could not start node")
        }

        node.onStatus(StatusCallback { [weak self] state in
            self?.log.info("Node state: \(state)")
            self?.update { $0.nodeState = state }
        })
        node.onStatistics(StatisticsCallback { [weak self] seconds, received, sent, spent in
            self?.update {
                $0.seconds = seconds
                $0.bytesReceived = received
                $0.bytesSent = sent
                $0.spent = spent
            }
        })

        self.node = node
        return node
    }

    private func unlockIdentity(node: MlcoreNode) throws -> String {
        guard let address = SharedSettings.identityAddress else {
            throw Self.error("No identity. Create or import one in the app first.")
        }
        _ = try node.useIdentity(address, passphrase: try KeychainSecret.keystorePassphrase())
        return address
    }

    private func stopNode() {
        guard let node else { return }
        try? node.disconnect()
        try? node.shutdown()
        self.node = nil
    }

    // MARK: Hotspot proxy

    /// Starts or stops the proxy to match the setting. Runs on the work queue.
    private func updateProxy() {
        let enabled = SharedSettings.hotspotProxy
        if enabled, proxy == nil {
            guard let interface = virtualInterface else {
                log.error("No tunnel interface for the hotspot proxy", category: "proxy")
                return
            }
            let proxy = HotspotProxy(tunnelInterface: interface)
            do {
                try proxy.start()
                self.proxy = proxy
            } catch {
                log.error("Hotspot proxy failed to start: \(error.localizedDescription)", category: "proxy")
            }
        } else if !enabled, let proxy {
            proxy.stop()
            self.proxy = nil
        }
    }

    // MARK: State

    /// Phase and statistics changes are written to the file right away, so the app sees them
    /// as quickly when its messages to the extension go unanswered.
    private func update(_ change: (inout TunnelSnapshot) -> Void) {
        let changed = stateQueue.sync {
            let old = snapshot
            change(&snapshot)
            snapshot.updatedAt = Date()
            return snapshot.phase != old.phase || snapshot.seconds != old.seconds
        }
        if changed {
            snapshotQueue.async { [weak self] in self?.writeSnapshot() }
        }
    }

    private func startMemoryTimer() {
        let timer = DispatchSource.makeTimerSource(queue: snapshotQueue)
        timer.schedule(deadline: .now(), repeating: .seconds(2))
        timer.setEventHandler { [weak self] in
            self?.sampleMemory()
            self?.writeSnapshot()
            self?.logMemory()
        }
        timer.resume()
        memoryTimer = timer
    }

    private func sampleMemory() {
        update { $0.memory = MemoryMonitor.sample(peak: $0.memory.peakFootprint) }
    }

    private func writeSnapshot() {
        let data = stateQueue.sync { try? JSONEncoder().encode(snapshot) }
        try? data?.write(to: AppGroup.tunnelSnapshot, options: .atomic)
    }

    /// Every 15th sample, about every 30 s, so memory shows in the log without flooding it.
    private func logMemory() {
        memorySamples += 1
        guard memorySamples % 15 == 1 else { return }
        let memory = stateQueue.sync { snapshot.memory }
        let footprint = memory.footprint >> 20, peak = memory.peakFootprint >> 20
        log.debug("Memory: footprint \(footprint) MB, peak \(peak) MB, go heap \(memory.goHeapInuse >> 20) MB", category: "memory")
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "MysteryLight", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private final class StatusCallback: NSObject, MlcoreStatusCallbackProtocol {
    private let handler: (String) -> Void

    init(_ handler: @escaping (String) -> Void) {
        self.handler = handler
    }

    func onStatus(_ state: String?) {
        handler(state ?? "")
    }
}

private final class StatisticsCallback: NSObject, MlcoreStatisticsCallbackProtocol {
    private let handler: (Int64, Int64, Int64, Double) -> Void

    init(_ handler: @escaping (Int64, Int64, Int64, Double) -> Void) {
        self.handler = handler
    }

    func onStatistics(_ seconds: Int64, bytesReceived: Int64, bytesSent: Int64, spent: Double) {
        handler(seconds, bytesReceived, bytesSent, spent)
    }
}
