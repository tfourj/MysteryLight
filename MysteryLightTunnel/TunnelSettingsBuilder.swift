import Foundation
import MysteriumCore
import NetworkExtension
import os

/// Collects the tunnel settings the node asks for and applies them on `establish`.
/// The Go side then finds the utun socket itself.
final class TunnelSettingsBuilder: NSObject, MlcoreTunnelSetupProtocol {
    private let logger = Logger(subsystem: "com.tfourj.MysteryLight.Tunnel", category: "settings")
    private weak var provider: NEPacketTunnelProvider?

    private var addresses: [(String, Int)] = []
    private var routes: [(String, Int)] = []
    private var dnsServers: [String] = []
    private var mtu = 1280

    init(provider: NEPacketTunnelProvider) {
        self.provider = provider
    }

    func newTunnel() {
        addresses = []
        routes = []
        dnsServers = []
    }

    func addAddress(_ ip: String?, prefixLen: Int) {
        if let ip { addresses.append((ip, prefixLen)) }
    }

    func addRoute(_ ip: String?, prefixLen: Int) {
        if let ip { routes.append((ip, prefixLen)) }
    }

    func addDNS(_ ip: String?) {
        if let ip { dnsServers.append(ip) }
    }

    func setMTU(_ mtu: Int) {
        self.mtu = mtu
    }

    func establish() throws {
        guard let provider else {
            throw NSError(domain: "MysteryLight", code: 1, userInfo: [NSLocalizedDescriptionKey: "Provider is gone"])
        }

        let settings = makeSettings()
        logger.info("Applying tunnel settings: \(self.addresses.count) addresses, \(self.dnsServers.count) DNS servers")

        let done = DispatchSemaphore(value: 0)
        var applyError: Error?
        provider.setTunnelNetworkSettings(settings) { error in
            applyError = error
            done.signal()
        }
        if done.wait(timeout: .now() + 15) == .timedOut {
            throw NSError(domain: "MysteryLight", code: 2, userInfo: [NSLocalizedDescriptionKey: "Timed out applying tunnel settings"])
        }
        if let applyError {
            throw applyError
        }
    }

    private func makeSettings() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")

        let v4 = addresses.filter { !$0.0.contains(":") }
        let ipv4 = NEIPv4Settings(addresses: v4.map(\.0), subnetMasks: v4.map { Self.subnetMask(prefixLength: $0.1) })
        ipv4.includedRoutes = routes.filter { !$0.0.contains(":") }.map { route in
            route.1 == 0 ? NEIPv4Route.default() : NEIPv4Route(
                destinationAddress: route.0,
                subnetMask: Self.subnetMask(prefixLength: route.1)
            )
        }
        settings.ipv4Settings = ipv4

        if !dnsServers.isEmpty {
            let dns = NEDNSSettings(servers: dnsServers)
            dns.matchDomains = [""]
            settings.dnsSettings = dns
        }

        settings.mtu = NSNumber(value: mtu)
        return settings
    }

    private static func subnetMask(prefixLength: Int) -> String {
        let length = max(0, min(32, prefixLength))
        let mask: UInt32 = length == 0 ? 0 : UInt32.max << (32 - UInt32(length))
        return [24, 16, 8, 0].map { String((mask >> UInt32($0)) & 0xFF) }.joined(separator: ".")
    }
}
