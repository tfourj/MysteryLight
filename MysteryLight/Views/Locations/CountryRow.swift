import SwiftUI

/// A country that expands to its nodes.
struct CountryRow: View {
    var country: String
    var nodes: [Proposal]
    var expanded: Bool
    var selectedTarget: ConnectTarget
    var onSelectCountry: () -> Void
    var onToggle: () -> Void
    var onSelectNode: (Proposal) -> Void
    var isSaved: (Proposal) -> Bool
    var onToggleSaved: (Proposal) -> Void

    private var lowestPrice: Double {
        nodes.map(\.pricePerGiB).min() ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: onSelectCountry) {
                    HStack(spacing: 12) {
                        CountryBadge(code: country)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(CountryName.name(for: country))
                                .foregroundStyle(Color.textPrimary)
                            Text("\(NodeCount.text(nodes.count)) · from \(Price.perGiB(lowestPrice))")
                                .font(.footnote)
                                .foregroundStyle(Color.textTertiary)
                        }
                        Spacer()
                        if selectedTarget == ConnectTarget(country: country) {
                            Image(systemName: "checkmark")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.textPrimary)
                        }
                    }
                    .contentShape(.rect)
                }

                Button(action: onToggle) {
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.textTertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(expanded ? "Hide nodes" : "Show nodes")
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            .frame(minHeight: 60)

            if expanded {
                ForEach(nodes) { node in
                    Divider().overlay(Color.line)
                    NodeRow(
                        node: node,
                        selected: selectedTarget.providerIDs == [node.providerId],
                        saved: isSaved(node),
                        onSelect: { onSelectNode(node) },
                        onToggleSaved: { onToggleSaved(node) }
                    )
                }
            }
        }
        .background(Color.row, in: .rect(cornerRadius: 14))
        .clipShape(.rect(cornerRadius: 14))
    }
}

/// One node: quality, place, ID, price and a save toggle.
struct NodeRow: View {
    var node: Proposal
    var selected: Bool
    var saved: Bool
    var onSelect: () -> Void
    var onToggleSaved: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onSelect) {
                HStack(spacing: 12) {
                    QualityBars(level: node.qualityLevel)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(node.placeName)
                                .foregroundStyle(Color.textPrimary)
                                .lineLimit(1)
                            if node.isResidential {
                                Text("Residential")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(Color.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.line, in: .capsule)
                            }
                        }
                        Text(node.shortID)
                            .font(.caption.monospaced())
                            .foregroundStyle(Color.textTertiary)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Price.perGiB(node.pricePerGiB))
                            .font(.footnote.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(selected ? Color.textPrimary : Color.textSecondary)
                        Text(Price.perHour(node.pricePerHour))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(Color.textTertiary)
                    }
                }
                .contentShape(.rect)
            }

            Button(action: onToggleSaved) {
                Image(systemName: saved ? "star.fill" : "star")
                    .font(.footnote)
                    .foregroundStyle(saved ? Color.textPrimary : Color.textTertiary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(saved ? "Remove from saved" : "Save node")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 56)
        .background(selected ? Color.control : Color.clear)
    }
}

enum Price {
    static func perGiB(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(2...3)))) /GiB"
    }

    static func perHour(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(2...4)))) /h"
    }
}
