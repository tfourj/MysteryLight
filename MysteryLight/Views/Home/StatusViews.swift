import NetworkExtension
import SwiftUI

/// Status shown on Home while not connected, including the start phases.
struct DisconnectedStatus: View {
    var status: NEVPNStatus
    var phase: String
    var location: PublicLocation?
    var hideIP = false

    private var working: Bool {
        [.connecting, .reasserting, .disconnecting].contains(status)
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                Circle()
                    .fill(working ? Color.textPrimary : Color.track)
                    .frame(width: 8, height: 8)
                    .phaseAnimator([1.0, 0.3], trigger: working) { dot, opacity in
                        dot.opacity(working ? opacity : 1)
                    }
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.textSecondary)
            }

            Text(working ? Self.phaseText(phase) : "Not protected")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(Color.textPrimary)
                .contentTransition(.opacity)

            IPLine(location: location, hidden: hideIP)
        }
        .animation(.default, value: working)
    }

    private var title: String {
        switch status {
        case .connecting: "Connecting"
        case .reasserting: "Reconnecting"
        case .disconnecting: "Disconnecting"
        default: "Disconnected"
        }
    }

    private static func phaseText(_ phase: String) -> String {
        switch phase {
        case "Starting node": "Starting node"
        case "Unlocking identity": "Unlocking"
        case "Connecting": "Finding a node"
        default: "Connecting"
        }
    }
}

/// Session timer, traffic and spend shown on Home while connected.
struct ConnectedStatus: View {
    var snapshot: TunnelSnapshot
    var original: PublicLocation?
    var location: PublicLocation?
    var ipType: String?
    var hideIP = false

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.connected)
                    .frame(width: 8, height: 8)
                Text("Connected")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.connected)
            }

            Text(Format.duration(snapshot.seconds))
                .font(.system(size: 44, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.textPrimary)
                .contentTransition(.numericText())

            IPChange(original: original, current: location, ipType: ipType, hidden: hideIP)

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    stat("Download", Format.bytes(snapshot.bytesReceived))
                    divider
                    stat("Upload", Format.bytes(snapshot.bytesSent))
                }
                .padding(.vertical, 14)

                Rectangle()
                    .fill(Color.line)
                    .frame(height: 1)

                HStack {
                    Text("Spent")
                        .font(.subheadline)
                        .foregroundStyle(Color.textTertiary)
                    Spacer()
                    Text(Format.spent(snapshot.spent))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.textPrimary)
                        .contentTransition(.numericText())
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 46)
            }
            .background(Color.surface, in: .rect(cornerRadius: 16))
            .padding(.top, 10)
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.line)
            .frame(width: 1, height: 28)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(label)
                .font(.caption)
                .foregroundStyle(Color.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The IP and country before connecting, and the node's after with its IP type.
struct IPChange: View {
    var original: PublicLocation?
    var current: PublicLocation?
    var ipType: String?
    var hidden = false

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            if let original {
                GridRow {
                    Text("Original")
                        .foregroundStyle(Color.textTertiary)
                    address(original)
                        .foregroundStyle(Color.textTertiary)
                }
            }
            GridRow {
                Text("New")
                    .foregroundStyle(Color.textTertiary)
                if let current {
                    address(current)
                        .foregroundStyle(Color.textPrimary)
                } else {
                    Text("–")
                        .foregroundStyle(Color.textTertiary)
                }
            }
            GridRow {
                Text("Type")
                    .foregroundStyle(Color.textTertiary)
                Text(ipType ?? "–")
                    .foregroundStyle(ipType == nil ? Color.textTertiary : Color.textPrimary)
            }
        }
        .font(.subheadline)
        .animation(.default, value: current)
    }

    private func address(_ location: PublicLocation) -> some View {
        Text(location.country.isEmpty ? location.ip : "\(location.ip) · \(location.country)")
            .font(.subheadline.monospaced())
            .concealed(hidden)
    }
}

/// Public IP and country, as seen from the internet.
struct IPLine: View {
    var location: PublicLocation?
    var hidden = false

    var body: some View {
        HStack(spacing: hidden ? 12 : 6) {
            Text("IP")
                .foregroundStyle(Color.textTertiary)
            HStack(spacing: 6) {
                Text(location?.ip ?? "–")
                    .font(.subheadline.monospaced())
                    .foregroundStyle(Color.textSecondary)
                if let country = location?.country, !country.isEmpty {
                    Text("·").foregroundStyle(Color.textTertiary)
                    Text(country)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(Color.textSecondary)
                }
            }
            .concealed(hidden && location != nil)
        }
        .font(.subheadline)
    }
}

/// Covers text with a frosted box, for the Hide IP addresses setting.
private struct Concealed: ViewModifier {
    var hidden: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: hidden ? 6 : 0)
            .overlay {
                if hidden {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .padding(.horizontal, -5)
                        .padding(.vertical, -3)
                }
            }
            .accessibilityHidden(hidden)
            .animation(.default, value: hidden)
    }
}

extension View {
    fileprivate func concealed(_ hidden: Bool) -> some View {
        modifier(Concealed(hidden: hidden))
    }
}
