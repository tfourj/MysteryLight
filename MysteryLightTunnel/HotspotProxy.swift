import Foundation
import Network

/// SOCKS5 and HTTP proxy on one port for devices on the Personal Hotspot. iOS does not send
/// hotspot traffic through a VPN, so those devices set the phone as their proxy, and the proxy
/// opens its connections through the tunnel. TCP only.
final class HotspotProxy {
    static let port = HotspotProxyEndpoint.port
    private static let maxSessions = 64

    private let tunnelInterface: NWInterface
    private let queue = DispatchQueue(label: "com.tfourj.MysteryLight.Tunnel.proxy")
    private let log = AppLog.tunnel
    private var listener: NWListener?
    private var sessions: [ObjectIdentifier: ProxySession] = [:]

    init(tunnelInterface: NWInterface) {
        self.tunnelInterface = tunnelInterface
    }

    func start() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: Self.port)!)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.log.info("Hotspot proxy listening on port \(Self.port)", category: "proxy")
            case .failed(let error):
                self?.log.error("Hotspot proxy stopped: \(error.localizedDescription)", category: "proxy")
            default:
                break
            }
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    func stop() {
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            for session in sessions.values {
                session.close()
            }
            sessions = [:]
            log.info("Hotspot proxy stopped", category: "proxy")
        }
    }

    private func accept(_ client: NWConnection) {
        guard Self.isHotspotDevice(client.endpoint), sessions.count < Self.maxSessions else {
            client.cancel()
            return
        }
        let session = ProxySession(client: client, tunnelInterface: tunnelInterface, queue: queue)
        let id = ObjectIdentifier(session)
        sessions[id] = session
        session.onClose = { [weak self] in
            self?.sessions[id] = nil
        }
        session.start()
    }

    /// iOS gives hotspot devices addresses in 172.20.10.0/28. Anything else, such as a device on
    /// the same Wi-Fi as the phone, is refused so the proxy is not open to that network.
    private static func isHotspotDevice(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        let address: IPv4Address?
        switch host {
        case .ipv4(let v4): address = v4
        case .ipv6(let v6): address = v6.asIPv4
        default: address = nil
        }
        guard let bytes = address.map({ [UInt8]($0.rawValue) }), bytes.count == 4 else { return false }
        return bytes[0] == 172 && bytes[1] == 20 && bytes[2] == 10 && bytes[3] < 16
    }
}

/// One client connection: reads a SOCKS5 or HTTP request, connects through the tunnel, then
/// relays both ways. All callbacks run on the proxy queue.
private final class ProxySession {
    var onClose: (() -> Void)?

    private static let maxHeader = 16 * 1024
    private static let chunk = 32 * 1024

    private let client: NWConnection
    private let tunnelInterface: NWInterface
    private let queue: DispatchQueue
    private var remote: NWConnection?
    private var buffer: [UInt8] = []
    private var finishedDirections = 0
    private var closed = false

    init(client: NWConnection, tunnelInterface: NWInterface, queue: DispatchQueue) {
        self.client = client
        self.tunnelInterface = tunnelInterface
        self.queue = queue
    }

