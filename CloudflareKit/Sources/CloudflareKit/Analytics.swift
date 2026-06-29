import Foundation

// MARK: - GraphQL envelope (internal)

struct GraphQLBody<Variables: Encodable & Sendable>: Encodable, Sendable {
    let query: String
    let variables: Variables
}

struct GraphQLResponse<Payload: Decodable & Sendable>: Decodable, Sendable {
    let data: Payload?
    let errors: [GraphQLError]?
}

struct GraphQLError: Decodable, Sendable {
    let message: String
}

// MARK: - Analytics

public enum Analytics {
    /// One day's aggregated HTTP traffic for a zone. The GraphQL response nests
    /// `dimensions { date }` and `sum { ... }`; this flattens both for the UI.
    public struct DailyGroup: Decodable, Sendable, Identifiable {
        public let date: String
        public let requests: Int
        public let bytes: Int
        public let threats: Int
        public let cachedRequests: Int

        public var id: String { date }

        private enum CodingKeys: String, CodingKey { case dimensions, sum }
        private enum DimensionKeys: String, CodingKey { case date }
        private enum SumKeys: String, CodingKey { case requests, bytes, threats, cachedRequests }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let dimensions = try container.nestedContainer(keyedBy: DimensionKeys.self, forKey: .dimensions)
            date = try dimensions.decode(String.self, forKey: .date)
            let sum = try container.nestedContainer(keyedBy: SumKeys.self, forKey: .sum)
            requests = try sum.decode(Int.self, forKey: .requests)
            bytes = try sum.decode(Int.self, forKey: .bytes)
            threats = try sum.decode(Int.self, forKey: .threats)
            cachedRequests = try sum.decode(Int.self, forKey: .cachedRequests)
        }

