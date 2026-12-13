import SwiftUI

/// Colors from the design: near-black ground, gray surfaces, one accent for the connected state.
extension Color {
    static let ground = Color(hex: 0x0C0C0E)
    static let sheet = Color(hex: 0x121214)
    static let surface = Color(hex: 0x161619)
    static let row = Color(hex: 0x1A1A1D)
    static let control = Color(hex: 0x1E1E22)
    static let line = Color(hex: 0x26262B)
    static let track = Color(hex: 0x3A3A40)

    static let textPrimary = Color(hex: 0xF4F4F5)
    static let textSecondary = Color(hex: 0xA1A1AA)
    static let textTertiary = Color(hex: 0x8B8B94)

    static let connected = Color(hex: 0x6EE7B7)
    static let danger = Color(hex: 0xF87171)

    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

enum Format {
    static func myst(_ value: Double, digits: Int = 2) -> String {
        value.formatted(.number.precision(.fractionLength(digits))) + " MYST"
    }

    /// Small amounts keep up to three significant digits, so a session's first spend,
    /// often well below 0.0001, does not show as zero.
    static func spent(_ value: Double) -> String {
        if value <= 0 {
            return "0 MYST"
        }
        if value >= 0.01 {
            return myst(value, digits: 4)
        }
        return value.formatted(.number.precision(.significantDigits(1...3))) + " MYST"
    }

    static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: value)
    }

    static func duration(_ seconds: Int64) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 2)))
    }

    static func shortAddress(_ address: String) -> String {
        guard address.count > 12 else { return address }
        return "\(address.prefix(6))…\(address.suffix(4))"
    }
}
