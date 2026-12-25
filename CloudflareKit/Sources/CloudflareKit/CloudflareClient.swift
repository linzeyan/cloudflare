import Foundation

/// A lightweight, value-type client for the Cloudflare REST API v4.
///
/// The client is `Sendable` and holds no mutable state: the bearer token is
/// fixed at construction, so a token change means constructing a fresh client.
/// `URLSession` is injectable to allow `URLProtocol`-based testing.
public struct CloudflareClient: Sendable {
    public static let defaultBaseURL = URL(string: "https://api.cloudflare.com/client/v4")!

    public let baseURL: URL
    private let token: String
    private let session: URLSession

    public init(
        token: String,
        session: URLSession = .shared,
        baseURL: URL = CloudflareClient.defaultBaseURL
    ) {
        self.token = token
        self.session = session
        self.baseURL = baseURL
    }

    // MARK: - Public API

    /// Sends a typed request and returns the unwrapped `result` payload.
    public func send<Response>(_ request: CFRequest<Response>) async throws -> Response {
        try await sendForPage(request).result
    }

    /// Sends a request for a paged list and returns every page, in order.
    public func sendAll<Element>(_ request: CFRequest<[Element]>) async throws -> [Element]
    where Element: Identifiable, Element.ID: Sendable {
        let (first, info) = try await sendForPage(request)
        let pageCount = info?.pageCount ?? 1
        guard pageCount > 1 else { return first }

        var pages = [1: first]
        try await withThrowingTaskGroup(of: (Int, [Element]).self) { group in
            for page in 2...pageCount {
                var next = request
                next.query.removeAll { $0.name == "page" }
                next.query.insert(URLQueryItem(name: "page", value: String(page)), at: 0)
                group.addTask { [next] in (page, try await send(next)) }
            }
            for try await (page, elements) in group { pages[page] = elements }
        }
        var seen = Set<Element.ID>()
        return (1...pageCount).flatMap { pages[$0] ?? [] }.filter { seen.insert($0.id).inserted }
    }

    private func sendForPage<Response>(
        _ request: CFRequest<Response>
    ) async throws -> (result: Response, info: CFResultInfo?) {
        let (data, http) = try await perform(try makeURLRequest(request))
        return try decode(Response.self, data: data, status: http.statusCode)
    }

    /// Convenience wrapper for the token-verification endpoint.
    public func verifyToken() async throws -> Bool {
        try await send(CFAPI.verifyToken()).isActive
    }

    /// Executes a GraphQL query against the analytics endpoint (`/graphql`) and
    /// returns the decoded `data` payload. GraphQL has its own envelope
    /// (`{ data, errors }`) distinct from the REST one handled by ``send(_:)``.
    public func sendGraphQL<Variables: Encodable & Sendable, Payload: Decodable & Sendable>(
        query: String,
        variables: Variables,
        decodingTo: Payload.Type
    ) async throws -> Payload {
        guard let url = URL(string: baseURL.absoluteString + "/graphql") else { throw CFError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = HTTPMethod.post.rawValue
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try CloudflareClient.makeEncoder().encode(GraphQLBody(query: query, variables: variables))
        } catch {
            throw CFError.encoding(error)
        }

        let (data, http) = try await perform(request)

        let response: GraphQLResponse<Payload>
        do {
            response = try CloudflareClient.makeDecoder().decode(GraphQLResponse<Payload>.self, from: data)
        } catch {
            if !(200..<300).contains(http.statusCode) { throw CFError.http(status: http.statusCode) }
            throw CFError.decoding(error)
        }

        if let errors = response.errors, !errors.isEmpty {
            throw CFError.graphQL(messages: errors.map(\.message))
        }
        guard let payload = response.data else { throw CFError.missingResult }
        return payload
    }

    // MARK: - Request building

    private func makeURLRequest<Response>(_ request: CFRequest<Response>) throws -> URLRequest {
        // Concatenate rather than `appendingPathComponent` so that multi-segment
        // paths like `/zones/{id}/dns_records` are preserved verbatim.
        guard var components = URLComponents(string: baseURL.absoluteString + request.path) else {
            throw CFError.invalidURL
        }
        if !request.query.isEmpty {
            components.queryItems = request.query
        }
        guard let url = components.url else { throw CFError.invalidURL }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")

        if let body = request.body {
            do {
                urlRequest.httpBody = try CloudflareClient.makeEncoder().encode(body)
            } catch {
                throw CFError.encoding(error)
            }
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return urlRequest
    }

    // MARK: - Transport

    private func perform(_ urlRequest: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else {
                throw CFError.http(status: -1)
            }
            return (data, http)
        } catch let urlError as URLError {
            throw CFError.transport(urlError)
        }
    }

    // MARK: - Decoding

    private func decode<Response: Decodable & Sendable>(
        _ type: Response.Type, data: Data, status: Int
    ) throws -> (result: Response, info: CFResultInfo?) {
        let envelope: CFResponse<Response>
        do {
            envelope = try CloudflareClient.makeDecoder().decode(CFResponse<Response>.self, from: data)
        } catch {
            // A non-2xx status with an unparseable body (e.g. an HTML 502) surfaces
            // as an HTTP error rather than a confusing decoding error.
            if !(200..<300).contains(status) {
                throw CFError.http(status: status)
            }
            throw CFError.decoding(error)
        }

        guard envelope.success else {
            throw CFError.api(errors: envelope.errors)
        }
        guard let result = envelope.result else {
            throw CFError.missingResult
        }
        return (result, envelope.resultInfo)
    }

    // JSONEncoder/JSONDecoder are reference types and not `Sendable`, so they are
    // created per call instead of stored, keeping `CloudflareClient` `Sendable`.
    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = CloudflareClient.iso8601WithFraction.date(from: string)
                ?? CloudflareClient.iso8601Plain.date(from: string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unrecognized date format: \(string)"
            )
        }
        return decoder
    }

    // Cloudflare timestamps appear both with and without fractional seconds.
    nonisolated(unsafe) private static let iso8601WithFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    nonisolated(unsafe) private static let iso8601Plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}
