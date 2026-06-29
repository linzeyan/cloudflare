import Foundation

/// Top-level error surfaced by ``CloudflareClient``.
///
/// Carries enough structure for the UI to show a precise, human-readable
/// message and to special-case authentication failures (so the app can route
/// the user back to onboarding).
public enum CFError: Error, Sendable {
    /// No API token is configured.
    case missingToken
    /// The request URL could not be constructed.
    case invalidURL
    /// Underlying transport failure (offline, timeout, TLS, ...).
    case transport(URLError)
    /// A response that was not valid HTTP, or a non-2xx status with no parseable body.
    case http(status: Int)
    /// The envelope decoded but `success == false`.
    case api(errors: [CFAPIError])
    /// A GraphQL response returned a non-empty `errors` array.
    case graphQL(messages: [String])
    /// The request body could not be encoded.
    case encoding(Error)
    /// The response body could not be decoded into the expected type.
    case decoding(Error)
    /// A successful response was missing its `result` payload.
    case missingResult

    /// Cloudflare returns code 10000 for authentication/authorization problems.
    /// The UI uses this to distinguish "your token is bad" from transient errors.
    public var isAuthenticationFailure: Bool {
        switch self {
        case .http(let status):
            return status == 401 || status == 403
        case .api(let errors):
            return errors.contains { $0.code == 10000 || $0.code == 9109 }
        default:
            return false
        }
    }
}

extension CFError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .missingToken:
            return "No API token is configured."
        case .invalidURL:
            return "The request address was invalid."
        case .transport(let urlError):
            return urlError.localizedDescription
        case .http(let status):
            return "The server returned an unexpected status (\(status))."
        case .api(let errors):
            return errors.first?.message ?? "Cloudflare reported an error."
        case .graphQL(let messages):
            return messages.first ?? "The analytics query failed."
        case .encoding:
            return "Failed to prepare the request."
        case .decoding:
            return "The response could not be read."
        case .missingResult:
            return "The response was empty."
        }
    }
}
