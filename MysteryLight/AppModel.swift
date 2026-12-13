import Foundation
import NetworkExtension
import Observation

/// App state shared by all screens.
@Observable
final class AppModel {
    enum Phase: Equatable {
        case loading
        case onboarding
        case ready
        case failed(String)
    }

    private(set) var phase = Phase.loading
    private(set) var identity: IdentityInfo? {
        didSet {
            // Cached so Home and Wallet show it at launch before the node is up.
            if let identity, identity != oldValue {
                LocalStore.save(identity, to: Files.identity)
            }
        }
    }
    private(set) var balance: Double?
    /// True while the balance is being fetched; the last known balance stays shown meanwhile.
    private(set) var balanceRefreshing = false
    private(set) var proposals: [Proposal] = []
    private(set) var proposalsLoading = false
    private(set) var proposalsError: String?
    /// Current public IP: the node's while connected.
    private(set) var publicLocation: PublicLocation?
    /// Last public IP seen while disconnected, kept so a relaunch mid-session still shows it.
    private(set) var originalLocation: PublicLocation?
    private(set) var target: ConnectTarget
    private(set) var recentTargets: [ConnectTarget]
    private(set) var savedProviders: Set<String>
    private(set) var sessions: [SessionRecord]
    /// Paid top-ups of all identities, newest first.
    private(set) var topUps: [TopUpRecord]
    /// Addresses of all identities on this device, loaded by the identities screen.
    private(set) var identities: [String] = []
    var connectError: String?
    /// Why this build cannot run the VPN, empty when it can.
    private(set) var signingProblems: [SigningProblem] = []

