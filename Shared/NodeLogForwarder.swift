import Foundation
import MysteriumCore

/// Sends the Go node's log lines to `AppLog` under the "node" category.
nonisolated final class NodeLogForwarder: NSObject, MlcoreLogCallbackProtocol {
    private let log: AppLog

    private init(_ log: AppLog) {
        self.log = log
    }

    /// Call before creating a node so its startup is logged too.
    static func install(_ log: AppLog) {
        MlcoreSetLogCallback(NodeLogForwarder(log))
    }

    func onLog(_ level: Int, message: String?) {
        guard let message, !message.isEmpty else { return }
        log.log(LogLevel(zerolog: level), message, category: "node")
    }
}
