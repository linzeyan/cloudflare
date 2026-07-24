import SwiftUI

@main
struct CloudflareMobileApp: App {
    @State private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppAppearance.storageKey) private var appearance: AppAppearance = .system
    @AppStorage(AppLanguage.storageKey) private var appLanguage: AppLanguage = .system

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .environment(\.locale, appLanguage.locale ?? Locale.autoupdatingCurrent)
                .preferredColorScheme(appearance.colorScheme)
                .task { await appState.bootstrap() }
                // Invoking the app switcher only takes the scene to `.inactive`,
                // never `.background`, so covering at `.background` would still
                // leave zone data — or a revealed token — visible in the snapshot.
                .overlay {
                    if scenePhase != .active { PrivacyCover() }
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            // Re-lock when leaving the foreground so a returning user must re-auth.
            if newPhase == .background { appState.lockIfNeeded() }
        }
    }
}

/// Opaque cover drawn while the scene is inactive or backgrounded. It is opaque
/// rather than blurred because a blur still leaks the shape of the content.
private struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Color(.systemBackground)
            Image(systemName: "globe")
                .font(.system(size: 56))
                .foregroundStyle(Color.accentColor)
        }
        .ignoresSafeArea()
    }
}
