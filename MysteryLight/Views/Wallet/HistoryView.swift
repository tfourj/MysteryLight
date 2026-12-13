import SwiftUI

/// Sessions and paid top-ups of the current identity.
struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            RowGroup {
                ForEach(model.walletEntries) { entry in
                    WalletEntryRow(entry: entry)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color.sheet)
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.loadTopUps() }
    }
}
