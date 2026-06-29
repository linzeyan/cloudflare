import Foundation

// MARK: - Token

/// Result of `GET /user/tokens/verify`.
public struct TokenStatus: Decodable, Sendable {
    public let id: String
    public let status: String

    /// Cloudflare reports `"active"` for a usable token.
    public var isActive: Bool { status == "active" }
}

// MARK: - Account & Zone

public struct Account: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
}

public struct Zone: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let status: String
    public let account: AccountRef?

    public struct AccountRef: Decodable, Sendable, Hashable {
        public let id: String
        public let name: String
    }
}

// MARK: - DNS

/// Subset of DNS record types the editor exposes as a typed picker.
/// `content` semantics differ per type but the API treats it as a string.
public enum DNSRecordType: String, CaseIterable, Sendable, Codable {
    case a = "A"
    case aaaa = "AAAA"
    case cname = "CNAME"
    case txt = "TXT"
    case mx = "MX"
    case ns = "NS"
    case srv = "SRV"
    case caa = "CAA"

    /// Only proxyable record types should show the orange-cloud toggle.
    public var isProxyable: Bool {
        switch self {
        case .a, .aaaa, .cname: return true
        default: return false
        }
    }

    /// MX records carry a numeric priority alongside their content.
    public var needsPriority: Bool { self == .mx }

    /// Record types the in-app editor fully supports creating/editing.
    /// Others (NS/SRV/CAA) need structured payloads and are view/delete-only for now.
    public static let editable: [DNSRecordType] = [.a, .aaaa, .cname, .txt, .mx]
}

public struct DNSRecord: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let type: String
    public let name: String
    public let content: String
    public let ttl: Int
    public let proxied: Bool?
    public let proxiable: Bool?
    public let comment: String?
    public let priority: Int?

    /// `ttl == 1` is Cloudflare's sentinel for "Auto".
    public var isAutomaticTTL: Bool { ttl == 1 }

    public var recordType: DNSRecordType? { DNSRecordType(rawValue: type) }
}

/// Payload for create (`POST`) and update (`PATCH`) of a DNS record.
public struct DNSRecordInput: Encodable, Sendable {
    public var type: String
    public var name: String
    public var content: String
    public var ttl: Int
    public var proxied: Bool?
    public var priority: Int?
    public var comment: String?

    public init(
        type: String,
        name: String,
        content: String,
        ttl: Int = 1,
        proxied: Bool? = nil,
        priority: Int? = nil,
        comment: String? = nil
    ) {
        self.type = type
        self.name = name
        self.content = content
        self.ttl = ttl
        self.proxied = proxied
        self.priority = priority
        self.comment = comment
    }
}

/// Cloudflare returns `{ "id": ... }` for successful deletes.
public struct DeleteResult: Decodable, Sendable {
    public let id: String
}

// MARK: - Compute (read-only)

public struct WorkerScript: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let createdOn: Date?
    public let modifiedOn: Date?

    private enum CodingKeys: String, CodingKey {
        case id
        case createdOn = "created_on"
        case modifiedOn = "modified_on"
    }
}

public struct PagesProject: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let subdomain: String?
    public let createdOn: Date?

    private enum CodingKeys: String, CodingKey {
        case id, name, subdomain
        case createdOn = "created_on"
    }
}