    func start() {
        client.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        client.start(queue: queue)
        fill(atLeast: 1) { [self] in
            if buffer[0] == 5 {
                socksGreeting()
            } else {
                httpRequest()
            }
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        client.cancel()
        remote?.cancel()
        onClose?()
    }

    // MARK: SOCKS5

    private func socksGreeting() {
        fill(atLeast: 2) { [self] in
            let count = Int(buffer[1])
            fill(atLeast: 2 + count) { [self] in
                let methods = buffer[2..<2 + count]
                consume(2 + count)
                // Only "no authentication": the proxy accepts hotspot devices alone.
                guard methods.contains(0) else {
                    send([5, 0xFF], thenClose: true)
                    return
                }
                send([5, 0])
                socksRequest()
            }
        }
    }

    private func socksRequest() {
        fill(atLeast: 5) { [self] in
            let command = buffer[1]
            let addressLength: Int
            switch buffer[3] {
            case 1: addressLength = 4
            case 3: addressLength = 1 + Int(buffer[4])
            case 4: addressLength = 16
            default:
                socksReply(8)
                return
            }
            fill(atLeast: 4 + addressLength + 2) { [self] in
                let addressBytes = Array(buffer[4..<4 + addressLength])
                let portBytes = buffer[4 + addressLength..<4 + addressLength + 2]
                let type = buffer[3]
                consume(4 + addressLength + 2)

                guard command == 1 else {
                    socksReply(7)
                    return
                }
                let portValue = UInt16(portBytes.first!) << 8 | UInt16(portBytes.last!)
                guard
                    let host = Self.host(type: type, bytes: addressBytes),
                    let port = NWEndpoint.Port(rawValue: portValue), portValue != 0
                else {
                    socksReply(1)
                    return
                }
                connect(host, port) { [self] ok in
                    if ok {
                        socksReply(0)
                        relayAll()
                    } else {
                        socksReply(5)
                    }
                }
            }
        }
    }

    private func socksReply(_ code: UInt8) {
        send([5, code, 0, 1, 0, 0, 0, 0, 0, 0], thenClose: code != 0)
    }

    private static func host(type: UInt8, bytes: [UInt8]) -> NWEndpoint.Host? {
        switch type {
        case 1:
            return IPv4Address(Data(bytes)).map { .ipv4($0) }
        case 4:
            return IPv6Address(Data(bytes)).map { .ipv6($0) }
        default:
            let name = String(decoding: bytes.dropFirst(), as: UTF8.self)
            return name.isEmpty ? nil : NWEndpoint.Host(name)
        }
    }

    // MARK: HTTP

    private func httpRequest() {
        guard let end = headerEnd() else {
            guard buffer.count < Self.maxHeader else {
                httpError("400 Bad Request")
                return
            }
            fill(atLeast: buffer.count + 1) { [self] in httpRequest() }
            return
        }

        let header = String(decoding: buffer[..<end], as: UTF8.self)
        let rest = Array(buffer[end...])
        buffer = []
        let lines = header.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count == 3 else {
            httpError("400 Bad Request")
            return
        }

        if parts[0].uppercased() == "CONNECT" {
            guard let (host, port) = Self.hostPort(parts[1], defaultPort: 443) else {
                httpError("400 Bad Request")
                return
            }
            connect(host, port) { [self] ok in
                guard ok else {
                    httpError("502 Bad Gateway")
                    return
                }
                send(Array("HTTP/1.1 200 Connection Established\r\n\r\n".utf8))
                forward(rest)
            }
            return
        }

        // A plain HTTP request names the full URL. The server gets the path only.
        guard
            let url = URLComponents(string: parts[1]), url.scheme?.lowercased() == "http",
            let hostName = url.host, !hostName.isEmpty,
            let port = NWEndpoint.Port(rawValue: UInt16(url.port ?? 80))
        else {
            httpError("400 Bad Request")
            return
        }
        var path = url.percentEncodedPath.isEmpty ? "/" : url.percentEncodedPath
        if let query = url.percentEncodedQuery {
            path += "?" + query
        }
        let headers = lines.dropFirst().filter { !$0.lowercased().hasPrefix("proxy-") }
        let rewritten = (["\(parts[0]) \(path) \(parts[2])"] + headers).joined(separator: "\r\n")
        connect(NWEndpoint.Host(hostName), port) { [self] ok in
            guard ok else {
                httpError("502 Bad Gateway")
                return
            }
            forward(Array(rewritten.utf8) + rest)
        }
    }

    /// Index just past the blank line that ends the header.
    private func headerEnd() -> Int? {
        guard buffer.count >= 4 else { return nil }
        for i in 0...(buffer.count - 4)
        where buffer[i] == 13 && buffer[i + 1] == 10 && buffer[i + 2] == 13 && buffer[i + 3] == 10 {
            return i + 4
        }
        return nil
    }

    private func httpError(_ status: String) {
        send(Array("HTTP/1.1 \(status)\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".utf8), thenClose: true)
    }

    /// Splits `host:port` or `[ipv6]:port`.
    private static func hostPort(_ value: String, defaultPort: UInt16) -> (NWEndpoint.Host, NWEndpoint.Port)? {
        var host = value
        var port = defaultPort
        if let colon = value.lastIndex(of: ":"), !value.hasSuffix("]") {
            guard let parsed = UInt16(value[value.index(after: colon)...]) else { return nil }
            host = String(value[..<colon])
            port = parsed
        }
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !host.isEmpty, port != 0, let endpointPort = NWEndpoint.Port(rawValue: port) else { return nil }
        return (NWEndpoint.Host(host), endpointPort)
    }

    // MARK: Relay

    private func connect(_ host: NWEndpoint.Host, _ port: NWEndpoint.Port, _ done: @escaping (Bool) -> Void) {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 15
        let parameters = NWParameters(tls: nil, tcp: tcp)
        // Required so the connection goes through the tunnel: the extension's own traffic skips it.
        parameters.requiredInterface = tunnelInterface

        let remote = NWConnection(host: host, port: port, using: parameters)
        self.remote = remote
        var reported = false
        remote.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready where !reported:
                reported = true
                done(true)
            case .waiting where !reported, .failed where !reported:
                reported = true
                done(false)
            case .failed, .cancelled:
                close()
            default:
                break
            }
        }
        remote.start(queue: queue)
    }

    /// Sends bytes already read from the client, then relays both ways.
    private func forward(_ bytes: [UInt8]) {
        guard let remote else { return }
        if bytes.isEmpty {
            relayAll()
            return
        }
        remote.send(content: Data(bytes), completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil {
                close()
            } else {
                relayAll()
            }
        })
    }

    private func relayAll() {
        guard let remote else { return }
        if !buffer.isEmpty {
            let pending = buffer
            buffer = []
            forward(pending)
            return
        }
        relay(from: client, to: remote)
        relay(from: remote, to: client)
    }

    /// Waits for each send before reading more, so a slow side holds back the fast one.
    private func relay(from source: NWConnection, to destination: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: Self.chunk) { [weak self] data, _, isComplete, error in
            guard let self, !closed else { return }
            if let data, !data.isEmpty {
                destination.send(content: data, completion: .contentProcessed { [weak self] error in
                    guard let self else { return }
                    if error != nil {
                        close()
                    } else if isComplete {
                        finish(destination)
                    } else {
                        relay(from: source, to: destination)
                    }
                })
            } else if isComplete {
                finish(destination)
            } else if error != nil {
                close()
            } else {
                relay(from: source, to: destination)
            }
        }
    }

    /// Passes on a half close. The session ends when both sides are done.
    private func finish(_ destination: NWConnection) {
        destination.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
        finishedDirections += 1
        if finishedDirections == 2 {
            close()
        }
    }

    // MARK: Client IO

    private func fill(atLeast count: Int, _ next: @escaping () -> Void) {
        if buffer.count >= count {
            next()
            return
        }
        client.receive(minimumIncompleteLength: 1, maximumLength: Self.maxHeader) { [weak self] data, _, _, error in
            guard let self, !closed else { return }
            guard let data, !data.isEmpty, error == nil, buffer.count + data.count <= Self.maxHeader * 2 else {
                close()
                return
            }
            buffer.append(contentsOf: data)
            fill(atLeast: count, next)
        }
    }

    private func consume(_ count: Int) {
        buffer.removeFirst(count)
    }

    private func send(_ bytes: [UInt8], thenClose: Bool = false) {
        client.send(content: Data(bytes), completion: .contentProcessed { [weak self] _ in
            if thenClose {
                self?.close()
            }
        })
    }
}
