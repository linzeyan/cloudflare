import Foundation

/// Factory namespace for typed Cloudflare endpoints.
///
/// Keeping endpoint construction here (rather than scattered call sites) makes
/// the API surface auditable in one place and keeps the factories pure/non-throwing.
public enum CFAPI {

    private static func pageQuery(page: Int, perPage: Int) -> [URLQueryItem] {
        [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "per_page", value: String(perPage)),
        ]
    }

    // MARK: Auth

    public static func verifyToken() -> CFRequest<TokenStatus> {
        CFRequest(method: .get, path: "/user/tokens/verify")
    }

    // MARK: Accounts & Zones

    public static func accounts(page: Int = 1, perPage: Int = 50) -> CFRequest<[Account]> {
        CFRequest(method: .get, path: "/accounts", query: pageQuery(page: page, perPage: perPage))
    }

    public static func zones(page: Int = 1, perPage: Int = 50) -> CFRequest<[Zone]> {
        CFRequest(method: .get, path: "/zones", query: pageQuery(page: page, perPage: perPage))
    }

    // MARK: DNS

    public static func dnsRecords(zoneID: String, page: Int = 1, perPage: Int = 100) -> CFRequest<[DNSRecord]> {
        CFRequest(
            method: .get,
            path: "/zones/\(zoneID)/dns_records",
            query: pageQuery(page: page, perPage: perPage)
        )
    }

    public static func createDNSRecord(zoneID: String, _ input: DNSRecordInput) -> CFRequest<DNSRecord> {
        CFRequest(method: .post, path: "/zones/\(zoneID)/dns_records", body: input)
    }

    public static func updateDNSRecord(zoneID: String, id: String, _ input: DNSRecordInput) -> CFRequest<DNSRecord> {
        CFRequest(method: .patch, path: "/zones/\(zoneID)/dns_records/\(id)", body: input)
    }

    public static func deleteDNSRecord(zoneID: String, id: String) -> CFRequest<DeleteResult> {
        CFRequest(method: .delete, path: "/zones/\(zoneID)/dns_records/\(id)")
    }

    // MARK: Compute (read-only)

    public static func workerScripts(accountID: String) -> CFRequest<[WorkerScript]> {
        CFRequest(method: .get, path: "/accounts/\(accountID)/workers/scripts")
    }

    public static func pagesProjects(accountID: String) -> CFRequest<[PagesProject]> {
        CFRequest(method: .get, path: "/accounts/\(accountID)/pages/projects")
    }
}
