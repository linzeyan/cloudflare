import Foundation

/// This device's egress view of the internet, read from Cloudflare's
/// `/cdn-cgi/trace` probe (the `key=value` body behind `curl cloudflare.com/cdn-cgi/trace`).
public struct PublicIPInfo: Sendable, Equatable {
    /// Egress address of the request — IPv4 or IPv6, whichever route was taken.
    public let ip: String
    /// Cloudflare edge PoP that answered, as an IATA airport code (e.g. `TPE`).
    public let colo: String?
    /// Country Cloudflare geolocated the request to (ISO 3166-1 alpha-2).
    public let country: String?
    /// True when the request arrived over WARP (`warp=on` / `plus`).
    public let isWARP: Bool

    public var isIPv6: Bool { ip.contains(":") }

    /// Parses the `key=value` lines of a trace body. Returns nil when there is no
    /// `ip` field — the one value this probe exists to report.
    init?(trace body: String) {
        var fields: [Substring: Substring] = [:]
        for line in body.split(separator: "\n") {
            guard let separator = line.firstIndex(of: "=") else { continue }
            fields[line[..<separator]] = line[line.index(after: separator)...]
        }
        guard let ip = fields["ip"], !ip.isEmpty else { return nil }
        self.ip = String(ip)
        self.colo = fields["colo"].map(String.init)
        self.country = fields["loc"].map(String.init)
        self.isWARP = fields["warp"].map { $0 != "off" } ?? false
    }
}

/// Fetches the device's public egress address. Carries no API token — it is a
/// plain HTTPS GET, so it keeps working however narrowly the token is scoped.
public struct PublicIPClient: Sendable {
    public static let defaultURL = URL(string: "https://www.cloudflare.com/cdn-cgi/trace")!

    private let url: URL
    private let session: URLSession

    public init(url: URL = PublicIPClient.defaultURL, session: URLSession = .shared) {
        self.url = url
        self.session = session
    }

    public func fetch() async throws -> PublicIPInfo {
        var request = URLRequest(url: url)
        // A cached answer would make the refresh button a lie.
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError {
            throw CFError.transport(urlError)
        }
        guard let http = response as? HTTPURLResponse else { throw CFError.http(status: -1) }
        guard (200..<300).contains(http.statusCode) else { throw CFError.http(status: http.statusCode) }
        guard let info = PublicIPInfo(trace: String(decoding: data, as: UTF8.self)) else {
            throw CFError.missingResult
        }
        return info
    }
}
