import SwiftUI

/// Shown over the authenticated UI while the app lock is engaged. Prompts for
/// biometrics/passcode on appear and offers a manual retry.
struct LockView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.fill")
                .font(.system(size: 50))
                .foregroundStyle(Color.accentColor)
            Text("Locked")
                .font(.title2.bold())
            Text("Authenticate to access your Cloudflare account.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                Task { await appState.unlock() }
            } label: {
                Label("Unlock", systemImage: "faceid").frame(maxWidth: 200)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Color.accentColor)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .task { await appState.unlock() }
    }
}
