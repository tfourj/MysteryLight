import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Logs of the app, the tunnel and both nodes, newest at the bottom.
struct ConsoleView: View {
    private enum Source: String, CaseIterable {
        case all = "All"
        case app = "App"
        case tunnel = "Tunnel"
    }

    @State private var entries: [LogEntry] = []
    @State private var source = Source.all
    @State private var errorsOnly = false
    @State private var confirmingClear = false

    private var visible: [LogEntry] {
        entries.filter { entry in
            if errorsOnly, entry.level < .warning { return false }
            switch source {
            case .all: return true
            case .app: return entry.source.hasPrefix("app")
            case .tunnel: return entry.source.hasPrefix("tunnel")
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            filters
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            Divider().overlay(Color.line)
            logList
        }
        .background(Color.sheet)
        .navigationTitle("Console")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ShareLink(item: LogExport(), preview: SharePreview("MysteryLight logs")) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Export logs")
                Button {
                    confirmingClear = true
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Clear logs")
            }
        }
        .confirmationDialog("Clear all logs?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear logs", role: .destructive) {
                AppLog.clear()
                entries = []
            }
        }
        .task {
            // The tunnel writes from its own process, so poll the files while this is open.
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var filters: some View {
        HStack(spacing: 8) {
            ForEach(Source.allCases, id: \.self) { item in
                chip(item.rawValue, selected: source == item) { source = item }
            }
            Spacer(minLength: 0)
            chip("Issues", selected: errorsOnly) { errorsOnly.toggle() }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(selected ? Color.ground : Color.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(selected ? Color.textPrimary : Color.control, in: .capsule)
        }
    }

    @ViewBuilder
    private var logList: some View {
        let rows = visible
        if rows.isEmpty {
            Text("No logs")
                .font(.subheadline)
                .foregroundStyle(Color.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { entry in
                        LogRow(entry: entry)
                    }
                }
                .padding(.vertical, 6)
            }
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
        }
    }

    private func reload() async {
        let loaded = await Task.detached(priority: .utility) { AppLog.entries() }.value
        if loaded != entries {
            entries = loaded
        }
    }
}

private struct LogRow: View {
    var entry: LogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(entry.time.suffix(12))
                Text(entry.source)
                if entry.level >= .warning {
                    Text(entry.level.label)
                        .foregroundStyle(entry.level == .error ? Color.danger : Color.textPrimary)
                }
            }
            .foregroundStyle(Color.textTertiary)

            Text(entry.message)
                .foregroundStyle(entry.level == .error ? Color.danger : Color.textSecondary)
                .textSelection(.enabled)
        }
        .font(.caption2.monospaced())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
    }
}

/// All logs as one text file, written when the share sheet asks for it.
nonisolated struct LogExport: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { _ in
            SentTransferredFile(try AppLog.exportFile())
        }
    }
}
