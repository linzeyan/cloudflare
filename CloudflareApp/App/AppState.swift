import Foundation
import LocalAuthentication
import Observation
import CloudflareKit

/// Errors surfaced specifically by the sign-in flow (distinct from transport/API errors).
enum SignInError: LocalizedError {
    case empty
    case inactive

    var errorDescription: String? {
        switch self {
        case .empty:
            return String(localized: "Please paste your API token.", locale: AppLanguage.lookupLocale)
        case .inactive:
            return String(localized: "This token is not active. Check it was created correctly and not revoked.", locale: AppLanguage.lookupLocale)
        }
    }
}

/// Root application state: owns the authenticated ``CloudflareClient`` and the
/// top-level navigation phase. `@MainActor` because it drives the UI directly.
@MainActor
@Observable
final class AppState {
    enum Phase {
        case loading
        case unauthenticated
        case authenticated
    }

    private(set) var phase: Phase = .loading
    private(set) var client: CloudflareClient?

    /// Accounts the token can access. Workers/Pages and account-level analytics
    /// are scoped to one of these. Loaded lazily once authenticated.
    private(set) var accounts: [Account] = []
    var selectedAccountID: String?

    /// When the app-lock setting is on, the authenticated UI is hidden behind a
    /// biometric/passcode gate until ``unlock()`` succeeds.
    var isLocked = false
    static let appLockKey = "appLockEnabled"

    private let keychain = KeychainStore()

    private var appLockEnabled: Bool {
        UserDefaults.standard.bool(forKey: AppState.appLockKey)
    }

    /// Called once on launch. Restores a stored token optimistically so the app
    /// does not gate behind a network round-trip; only a *definite* auth failure
    /// (revoked/invalid token) forces the user back to onboarding.
    func bootstrap() async {
        guard let token = keychain.read() else {
            phase = .unauthenticated
            return
        }
        let client = CloudflareClient(token: token)
        self.client = client
        phase = .authenticated
        lockIfNeeded() // require unlock on cold start when the setting is on

        do {
            _ = try await client.verifyToken()
        } catch let error as CloudflareKit.CFError where error.isAuthenticationFailure {
            signOut()
        } catch {
            // Transient (offline/timeout): keep the session; views handle their own errors.
        }
        await loadAccountsIfNeeded()
    }

    /// Loads the accessible accounts once. Failures are silent here; the Compute
    /// and Analytics views surface their own errors when an account is required.
    func loadAccountsIfNeeded() async {
        guard accounts.isEmpty, let client else { return }
        do {
            let list = try await client.sendAll(CFAPI.accounts())
            accounts = list
            if selectedAccountID == nil { selectedAccountID = list.first?.id }
        } catch {
            // Ignored intentionally.
        }
    }

    /// Verifies a freshly entered token, persists it, and enters the app.
    func signIn(token: String) async throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SignInError.empty }

        let client = CloudflareClient(token: trimmed)
        let active = try await client.verifyToken()
        guard active else { throw SignInError.inactive }

        try keychain.save(trimmed)
        self.client = client
        phase = .authenticated
        await loadAccountsIfNeeded()
    }

    func signOut() {
        try? keychain.delete()
        client = nil
        accounts = []
        selectedAccountID = nil
        isLocked = false
        phase = .unauthenticated
    }

    // MARK: - App lock

    /// Locks the UI if authenticated and the app-lock setting is enabled.
    func lockIfNeeded() {
        if phase == .authenticated && appLockEnabled { isLocked = true }
    }

    /// Prompts for Face ID / Touch ID / passcode and unlocks on success.
    /// If the device has no biometrics or passcode configured, it unlocks rather
    /// than trapping the user.
    func unlock() async {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            isLocked = false
            return
        }
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: String(localized: "Unlock Simple CF", locale: AppLanguage.lookupLocale))
            isLocked = !success
        } catch {
            isLocked = true
        }
    }
}
