import XCTest
@testable import CloudflareKit

final class ModelsTests: XCTestCase {

    private let decoder = JSONDecoder()

    // MARK: - DNS decoding

    func testDNSRecordDecodesAllFields() throws {
        let json = """
        { "id": "r1", "type": "MX", "name": "example.com", "content": "mail.example.com",
          "ttl": 3600, "proxied": false, "proxiable": false, "comment": "primary", "priority": 10 }
        """
        let record = try decoder.decode(DNSRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.type, "MX")
        XCTAssertEqual(record.priority, 10)
        XCTAssertEqual(record.comment, "primary")
        XCTAssertFalse(record.isAutomaticTTL)
        XCTAssertEqual(record.recordType, .mx)
    }

    func testDNSRecordAutomaticTTL() throws {
        let json = #"{ "id": "r2", "type": "A", "name": "@", "content": "1.2.3.4", "ttl": 1, "proxied": true }"#
        let record = try decoder.decode(DNSRecord.self, from: Data(json.utf8))
        XCTAssertTrue(record.isAutomaticTTL)
        XCTAssertEqual(record.proxied, true)
        XCTAssertNil(record.priority)
    }

    // MARK: - DNS input encoding

    func testInputOmitsNilOptionals() throws {
        let input = DNSRecordInput(type: "TXT", name: "@", content: "hello", ttl: 1)
        let object = try encodeToObject(input)
        XCTAssertEqual(object["type"] as? String, "TXT")
        XCTAssertEqual(object["ttl"] as? Int, 1)
        XCTAssertNil(object["proxied"], "nil optionals must be omitted, not encoded as null")
        XCTAssertNil(object["priority"])
        XCTAssertNil(object["comment"])
    }

    func testInputEncodesExplicitFalseAndPriority() throws {
        let input = DNSRecordInput(type: "MX", name: "@", content: "mail", ttl: 3600, proxied: false, priority: 20)
        let object = try encodeToObject(input)
        XCTAssertEqual(object["proxied"] as? Bool, false)
        XCTAssertEqual(object["priority"] as? Int, 20)
    }

    // MARK: - Pagination

    func testResultInfoHasNextPage() throws {
        let more = try decoder.decode(CFResultInfo.self, from: Data(#"{"page":1,"total_pages":3}"#.utf8))
        XCTAssertTrue(more.hasNextPage)
        let last = try decoder.decode(CFResultInfo.self, from: Data(#"{"page":3,"total_pages":3}"#.utf8))
        XCTAssertFalse(last.hasNextPage)
    }

    // MARK: - Type helpers

    func testRecordTypeHelpers() {
        XCTAssertTrue(DNSRecordType.cname.isProxyable)
        XCTAssertFalse(DNSRecordType.txt.isProxyable)
        XCTAssertTrue(DNSRecordType.mx.needsPriority)
        XCTAssertFalse(DNSRecordType.a.needsPriority)
        XCTAssertEqual(DNSRecordType.editable, [.a, .aaaa, .cname, .txt, .mx])
        XCTAssertFalse(DNSRecordType.editable.contains(.srv))
    }

    func testTokenStatusIsActive() throws {
        let active = try decoder.decode(TokenStatus.self, from: Data(#"{"id":"t","status":"active"}"#.utf8))
        XCTAssertTrue(active.isActive)
        let disabled = try decoder.decode(TokenStatus.self, from: Data(#"{"id":"t","status":"disabled"}"#.utf8))
        XCTAssertFalse(disabled.isActive)
    }

    // MARK: - Web Analytics decoding

    func testRUMDailyGroupFlattensNestedShape() throws {
        let json = #"{ "count": 1234, "sum": { "visits": 567 }, "dimensions": { "date": "2026-06-28" } }"#
        let group = try decoder.decode(Analytics.RUMDailyGroup.self, from: Data(json.utf8))
        XCTAssertEqual(group.date, "2026-06-28")
        XCTAssertEqual(group.pageViews, 1234, "count maps to page views")
        XCTAssertEqual(group.visits, 567, "sum.visits maps to visits")
    }

    func testRUMHostDayFlattensHostAndMetrics() throws {
        let json = #"{ "count": 90, "sum": { "visits": 80 }, "dimensions": { "date": "2026-06-28", "requestHost": "rickylin.pages.dev" } }"#
        let row = try decoder.decode(Analytics.RUMHostDay.self, from: Data(json.utf8))
        XCTAssertEqual(row.date, "2026-06-28")
        XCTAssertEqual(row.host, "rickylin.pages.dev", "requestHost dimension is the readable site identifier")
        XCTAssertEqual(row.pageViews, 90)
        XCTAssertEqual(row.visits, 80)
    }

    // MARK: - Helpers

    private func encodeToObject(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
