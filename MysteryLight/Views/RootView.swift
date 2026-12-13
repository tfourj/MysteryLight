import SwiftUI

/// Onboarding until there is an identity, then Home.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                ProgressView()
                    .tint(Color.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.ground)
            case .failed(let message):
                failure(message)
            case .onboarding:
                WelcomeView()
            case .ready:
                HomeView()
            }
        }
        .animation(.default, value: model.phase)
        .preferredColorScheme(.dark)
        .tint(Color.textPrimary)
        .task { await model.bootstrap() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, model.phase == .ready else { return }
            Task {
                await model.refreshPublicLocation()
                await model.refreshBalance()
            }
        }
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 16) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.center)
            Button("Retry") {
                Task { await model.bootstrap() }
            }
            .buttonStyle(SecondaryButtonStyle(height: 48))
            .frame(width: 160)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ground)
    }
}
