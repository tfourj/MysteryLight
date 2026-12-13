import SwiftUI

/// White full-width button for the one main action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 56

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.ground)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Color.textPrimary, in: .rect(cornerRadius: 16))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Gray full-width button for secondary actions.
struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 56

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.textPrimary)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Color.control, in: .rect(cornerRadius: 16))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Country code in a small rounded badge, used instead of emoji flags.
struct CountryBadge: View {
    var code: String
    var size = Size.small

    enum Size {
        case small, large
    }

    var body: some View {
        label
            .foregroundStyle(Color.textPrimary)
            .frame(width: size == .large ? 44 : 32, height: size == .large ? 44 : 24)
            .background(Color.line, in: .rect(cornerRadius: size == .large ? 10 : 6))
    }

    /// No country means the best available node anywhere.
    @ViewBuilder
    private var label: some View {
        if code.isEmpty {
            Image(systemName: "bolt")
                .font(.system(size: size == .large ? 17 : 12, weight: .semibold))
        } else {
            Text(code.uppercased())
                .font(.system(size: size == .large ? 15 : 11, weight: .medium, design: .monospaced))
        }
    }
}

/// Three bars for node quality. Level 0 means unknown.
struct QualityBars: View {
    var level: Int

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...3, id: \.self) { bar in
                RoundedRectangle(cornerRadius: 1)
                    .fill(bar <= level ? Color.textPrimary : Color.track)
                    .frame(width: 3, height: CGFloat(2 + bar * 4))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(level == 0 ? "Quality unknown" : "Quality \(level) of 3")
    }
}

/// Small caps label above a group of rows.
struct SectionLabel: View {
    var text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(.footnote)
            .foregroundStyle(Color.textTertiary)
            .padding(.leading, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Rounded group of rows with hairlines between them.
struct RowGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(Array(subviews.enumerated()), id: \.offset) { index, subview in
                    subview
                    if index < subviews.count - 1 {
                        Divider().overlay(Color.line)
                    }
                }
            }
        }
        .background(Color.row, in: .rect(cornerRadius: 14))
    }
}

/// Label and value row inside a `RowGroup`.
struct ValueRow: View {
    var label: String
    var value: String
    var monospaced = false

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(Color.textSecondary)
            Spacer(minLength: 12)
            Text(value)
                .font(monospaced ? .subheadline.monospaced() : .body)
                .foregroundStyle(Color.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
    }
}

extension EnvironmentValues {
    /// Whether views are shown as a tab's page rather than in a sheet.
    @Entry var inTab = false
}

extension View {
    /// The page color: the darker ground in a tab, like Home, and the sheet color in a sheet.
    func pageBackground() -> some View {
        modifier(PageBackground())
    }
}

private struct PageBackground: ViewModifier {
    @Environment(\.inTab) private var inTab

    func body(content: Content) -> some View {
        content.background(inTab ? Color.ground : Color.sheet)
    }
}

/// Sheet chrome: dark background, drag indicator and a title bar with a Done button.
/// In a tab the page has no title or Done button.
struct SheetScaffold<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab

    var body: some View {
        NavigationStack {
            content
                .scrollContentBackground(.hidden)
                .pageBackground()
                .navigationTitle(inTab ? "" : title ?? "")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if !inTab {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
                }
        }
        .presentationBackground(Color.sheet)
        .presentationDragIndicator(.visible)
    }
}
