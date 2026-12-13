import Foundation
import Security

/// A random passphrase that encrypts the node keystore. Both targets list the same single
/// keychain access group, so items land in it by default and the tunnel can unlock the identity
/// without the app, for example on demand.
nonisolated enum KeychainSecret {
    private static let service = "com.tfourj.MysteryLight"
    private static let account = "keystore-passphrase"

    /// Returns the stored passphrase, creating one the first time.
    static func keystorePassphrase() throws -> String {
        if let existing = try read() {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw KeychainError.status(errSecAllocate)
        }
        let passphrase = Data(bytes).base64EncodedString()
        try store(passphrase)
        return passphrase
    }

    static func delete() {
        SecItemDelete(baseQuery() as CFDictionary)
    }

    private static func read() throws -> String? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainError.status(status)
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func store(_ passphrase: String) throws {
        var query = baseQuery()
        query[kSecValueData as String] = Data(passphrase.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.status(status)
        }
    }

    private static func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

nonisolated enum KeychainError: LocalizedError {
    case status(OSStatus)

    var errorDescription: String? {
        switch self {
        case .status(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error"
            return "\(message) (\(status))"
        }
    }
}
