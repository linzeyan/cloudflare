import SwiftUI
import UIKit

/// First-run screen: explains the required token scopes, links to Cloudflare's
/// token page, and accepts/verifies a pasted API token.
struct OnboardingView: View {
    @Environment(AppState.self) private var appState

    @State private var token = ""
    @State private var revealToken = false
    @State private var isConnecting = false
    @State private var errorMessage: String?

    private let tokenPageURL = URL(string: "https://dash.cloudflare.com/profile/api-tokens")!

    private let requiredScopes: [(symbol: String, title: LocalizedStringKey, detail: LocalizedStringKey)] = [
        ("globe", "Zone · Read", "List your domains"),
        ("square.stack.3d.up", "DNS · Edit", "View and manage DNS records"),
        ("chart.bar", "Zone Analytics · Read", "Traffic and security metrics"),
        ("chart.line.uptrend.xyaxis", "Account Analytics · Read", "Web Analytics page views"),
        ("bolt", "Workers & Pages · Read", "View deployments"),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    scopesCard
                    tokenEntry
                }
                .padding()
                .frame(maxWidth: 540)            // keep a readable column on iPad
                .frame(maxWidth: .infinity)      // …centered in the available width
            }
            .navigationTitle("Connect")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "globe")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)
            Text("Manage Cloudflare on the go")
                .font(.title2.bold())
            Text("Connect with a scoped API token. Your token is stored only on this device and is sent directly to Cloudflare.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var scopesCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Create a token with these permissions")
                .font(.headline)
            ForEach(requiredScopes, id: \.symbol) { scope in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(scope.title).font(.subheadline.weight(.medium))
                        Text(scope.detail).font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: scope.symbol).foregroundStyle(Color.accentColor)
                }
            }
            Link(destination: tokenPageURL) {
                Label("Open Cloudflare token page", systemImage: "arrow.up.right.square")
            }
            .font(.subheadline.weight(.medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var tokenEntry: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("API token")
                    .font(.headline)
                Spacer()
                Button {
                    if let pasted = UIPasteboard.general.string {
                        token = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }
                .font(.subheadline)
            }

            HStack(spacing: 8) {
                Group {
                    if revealToken {
                        TextField("Paste your token", text: $token)
                    } else {
                        SecureField("Paste your token", text: $token)
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.body, design: .monospaced))

                Button { revealToken.toggle() } label: {
                    Image(systemName: revealToken ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel(revealToken ? "Hide token" : "Show token")
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            Button(action: connect) {
                HStack {
                    if isConnecting { ProgressView().tint(.white) }
                    Text(isConnecting ? "Verifying…" : "Connect")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Color.accentColor)
            .disabled(token.isEmpty || isConnecting)
        }
    }

    private func connect() {
        errorMessage = nil
        isConnecting = true
        Task {
            defer { isConnecting = false }
            do {
                try await appState.signIn(token: token)
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
