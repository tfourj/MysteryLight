import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var creating = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Spacer()
                mark
                Text("MysteryLight")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(Color.textPrimary)
                    .padding(.top, 20)
                Spacer()

                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(Color.danger)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 8)
                }

                Button {
                    Task { await create() }
                } label: {
                    if creating {
                        ProgressView().tint(Color.ground)
                    } else {
                        Text("Create identity")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(creating)

                NavigationLink("Import identity") {
                    ImportIdentityView()
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(creating)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.ground)
        }
    }

    private var mark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22)
                .fill(Color.surface)
                .frame(width: 88, height: 88)
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.line))
            Image(systemName: "lightbulb.min")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(Color.textPrimary)
        }
        .accessibilityHidden(true)
    }

    private func create() async {
        creating = true
        error = nil
        do {
            try await model.createIdentity()
        } catch {
            self.error = error.localizedDescription
        }
        creating = false
    }
}
