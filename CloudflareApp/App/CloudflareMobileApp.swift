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
        }
        .onChange(of: scenePhase) { _, newPhase in
            // Re-lock when leaving the foreground so a returning user must re-auth.
            if newPhase == .background { appState.lockIfNeeded() }
        }
    }
}
