import Foundation
import Security

/// Moves an identity between phones with MysteryLight through a QR code. The code holds the
/// keystore encrypted with a random one-time passphrase, and that passphrase, so whoever scans
/// it can use the identity. The keychain passphrase of this device never leaves it.
nonisolated struct IdentityTransfer: Sendable, Equatable {
    static let version = 1
    private static let marker = "mysterylight"

    var keystore: Data
    var passphrase: String

    /// A random passphrase for one transfer.
    static func newPassphrase() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 18)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw NodeError.message("Could not create a transfer passphrase.")
        }
        return Data(bytes).base64EncodedString()
    }

    /// The QR code text: compact JSON with the keystore inline.
    func code() throws -> String {
        let keystoreObject = try JSONSerialization.jsonObject(with: keystore)
        let payload: [String: Any] = [
            Self.marker: Self.version,
            "keystore": keystoreObject,
            "passphrase": passphrase,
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    /// Reads a scanned code. Nil for any other QR code.
    init?(code: String) {
        guard
            let object = try? JSONSerialization.jsonObject(with: Data(code.utf8)) as? [String: Any],
            object[Self.marker] as? Int == Self.version,
            let keystoreObject = object["keystore"] as? [String: Any],
            let passphrase = object["passphrase"] as? String,
            let keystore = try? JSONSerialization.data(withJSONObject: keystoreObject)
        else { return nil }
        self.keystore = keystore
        self.passphrase = passphrase
    }

    init(keystore: Data, passphrase: String) {
        self.keystore = keystore
        self.passphrase = passphrase
    }
}
