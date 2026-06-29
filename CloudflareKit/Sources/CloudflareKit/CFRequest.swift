import Foundation

public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case patch = "PATCH"
    case put = "PUT"
    case delete = "DELETE"
}

/// A typed description of a single Cloudflare REST request.
///
/// `Response` is the *unwrapped* payload type (i.e. the type of the envelope's
/// `result` field). Endpoints are built by the factories in ``CFAPI`` and
/// executed by ``CloudflareClient/send(_:)``.
///
/// The body is kept as an existential so endpoint factories stay non-throwing;
/// encoding happens centrally in the client where errors map to ``CFError``.
public struct CFRequest<Response: Decodable & Sendable>: Sendable {
    public var method: HTTPMethod
    public var path: String
    public var query: [URLQueryItem]
    public var body: (any Encodable & Sendable)?

    public init(
        method: HTTPMethod,
        path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable & Sendable)? = nil
    ) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
    }
}
