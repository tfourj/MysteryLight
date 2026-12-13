import SwiftUI

/// Why the VPN cannot run in this build, opened from the notice on Home.
struct SigningProblemsView: View {
    var problems: [SigningProblem]

    var body: some View {
        SheetScaffold(title: "Signing") {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(problems) { problem in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(problem.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(Color.textPrimary)
                            Text(problem.detail)
                                .font(.subheadline)
                                .foregroundStyle(Color.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color.row, in: .rect(cornerRadius: 14))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .presentationDetents([.medium, .large])
    }
}
