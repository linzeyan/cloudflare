import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @AppStorage(AppState.appLockKey) private var appLockEnabled = false
    @AppStorage(AppAppearance.storageKey) private var appearance: AppAppearance = .system
    @AppStorage(AppLanguage.storageKey) private var appLanguage: AppLanguage = .system
    @State private var showingSignOutConfirmation = false

    private let privacyURL = URL(string: "https://dash.cloudflare.com/profile/api-tokens")!

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Connected to Cloudflare", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                } footer: {
                    Text("Your API token is stored securely in the device Keychain and sent only to Cloudflare.")
                }

                Section("Appearance") {
                    Picker(selection: $appearance) {
                        ForEach(AppAppearance.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    } label: {
                        Label("Theme", systemImage: "circle.lefthalf.filled")
                    }
                    Picker(selection: $appLanguage) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    } label: {
                        Label("Language", systemImage: "globe")
                    }
                }

                Section {
                    Toggle(isOn: $appLockEnabled) {
                        Label("Require Face ID / passcode", systemImage: "faceid")
                    }
                    .tint(Color.accentColor)
                } footer: {
                    Text("Lock the app when it goes to the background. Requires a passcode or Face ID on this device.")
                }

                Section("Token") {
                    Button(role: .destructive) {
                        showingSignOutConfirmation = true
                    } label: {
                        Label("Remove token / Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }

                Section {
                    Link(destination: privacyURL) {
                        Label("Manage tokens on Cloudflare", systemImage: "arrow.up.right.square")
                    }
                } footer: {
                    Text(verbatim: "Simple CF · v\(Bundle.main.shortVersion)")
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog(
                "Remove the stored token? You'll need to paste it again to reconnect.",
                isPresented: $showingSignOutConfirmation,
                titleVisibility: .visible
            ) {
                Button("Sign out", role: .destructive) { appState.signOut() }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

private extension Bundle {
    /// Marketing version straight from Info.plist. Read at runtime rather than
    /// hard-coded so a version bump needs no source edit — and so the version
    /// never becomes a string-catalog key (it is not translatable).
    var shortVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }
}
