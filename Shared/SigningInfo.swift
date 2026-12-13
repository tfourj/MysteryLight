import Foundation

/// Entitlements a binary was signed with, read from its code signature. Signing tools can drop
/// or rename them, for example a free Apple account cannot sign the Network Extension
/// entitlement, so the app reads what it actually got instead of assuming the project's values.
nonisolated struct SigningInfo: Sendable {
    /// False when the binary has no entitlements in its signature, as in an unsigned build.
    var isSigned = false
    var appGroups: [String] = []
    var networkExtension: [String] = []
    var keychainGroups: [String] = []

    var canRunPacketTunnel: Bool {
        networkExtension.contains { $0.hasPrefix("packet-tunnel-provider") }
    }

    /// The process's own binary.
    static let current = SigningInfo(executable: Bundle.main.executableURL)

    init(executable: URL?) {
        guard let executable, let entitlements = Self.entitlements(of: executable) else { return }
        isSigned = true
        appGroups = entitlements["com.apple.security.application-groups"] as? [String] ?? []
        networkExtension = entitlements["com.apple.developer.networking.networkextension"] as? [String] ?? []
        keychainGroups = entitlements["keychain-access-groups"] as? [String] ?? []
    }

    // MARK: Mach-O

    private static let fatMagic: UInt32 = 0xCAFE_BABE
    private static let machO64Magic: UInt32 = 0xFEED_FACF
    private static let arm64CPUType: UInt32 = 0x0100_000C
    private static let codeSignatureCommand: UInt32 = 0x1D
    private static let superBlobMagic: UInt32 = 0xFADE_0CC0
    private static let entitlementsBlobMagic: UInt32 = 0xFADE_7171

    /// Reads only the headers and the signature, not the whole binary.
    private static func entitlements(of url: URL) -> [String: Any]? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }

        var sliceOffset: UInt64 = 0
        guard let magic = read(file, at: 0, count: 4)?.uint32(at: 0, bigEndian: true) else { return nil }
        if magic == fatMagic {
            guard
                let count = read(file, at: 4, count: 4)?.uint32(at: 0, bigEndian: true),
                let archs = read(file, at: 8, count: Int(count) * 20)
            else { return nil }
            let arm64 = (0..<Int(count)).first { archs.uint32(at: $0 * 20, bigEndian: true) == arm64CPUType }
            guard let arm64 else { return nil }
            sliceOffset = UInt64(archs.uint32(at: arm64 * 20 + 8, bigEndian: true))
        }

        guard
            let header = read(file, at: sliceOffset, count: 32),
            header.uint32(at: 0, bigEndian: false) == machO64Magic
        else { return nil }
        let commandCount = Int(header.uint32(at: 16, bigEndian: false))
        let commandsSize = Int(header.uint32(at: 20, bigEndian: false))
        guard let commands = read(file, at: sliceOffset + 32, count: commandsSize) else { return nil }

        var offset = 0
        for _ in 0..<commandCount where offset + 8 <= commands.count {
            let command = commands.uint32(at: offset, bigEndian: false)
            let size = Int(commands.uint32(at: offset + 4, bigEndian: false))
            if command == codeSignatureCommand, offset + 16 <= commands.count {
                let dataOffset = UInt64(commands.uint32(at: offset + 8, bigEndian: false))
                let dataSize = Int(commands.uint32(at: offset + 12, bigEndian: false))
                guard let signature = read(file, at: sliceOffset + dataOffset, count: dataSize) else { return nil }
                return entitlements(inSignature: signature)
            }
            guard size > 0 else { break }
            offset += size
        }
        return nil
    }

    private static func entitlements(inSignature data: Data) -> [String: Any]? {
        guard data.count >= 12, data.uint32(at: 0, bigEndian: true) == superBlobMagic else { return nil }
        let count = Int(data.uint32(at: 8, bigEndian: true))
        for index in 0..<count {
            let entry = 12 + index * 8
            guard entry + 8 <= data.count else { break }
            let blob = Int(data.uint32(at: entry + 4, bigEndian: true))
            guard blob + 8 <= data.count, data.uint32(at: blob, bigEndian: true) == entitlementsBlobMagic else {
                continue
            }
            let length = Int(data.uint32(at: blob + 4, bigEndian: true))
            guard length > 8, blob + length <= data.count else { return nil }
            let xml = data.subdata(in: data.startIndex + blob + 8..<data.startIndex + blob + length)
            return try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any]
        }
        return nil
    }

    private static func read(_ file: FileHandle, at offset: UInt64, count: Int) -> Data? {
        guard count > 0, (try? file.seek(toOffset: offset)) != nil else { return nil }
        guard let data = try? file.read(upToCount: count), data.count == count else { return nil }
        return data
    }
}

private extension Data {
    nonisolated func uint32(at offset: Int, bigEndian: Bool) -> UInt32 {
        let bytes = self[startIndex + offset..<startIndex + offset + 4]
        let value = bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return bigEndian ? value : value.byteSwapped
    }
}
