import Foundation
import CloudflareKit

/// Generic async loading state used by feature view models.
enum LoadState<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(LoadFailure)
}

/// Lets a state be handed back from a detached task — the Network screen resolves
/// records concurrently and returns each result to the main actor.
extension LoadState: Sendable where Value: Sendable {}

/// A failed load: the user-facing message plus whether it was an authentication
/// / permission error, so a view can annotate which token permission is missing.
struct LoadFailure: Equatable, Sendable {
    let message: String
    let isAuthError: Bool

    init(_ error: Error) {
        self.message = error.userFacingMessage
        self.isAuthError = error.isAuthFailure
    }

    init(message: String, isAuthError: Bool = false) {
        self.message = message
        self.isAuthError = isAuthError
    }
}

extension Error {
    /// Prefers a `LocalizedError` description (e.g. ``CFError``) over the raw description.
    var userFacingMessage: String {
        (self as? LocalizedError)?.errorDescription ?? localizedDescription
    }

    /// True when this is a Cloudflare auth/permission failure — i.e. the token is
    /// missing a required scope. Covers REST 401/403 *and* GraphQL permission
    /// errors, which come back as HTTP 200 with an error message in the body.
    var isAuthFailure: Bool {
        guard let cf = self as? CloudflareKit.CFError else { return false }
        if cf.isAuthenticationFailure { return true }
        if case .graphQL(let messages) = cf {
            return messages.contains {
                $0.localizedCaseInsensitiveContains("authentication")
                    || $0.localizedCaseInsensitiveContains("not authorized")
                    || $0.localizedCaseInsensitiveContains("permission")
            }
        }
        return false
    }
}
