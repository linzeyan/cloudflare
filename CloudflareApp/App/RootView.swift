import SwiftUI

/// Routes between onboarding and the main app based on ``AppState/phase``.
struct RootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        switch appState.phase {
        case .loading:
            ProgressView("Connecting…")
                .controlSize(.large)
        case .unauthenticated:
            OnboardingView()
        case .authenticated:
            if appState.isLocked {
                LockView()
            } else {
                MainView()
            }
        }
    }
}
