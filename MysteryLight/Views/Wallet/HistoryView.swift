import SwiftUI

/// All sessions of the current identity kept on this device.
struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            RowGroup {
                ForEach(model.identitySessions) { session in
                    SessionRow(session: session)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color.sheet)
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
    }
}
