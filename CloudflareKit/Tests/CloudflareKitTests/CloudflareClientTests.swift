import XCTest
@testable import CloudflareKit

final class CloudflareClientTests: XCTestCase {

    private func makeClient() -> CloudflareClient {
        CloudflareClient(token: "test-token", session: MockURLProtocol.makeSession())
    }

    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        MockURLProtocol.lastRequest = nil
        super.tearDown()
    }

    // MARK: - Success decoding

    func testZonesDecodesResultArray() async throws {
        let json = """
        {
          "success": true, "errors": [], "messages": [],
          "result": [
            { "id": "z1", "name": "example.com", "status": "active",
              "account": { "id": "a1", "name": "Acme" } },
            { "id": "z2", "name": "example.org", "status": "pending", "account": null }
          ],
          "result_info": { "page": 1, "per_page": 50, "count": 2, "total_count": 2, "total_pages": 1 }
        }
        """
        MockURLProtocol.requestHandler = { request in
            (.make(url: request.url!, status: 200), Data(json.utf8))
        }

        let zones = try await makeClient().send(CFAPI.zones())
        XCTAssertEqual(zones.map(\.name), ["example.com", "example.org"])
        XCTAssertEqual(zones.first?.account?.name, "Acme")
    }

    func testVerifyTokenActiveReturnsTrue() async throws {
        let json = """
        { "success": true, "errors": [], "messages": [],
          "result": { "id": "t1", "status": "active" } }
        """
        MockURLProtocol.requestHandler = { request in
            (.make(url: request.url!, status: 200), Data(json.utf8))
        }
        let active = try await makeClient().verifyToken()
        XCTAssertTrue(active)
    }

    // MARK: - Request shaping

    func testAuthorizationHeaderAndPathAreSet() async throws {
        let json = #"{ "success": true, "errors": [], "messages": [], "result": [] }"#
        MockURLProtocol.requestHandler = { request in
            (.make(url: request.url!, status: 200), Data(json.utf8))
        }

        _ = try await makeClient().send(CFAPI.dnsRecords(zoneID: "z1"))

        let captured = MockURLProtocol.lastRequest
        XCTAssertEqual(captured?.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
        XCTAssertEqual(captured?.url?.path, "/client/v4/zones/z1/dns_records")
        XCTAssertEqual(captured?.url?.query?.contains("per_page=100"), true)
    }

    // MARK: - Error mapping

    func testApiFailureMapsToAPIError() async throws {
        let json = """
        { "success": false,
          "errors": [{ "code": 10000, "message": "Authentication error" }],
          "messages": [], "result": null }
        """
        MockURLProtocol.requestHandler = { request in
            (.make(url: request.url!, status: 403), Data(json.utf8))
        }

        do {
            _ = try await makeClient().send(CFAPI.zones())
            XCTFail("Expected failure")
        } catch let error as CloudflareKit.CFError {
            XCTAssertTrue(error.isAuthenticationFailure)
            guard case .api(let errors) = error else { return XCTFail("Expected .api, got \(error)") }
            XCTAssertEqual(errors.first?.code, 10000)
        }
    }

    func testNonJSONErrorBodyMapsToHTTPError() async throws {
        MockURLProtocol.requestHandler = { request in
            (.make(url: request.url!, status: 502), Data("<html>Bad Gateway</html>".utf8))
        }
        do {
            _ = try await makeClient().send(CFAPI.zones())
            XCTFail("Expected failure")
        } catch let error as CloudflareKit.CFError {
            guard case .http(let status) = error else { return XCTFail("Expected .http, got \(error)") }
            XCTAssertEqual(status, 502)
        }
    }

    // MARK: - GraphQL analytics

    func testFetchDailyAnalyticsDecodesNestedGroups() async throws {
        let json = """
        {"data":{"viewer":{"zones":[{"httpRequests1dGroups":[
          {"dimensions":{"date":"2024-01-01"},"sum":{"requests":100,"bytes":2048,"threats":3,"cachedRequests":80}},
          {"dimensions":{"date":"2024-01-02"},"sum":{"requests":50,"bytes":1024,"threats":0,"cachedRequests":25}}
        ]}]}}}
        """
        MockURLProtocol.requestHandler = { request in
            (.make(url: request.url!, status: 200), Data(json.utf8))
        }
        let groups = try await makeClient().fetchDailyAnalytics(
            zoneTag: "z1",
            since: Date(timeIntervalSince1970: 0),
            until: Date(timeIntervalSince1970: 86_400))
        XCTAssertEqual(groups.map(\.date), ["2024-01-01", "2024-01-02"])
        XCTAssertEqual(groups.first?.requests, 100)
        XCTAssertEqual(groups.first?.cachedRequests, 80)
    }

    func testGraphQLErrorsMapToCFError() async throws {
        let json = #"{ "data": null, "errors": [{ "message": "zoneTag not found" }] }"#
        MockURLProtocol.requestHandler = { request in
            (.make(url: request.url!, status: 200), Data(json.utf8))
        }
        do {
            _ = try await makeClient().fetchDailyAnalytics(zoneTag: "bad", since: Date(), until: Date())
            XCTFail("Expected failure")
        } catch let error as CloudflareKit.CFError {
            guard case .graphQL(let messages) = error else { return XCTFail("Expected .graphQL, got \(error)") }
            XCTAssertEqual(messages.first, "zoneTag not found")
        }
    }

    // MARK: - Encoding

    func testDNSRecordInputEncodesProxiedAndType() throws {
        let input = DNSRecordInput(type: "A", name: "www.example.com", content: "1.2.3.4", ttl: 1, proxied: true)
        let data = try JSONEncoder().encode(input)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(object?["type"] as? String, "A")
        XCTAssertEqual(object?["content"] as? String, "1.2.3.4")
        XCTAssertEqual(object?["proxied"] as? Bool, true)
    }

    // MARK: - Account-scoped + date decoding

    func testPagesProjectsDecodeWithDate() async throws {
        let json = """
        {"success":true,"errors":[],"messages":[],"result":[
          {"id":"p1","name":"site","subdomain":"site.pages.dev","created_on":"2024-03-04T05:06:07Z"}
        ]}
        """
        MockURLProtocol.requestHandler = { request in
            (.make(url: request.url!, status: 200), Data(json.utf8))
        }
        let projects = try await makeClient().send(CFAPI.pagesProjects(accountID: "a1"))
        XCTAssertEqual(projects.first?.name, "site")
        XCTAssertNotNil(projects.first?.createdOn)
    }

    func testMissingResultMapsToError() async throws {
        let json = #"{ "success": true, "errors": [], "messages": [], "result": null }"#
        MockURLProtocol.requestHandler = { request in
            (.make(url: request.url!, status: 200), Data(json.utf8))
        }
        do {
            _ = try await makeClient().send(CFAPI.zones())
            XCTFail("Expected failure")
        } catch let error as CloudflareKit.CFError {
            guard case .missingResult = error else { return XCTFail("Expected .missingResult, got \(error)") }
        }
    }
}
