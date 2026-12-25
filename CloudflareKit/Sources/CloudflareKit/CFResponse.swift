import Foundation

/// The standard Cloudflare REST API v4 response envelope.
///
/// Every non-GraphQL endpoint wraps its payload as
/// `{ success, errors, messages, result, result_info }`.
public struct CFResponse<Result: Decodable & Sendable>: Decodable, Sendable {
    public let success: Bool
    public let errors: [CFAPIError]
    public let messages: [CFMessage]
    public let result: Result?
    public let resultInfo: CFResultInfo?

    private enum CodingKeys: String, CodingKey {
        case success, errors, messages, result
        case resultInfo = "result_info"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        success = try c.decodeIfPresent(Bool.self, forKey: .success) ?? false
        // `errors`/`messages` are occasionally absent on some endpoints; default to empty.
        errors = try c.decodeIfPresent([CFAPIError].self, forKey: .errors) ?? []
        messages = try c.decodeIfPresent([CFMessage].self, forKey: .messages) ?? []
        result = try c.decodeIfPresent(Result.self, forKey: .result)
        resultInfo = try c.decodeIfPresent(CFResultInfo.self, forKey: .resultInfo)
    }
}

/// A single error entry returned by the API (e.g. `{ "code": 10000, "message": "Authentication error" }`).
public struct CFAPIError: Decodable, Sendable, Hashable {
    public let code: Int
    public let message: String
}

public struct CFMessage: Decodable, Sendable, Hashable {
    public let code: Int?
    public let message: String?
}

/// Pagination metadata from `result_info`.
public struct CFResultInfo: Decodable, Sendable {
    public let page: Int?
    public let perPage: Int?
    public let count: Int?
    public let totalCount: Int?
    public let totalPages: Int?

    private enum CodingKeys: String, CodingKey {
        case page, count
        case perPage = "per_page"
        case totalCount = "total_count"
        case totalPages = "total_pages"
    }

    /// How many pages the list has; `total_pages` is optional in the API.
    public var pageCount: Int? {
        if let totalPages { return totalPages }
        guard let totalCount, let perPage, perPage > 0 else { return nil }
        return (totalCount + perPage - 1) / perPage
    }

    /// Whether more pages exist after the current one.
    public var hasNextPage: Bool {
        guard let page, let totalPages else { return false }
        return page < totalPages
    }
}