    var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            LocalStore.save(preferences, to: Files.preferences)
            SharedSettings.dnsOption = preferences.dns.rawValue
            SharedSettings.nodeType = preferences.nodeType.rawValue
            SharedSettings.hotspotProxy = preferences.hotspotProxy
            if preferences.hotspotProxy != oldValue.hotspotProxy {
                Task { await tunnel.updateProxy() }
            }
            if preferences.affectsConfiguration(comparedTo: oldValue) {
                Task { await tunnel.apply(preferences) }
            }
        }
    }

    let tunnel = TunnelController()
    private let node = NodeService()
    private var bootstrapTask: Task<Void, Never>?
    private var checkTask: Task<Void, Never>?
    /// Nodes that connected but passed no traffic, with when. Automatic picks skip them for an hour.
    private var deadProviders: [String: Date] = [:]
    /// Nodes tried in a row after dead ones, reset by a connect the user starts.
    private var autoSwitches = 0
    private let log = AppLog.app

    private enum Files {
        static let identity = "identity.json"
        static let originalLocation = "original-location.json"
        static let proposals = "proposals.json"
        static let preferences = "preferences.json"
        static let recents = "recent-targets.json"
        static let saved = "saved-providers.json"
        static let sessions = "sessions.json"
        static let balance = "balance.json"
        static let topUps = "topups.json"
    }

    /// Last balance of each identity, shown at launch and after a switch until a new one is fetched.
    private var cachedBalances: [String: Double]

    init() {
        target = SharedSettings.lastTarget ?? ConnectTarget(country: "")
        preferences = LocalStore.load(Preferences.self, from: Files.preferences) ?? Preferences()
        recentTargets = LocalStore.load([ConnectTarget].self, from: Files.recents) ?? []
        savedProviders = LocalStore.load(Set<String>.self, from: Files.saved) ?? []
        sessions = LocalStore.load([SessionRecord].self, from: Files.sessions) ?? []
        originalLocation = LocalStore.load(PublicLocation.self, from: Files.originalLocation)
        cachedBalances = LocalStore.load([String: Double].self, from: Files.balance) ?? [:]
        topUps = LocalStore.load([TopUpRecord].self, from: Files.topUps) ?? []

        tunnel.onSessionEnded = { [weak self] snapshot in
            self?.recordSession(snapshot)
        }
        tunnel.onStatusChange = { [weak self] status in
            self?.statusChanged(status)
        }
    }

    // MARK: Startup and identity

    /// Starts the app once. Safe to call again: SwiftUI reruns `.task` when the scene reconnects,
    /// and after a failed start a new call retries.
    func bootstrap() async {
        if bootstrapTask == nil {
            bootstrapTask = Task { await runBootstrap() }
        }
        await bootstrapTask?.value
    }

    private func runBootstrap() async {
        signingProblems = await Task.detached(priority: .userInitiated) { SigningCheck.run() }.value
        for problem in signingProblems {
            log.error("Signing: \(problem.title)")
        }
        await tunnel.load()
        Task { await refreshPublicLocation() }
        Task { await loadCachedProposals() }

        // Home only needs the tunnel status, so with an identity it shows right away and node
        // data fills in once the node is up.
        let address = SharedSettings.identityAddress
        if let address {
            let cached = LocalStore.load(IdentityInfo.self, from: Files.identity)
            identity = cached?.address == address ? cached : nil
            balance = cachedBalances[address]
            // The wallet spinner shows from launch: a fresh balance needs the node, which takes a while to start.
            balanceRefreshing = true
            phase = .ready
        }

        do {
            try await node.start()
        } catch {
            log.error("Node start failed: \(error.localizedDescription)")
            bootstrapTask = nil
            balanceRefreshing = false
            if address == nil {
                phase = .failed(error.localizedDescription)
            }
            return
        }

        guard let address else {
            phase = .onboarding
            return
        }
        do {
            identity = try await node.identity(address)
        } catch where error.localizedDescription.contains("identity not found") {
            SharedSettings.identityAddress = nil
            identity = nil
            balanceRefreshing = false
            phase = .onboarding
            return
        } catch {
            log.error("Identity lookup failed: \(error.localizedDescription)")
        }
        await refreshAll()
    }

    func createIdentity() async throws {
        await useIdentity(try await node.createIdentity())
        await finishOnboarding()
    }

    /// Imports and selects the identity. Onboarding shows a preview, then calls `finishOnboarding`.
    func importKeystore(_ data: Data, passphrase: String) async throws {
        await useIdentity(try await node.importKeystore(data, passphrase: passphrase))
    }

    func importPrivateKey(_ key: String) async throws {
        await useIdentity(try await node.importPrivateKey(key))
    }

    func finishOnboarding() async {
        phase = .ready
        await loadProposals()
    }

    func exportKeystore(passphrase: String) async throws -> URL {
        guard let identity else { throw NodeError.message("No identity") }
        let data = try await node.exportKeystore(identity.address, passphrase: passphrase)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(identity.address).json")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// QR code text that moves the current identity to another phone with MysteryLight.
    func transferCode() async throws -> String {
        guard let identity else { throw NodeError.message("No identity") }
        let passphrase = try IdentityTransfer.newPassphrase()
        let keystore = try await node.exportKeystore(identity.address, passphrase: passphrase)
        return try IdentityTransfer(keystore: keystore, passphrase: passphrase).code()
    }

    /// Imports and selects an identity scanned from another phone.
    func importTransfer(_ transfer: IdentityTransfer) async throws {
        try await importKeystore(transfer.keystore, passphrase: transfer.passphrase)
    }

    func registrationFee() async throws -> Double {
        try await node.registrationFee()
    }

    func register() async throws {
        guard let identity else { return }
        try await node.register(identity.address)
        self.identity = try await node.identity(identity.address)
    }

    func topUpGateways() async throws -> [TopUpGateway] {
        try await node.topUpGateways()
    }

    /// Creates a top-up order. Taxes follow the country of the original IP, not the VPN's.
    func createTopUp(method: TopUpMethod, amountUSD: Double, payCurrency: String = "USD") async throws -> TopUpOrder {
        guard let identity else { throw NodeError.message("No identity") }
        do {
            let country = originalLocation?.country ?? ""
            return try await node.createTopUp(
                identity.address,
                method: method,
                amountUSD: amountUSD,
                payCurrency: payCurrency,
                country: country
            )
        } catch {
            throw NodeError.from(error)
        }
    }

    func topUp(id: String) async throws -> TopUpOrder {
        guard let identity else { throw NodeError.message("No identity") }
        let order = try await node.topUp(identity.address, id: id)
        recordTopUps([order], identity: identity.address)
        return order
    }

    /// Adds the identity's paid orders to the history. Keeps what is there when the fetch fails.
    func loadTopUps() async {
        guard let identity, let orders = try? await node.topUps(identity.address) else { return }
        recordTopUps(orders, identity: identity.address)
    }

    /// Sessions and paid top-ups of the current identity, newest first. Top-ups without a date go last.
    var walletEntries: [WalletEntry] {
        let entries = identitySessions.map(WalletEntry.session)
            + topUps.filter { $0.identity == identity?.address }.map(WalletEntry.topUp)
        return entries.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    private func recordTopUps(_ orders: [TopUpOrder], identity address: String) {
        var records = topUps
        for order in orders where order.isPaid {
            let date = order.createdDate
            if let index = records.firstIndex(where: { $0.id == order.id }) {
                // The payment service's date wins over when the app saw the order paid.
                if let date { records[index].date = date }
                continue
            }
            // An order seen paid while the app watches it has just been paid.
            let seenNow = orders.count == 1 ? Date() : nil
            records.append(TopUpRecord(
                id: order.id,
                identity: address,
                gateway: order.gateway,
                myst: Double(order.receiveMYST) ?? 0,
                date: date ?? seenNow
            ))
        }
        records.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        guard records != topUps else { return }
        topUps = records
        LocalStore.save(topUps, to: Files.topUps)
    }

    /// Removes identities, node data and history. The app starts over at onboarding.
    func resetAll() async {
        await tunnel.disconnect()
        let fm = FileManager.default
        for url in [AppGroup.keystoreDirectory, AppGroup.tunnelNodeDirectory] {
            try? fm.removeItem(at: url)
        }
        try? fm.removeItem(at: URL.applicationSupportDirectory)
        KeychainSecret.delete()
        SharedSettings.identityAddress = nil
        SharedSettings.lastTarget = nil
        exit(0)
    }

    /// Makes the identity current. A connection paid by another identity is ended first.
    private func useIdentity(_ info: IdentityInfo) async {
        if let current = identity?.address, current != info.address, tunnel.isActive {
            await tunnel.disconnect()
        }
        SharedSettings.identityAddress = info.address
        identity = info
        balance = cachedBalances[info.address]
        await refreshBalance()
        await loadIdentities()
    }

    // MARK: Identities

    func loadIdentities() async {
        // Keystore order, so rows stay in place when switching.
        guard let list = try? await node.identities() else { return }
        identities = list
    }

    /// Adds a new identity and switches to it.
    func addIdentity() async throws {
        await useIdentity(try await node.createNewIdentity())
    }

    func switchIdentity(to address: String) async throws {
        guard address != identity?.address else { return }
        await useIdentity(try await node.identity(address))
    }

    /// Deletes another identity from this device. The current one cannot be removed.
    func removeIdentity(_ address: String) async throws {
        guard address != identity?.address else { return }
        try await node.removeIdentity(address)
        identities.removeAll { $0 == address }
        cachedBalances[address] = nil
        LocalStore.save(cachedBalances, to: Files.balance)
    }

    /// Sessions of the current identity, and older ones recorded before identities could be switched.
    var identitySessions: [SessionRecord] {
        sessions.filter { $0.identity == nil || $0.identity == identity?.address }
    }

    /// Last known balance of any identity on this device.
    func cachedBalance(of address: String) -> Double? {
        cachedBalances[address]
    }

    // MARK: Data

    func refreshAll() async {
        async let proposals: Void = loadProposals()
        async let balance: Void = refreshBalance()
        _ = await (proposals, balance)
    }

    /// Fills the list from disk, so Home and Locations have nodes while the node starts.
    private func loadCachedProposals() async {
        guard proposals.isEmpty else { return }
        let cached = await Task.detached(priority: .userInitiated) {
            LocalStore.load([Proposal].self, from: Files.proposals)
        }.value
        if let cached, proposals.isEmpty {
            proposals = cached
        }
    }

    /// Shows the cached list first, so Locations is filled even while a slow fetch runs.
    func loadProposals() async {
        await loadCachedProposals()
        proposalsLoading = true
        defer { proposalsLoading = false }
        do {
            let fresh = try await node.proposals()
            proposals = fresh
            proposalsError = nil
            Task.detached(priority: .utility) {
                LocalStore.save(fresh, to: Files.proposals)
            }
        } catch {
            proposalsError = error.localizedDescription
        }
    }

    /// Keeps the shown balance when the fetch fails, so a slow network never blanks it.
    func refreshBalance() async {
        guard let identity else { return }
        balanceRefreshing = true
        defer { balanceRefreshing = false }
        if let value = try? await node.balance(identity.address, refresh: true) {
            balance = value
            cachedBalances[identity.address] = value
            LocalStore.save(cachedBalances, to: Files.balance)
        }
        if let updated = try? await node.identity(identity.address) {
            self.identity = updated
        }
    }

    func refreshPublicLocation() async {
        // A lookup that starts outside the tunnel sees the original IP, even if it connects meanwhile.
        let outsideTunnel = !tunnel.isActive
        guard let location = try? await PublicIPService.fetch() else {
            publicLocation = nil
            return
        }
        if outsideTunnel {
            originalLocation = location
            LocalStore.save(location, to: Files.originalLocation)
        }
        // Skip a stale answer: one from outside the tunnel that lands after it connected.
        if outsideTunnel == !tunnel.isActive {
            publicLocation = location
        }
    }

    // MARK: Nodes

    /// Nodes of the chosen type within the price limits.
    var matchingProposals: [Proposal] {
        proposals.filter { p in
            if !preferences.nodeType.matches(p.ipType) { return false }
            if let max = preferences.maxPricePerGiB, p.pricePerGiB > max { return false }
            if let max = preferences.maxPricePerHour, p.pricePerHour > max { return false }
            return true
        }
    }

    func proposals(in country: String) -> [Proposal] {
        matchingProposals.filter { country.isEmpty || $0.country == country }
    }

    func proposal(_ providerID: String) -> Proposal? {
        proposals.first { $0.providerId == providerID }
    }

    /// IP type of the node the tunnel is connected to. Nil until the tunnel reports the node,
    /// "Unknown" when the node is not in the list.
    var connectedIPType: String? {
        let providerID = tunnel.snapshot.providerID
        guard !providerID.isEmpty else { return nil }
        return proposal(providerID)?.ipTypeLabel ?? "Unknown"
    }

    func isSaved(_ providerID: String) -> Bool {
        savedProviders.contains(providerID)
    }

    func toggleSaved(_ providerID: String) {
        if savedProviders.contains(providerID) {
            savedProviders.remove(providerID)
        } else {
            savedProviders.insert(providerID)
        }
        LocalStore.save(savedProviders, to: Files.saved)
    }

    func select(_ newTarget: ConnectTarget) {
        target = newTarget
        SharedSettings.lastTarget = newTarget
    }

    // MARK: Connection

    func connect() async {
        autoSwitches = 0
        await startConnection()
    }

    private func startConnection() async {
        checkTask?.cancel()
        connectError = nil
        // Without a node list yet, an empty list lets the tunnel's node pick by country itself.
        let candidates = candidateProviders(for: target)
        if candidates.isEmpty, !proposals.isEmpty {
            connectError = "No matching nodes in \(CountryName.name(for: target.country)). Check node type and price limits."
            return
        }
        remember(target)
        let type = preferences.nodeType.label.lowercased()
        log.info("Connect to \(CountryName.name(for: target.country)), \(candidates.count) candidates, \(type) nodes")
        // The system ignores a start while a tunnel is up, so switching stops the old one first.
        if tunnel.status != .disconnected, tunnel.status != .invalid {
            await tunnel.disconnectAndWait()
        }
        await tunnel.connect(to: target, providers: candidates, preferences: preferences)
        if !tunnel.errorMessage.isEmpty {
            connectError = tunnel.errorMessage
        }
    }

    func disconnect() async {
        await tunnel.disconnect()
    }

    /// A chosen node, or the best ten by quality so the node can fall back if one fails.
    private func candidateProviders(for target: ConnectTarget) -> [String] {
        if !target.providerIDs.isEmpty {
            return target.providerIDs
        }
        let nodes = proposals(in: target.country)
        let alive = nodes.filter { !isDead($0.providerId) }
        return (alive.isEmpty ? nodes : alive)
            .sorted { $0.quality > $1.quality }
            .prefix(10)
            .map(\.providerId)
    }

    private func isDead(_ providerID: String) -> Bool {
        guard let date = deadProviders[providerID] else { return false }
        return date.timeIntervalSinceNow > -3600
    }

    /// Some nodes finish the handshake but forward nothing. Loads the public IP through the
    /// tunnel, and if that fails moves to another node, or stops when the user picked this one.
    private func checkConnection() async {
        try? await Task.sleep(for: .seconds(1.5))
        let location = try? await PublicIPService.fetch(attempts: 3, timeout: 8)
        guard !Task.isCancelled, tunnel.status == .connected else { return }
        if let location {
            publicLocation = location
            return
        }

        let provider = tunnel.snapshot.providerID
        log.warning("Node \(provider) passed no traffic")
        if !provider.isEmpty {
            deadProviders[provider] = .now
        }
        if !target.providerIDs.isEmpty || autoSwitches >= 2 {
            await tunnel.disconnect()
            connectError = "Connected, but the node passed no traffic. Try another node."
            return
        }
        autoSwitches += 1
        log.info("Trying another node")
        // Outside this task: the switch cancels it, which would cut the wait for the old tunnel short.
        Task { await startConnection() }
    }

    private func remember(_ target: ConnectTarget) {
        recentTargets.removeAll { $0 == target }
        recentTargets.insert(target, at: 0)
        recentTargets = Array(recentTargets.prefix(6))
        LocalStore.save(recentTargets, to: Files.recents)
    }

    private func statusChanged(_ status: NEVPNStatus) {
        guard status == .connected || status == .disconnected else { return }
        if status == .connected {
            connectError = nil
            publicLocation = nil
        } else {
            publicLocation = originalLocation
        }
        if status == .disconnected, tunnel.snapshot.phase == "Failed" {
            connectError = Self.readable(tunnel.snapshot.lastError)
            log.error("Connection failed: \(tunnel.snapshot.lastError)")
        }
        checkTask?.cancel()
        if status == .connected {
            checkTask = Task { await checkConnection() }
            return
        }
        Task {
            // Give routes a moment to settle before asking for the public IP.
            try? await Task.sleep(for: .seconds(1.5))
            await refreshPublicLocation()
            await refreshBalance()
        }
    }

    private func recordSession(_ snapshot: TunnelSnapshot) {
        let record = SessionRecord(
            country: snapshot.country,
            providerID: snapshot.providerID,
            endedAt: snapshot.updatedAt,
            seconds: snapshot.seconds,
            bytesReceived: snapshot.bytesReceived,
            bytesSent: snapshot.bytesSent,
            spent: snapshot.spent,
            identity: snapshot.identity.isEmpty ? identity?.address : snapshot.identity
        )
        sessions.insert(record, at: 0)
        sessions = Array(sessions.prefix(50))
        LocalStore.save(sessions, to: Files.sessions)
    }

    private static func readable(_ error: String) -> String {
        if error.contains("InsufficientBalance") {
            return "Not enough MYST to start a session. Top up in Wallet."
        }
        return error.isEmpty ? "Could not connect." : error
    }
}