        public init(date: String, requests: Int, bytes: Int, threats: Int, cachedRequests: Int) {
            self.date = date
            self.requests = requests
            self.bytes = bytes
            self.threats = threats
            self.cachedRequests = cachedRequests
        }
    }

    /// One day of Web Analytics (RUM) pageload metrics for a site. `count` is page
    /// views; `sum { visits }` is visits. Flattens the nested GraphQL shape.
    public struct RUMDailyGroup: Decodable, Sendable, Identifiable {
        public let date: String
        public let pageViews: Int
        public let visits: Int

        public var id: String { date }

        private enum CodingKeys: String, CodingKey { case dimensions, count, sum }
        private enum DimensionKeys: String, CodingKey { case date }
        private enum SumKeys: String, CodingKey { case visits }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let dimensions = try container.nestedContainer(keyedBy: DimensionKeys.self, forKey: .dimensions)
            date = try dimensions.decode(String.self, forKey: .date)
            pageViews = try container.decode(Int.self, forKey: .count)
            let sum = try container.nestedContainer(keyedBy: SumKeys.self, forKey: .sum)
            visits = try sum.decode(Int.self, forKey: .visits)
        }

        public init(date: String, pageViews: Int, visits: Int) {
            self.date = date
            self.pageViews = pageViews
            self.visits = visits
        }
    }

    /// One (host, day) bucket of Web Analytics. We group by `requestHost` so each
    /// site is identified by its readable hostname — no separate site-list call
    /// (which needs an extra token permission) is required.
    public struct RUMHostDay: Decodable, Sendable {
        public let date: String
        public let host: String
        public let pageViews: Int
        public let visits: Int

        private enum CodingKeys: String, CodingKey { case dimensions, count, sum }
        private enum DimensionKeys: String, CodingKey { case date, requestHost }
        private enum SumKeys: String, CodingKey { case visits }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let dimensions = try container.nestedContainer(keyedBy: DimensionKeys.self, forKey: .dimensions)
            date = try dimensions.decode(String.self, forKey: .date)
            host = try dimensions.decode(String.self, forKey: .requestHost)
            pageViews = try container.decode(Int.self, forKey: .count)
            let sum = try container.nestedContainer(keyedBy: SumKeys.self, forKey: .sum)
            visits = try sum.decode(Int.self, forKey: .visits)
        }

        public init(date: String, host: String, pageViews: Int, visits: Int) {
            self.date = date
            self.host = host
            self.pageViews = pageViews
            self.visits = visits
        }
    }

    /// Formats a date as `yyyy-MM-dd` in UTC, matching the GraphQL `date` dimension.
    public static func dateString(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

private struct AnalyticsVariables: Encodable, Sendable {
    let zoneTag: String
    let since: String
    let until: String
    let limit: Int
}

private struct AnalyticsPayload: Decodable, Sendable {
    let viewer: Viewer
    struct Viewer: Decodable, Sendable {
        let zones: [ZoneGroups]
    }
    struct ZoneGroups: Decodable, Sendable {
        let httpRequests1dGroups: [Analytics.DailyGroup]
    }
}

private struct RUMVariables: Encodable, Sendable {
    let accountTag: String
    let since: String
    let until: String
    let limit: Int
}

private struct RUMPayload: Decodable, Sendable {
    let viewer: Viewer
    struct Viewer: Decodable, Sendable {
        let accounts: [AccountGroups]
    }
    struct AccountGroups: Decodable, Sendable {
        let rumPageloadEventsAdaptiveGroups: [Analytics.RUMHostDay]
    }
}

extension CloudflareClient {
    private static let dailyAnalyticsQuery = """
    query Viewer($zoneTag: String!, $since: String!, $until: String!, $limit: Int!) {
      viewer {
        zones(filter: { zoneTag: $zoneTag }) {
          httpRequests1dGroups(
            limit: $limit,
            filter: { date_geq: $since, date_leq: $until },
            orderBy: [date_ASC]
          ) {
            dimensions { date }
            sum { requests bytes threats cachedRequests }
          }
        }
      }
    }
    """

    /// Daily HTTP analytics for a zone over the given date range (inclusive).
    public func fetchDailyAnalytics(
        zoneTag: String,
        since: Date,
        until: Date,
        limit: Int = 30
    ) async throws -> [Analytics.DailyGroup] {
        let variables = AnalyticsVariables(
            zoneTag: zoneTag,
            since: Analytics.dateString(since),
            until: Analytics.dateString(until),
            limit: limit
        )
        let payload = try await sendGraphQL(
            query: Self.dailyAnalyticsQuery,
            variables: variables,
            decodingTo: AnalyticsPayload.self
        )
        return payload.viewer.zones.first?.httpRequests1dGroups ?? []
    }

    private static let webAnalyticsQuery = """
    query WebAnalytics($accountTag: String!, $since: String!, $until: String!, $limit: Int!) {
      viewer {
        accounts(filter: { accountTag: $accountTag }) {
          rumPageloadEventsAdaptiveGroups(
            limit: $limit,
            filter: { date_geq: $since, date_leq: $until },
            orderBy: [date_ASC]
          ) {
            count
            sum { visits }
            dimensions { date requestHost }
          }
        }
      }
    }
    """

    /// Web Analytics (RUM) page views & visits per (host, day) for the whole
    /// account over the date range. Group by host/day in the UI to break it down
    /// per site or aggregate. `limit` must cover hosts × days; 10000 is the max.
    public func fetchWebAnalyticsByHost(
        accountTag: String,
        since: Date,
        until: Date,
        limit: Int = 10000
    ) async throws -> [Analytics.RUMHostDay] {
        let variables = RUMVariables(
            accountTag: accountTag,
            since: Analytics.dateString(since),
            until: Analytics.dateString(until),
            limit: limit
        )
        let payload = try await sendGraphQL(
            query: Self.webAnalyticsQuery,
            variables: variables,
            decodingTo: RUMPayload.self
        )
        return payload.viewer.accounts.first?.rumPageloadEventsAdaptiveGroups ?? []
    }
}
