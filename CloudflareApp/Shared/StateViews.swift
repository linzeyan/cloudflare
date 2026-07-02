import SwiftUI

/// Reusable error state with an optional retry action. When `requiredPermission`
/// is set (a missing token scope), it's named below the message so the user knows
/// exactly what to add to their token — e.g. "Account · Analytics · Read".
struct ErrorStateView: View {
    let message: String
    var requiredPermission: String?
    var retry: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label("Something went wrong", systemImage: "exclamationmark.triangle")
        } description: {
            VStack(spacing: 6) {
                Text(message)
                if let requiredPermission {
                    Text("Needs the \(requiredPermission) permission on your token.")
                        .font(.footnote)
                }
            }
        } actions: {
            if let retry {
                Button("Retry", action: retry)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
            }
        }
    }
}

/// Centered large spinner used while a section's first load is in flight.
struct LoadingStateView: View {
    var body: some View {
        ProgressView()
            .controlSize(.large)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
