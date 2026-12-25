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

    // MARK: - Lists longer than a page

    /// Answers `/zones` like the API: `total` zones, `per_page` at a time.
    private func serveZones(total: Int, info: @escaping @Sendable (_ page: Int, _ pages: Int) -> String) {
        MockURLProtocol.requestHandler = { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            let page = Int(query.first { $0.name == "page" }!.value!)!
            let perPage = Int(query.first { $0.name == "per_page" }!.value!)!
            let ids = Array((0..<total).dropFirst((page - 1) * perPage).prefix(perPage))
            let zones = ids.map { #"{"id":"z\#($0)","name":"\#($0).com","status":"active"}"# }.joined(separator: ",")
            let info = info(page, (total + perPage - 1) / perPage)
            let json = #"{"success":true,"errors":[],"messages":[],"result":[\#(zones)],"result_info":\#(info)}"#
            return (.make(url: request.url!, status: 200), Data(json.utf8))
        }
    }

    /// "超過 50 個網域，或單一網域超過 100 筆紀錄時，後面的不會顯示": the 51st domain was
    /// missing from every list and from search, with nothing on screen to say so.
    func testRegression_fb20261225a_everyPageOfAListIsFetched() async throws {
        for total in [0, 1, 50, 51, 130] {
            serveZones(total: total) { #"{"page":\#($0),"per_page":50,"total_count":\#(total),"total_pages":\#($1)}"# }
            let zones = try await makeClient().sendAll(CFAPI.zones())
            XCTAssertEqual(zones.map(\.id), (0..<total).map { "z\($0)" }, "\(total) zones, in the API's order")
        }
    }

    /// Pages gives ten projects at a time and refuses to be asked for more, so its request
    /// carries no `per_page`; the eleventh project was missing from Compute and Web Analytics.
    func testRegression_fb20261225b_everyPagesProjectIsFetched() async throws {
        MockURLProtocol.requestHandler = { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems ?? []
            guard !query.contains(where: { $0.name == "per_page" }) else {
                return (.make(url: request.url!, status: 400), Data(#"{"success":false,"errors":[{"code":8000024,"message":"Invalid list options provided."}],"messages":[],"result":null}"#.utf8))
            }
            let page = Int(query.first { $0.name == "page" }?.value ?? "1")!
            let projects = (0..<23).dropFirst((page - 1) * 10).prefix(10)
                .map { #"{"id":"p\#($0)","name":"project-\#($0)"}"# }.joined(separator: ",")
            let json = #"{"success":true,"errors":[],"messages":[],"result":[\#(projects)],"result_info":{"page":\#(page),"per_page":10,"total_count":23,"total_pages":3}}"#
            return (.make(url: request.url!, status: 200), Data(json.utf8))
        }
        let projects = try await makeClient().sendAll(CFAPI.pagesProjects(accountID: "a"))
        XCTAssertEqual(projects.map(\.id), (0..<23).map { "p\($0)" })
    }

    /// `total_pages` is optional in the API reference.
    func testPageCountFallsBackToTheTotalCount() async throws {
        serveZones(total: 130) { page, _ in #"{"page":\#(page),"per_page":50,"total_count":130}"# }
        let zones = try await makeClient().sendAll(CFAPI.zones())
        XCTAssertEqual(zones.count, 130)
    }

    /// A record added while the pages load moves the last row of one page to the
    /// top of the next; a list with the same id twice breaks the views.
    func testARowOnTwoPagesIsKeptOnce() async throws {
        MockURLProtocol.requestHandler = { request in
            let ids = request.url!.query!.contains("page=1&") ? ["a", "b"] : ["b", "c"]
            let zones = ids.map { #"{"id":"\#($0)","name":"\#($0)","status":"active"}"# }.joined(separator: ",")
            let json = #"{"success":true,"result":[\#(zones)],"result_info":{"page":1,"total_pages":2}}"#
            return (.make(url: request.url!, status: 200), Data(json.utf8))
        }
        let zones = try await makeClient().sendAll(CFAPI.zones(perPage: 2))
        XCTAssertEqual(zones.map(\.id), ["a", "b", "c"])
    }

    /// Half a list looks like a whole one, so a page that fails fails the load.
    func testAFailedPageFailsTheList() async throws {
        MockURLProtocol.requestHandler = { request in
            if request.url!.query!.contains("page=2&") { return (.make(url: request.url!, status: 502), Data()) }
            let json = #"{"success":true,"result":[{"id":"a","name":"a","status":"active"}],"result_info":{"page":1,"total_pages":3}}"#
            return (.make(url: request.url!, status: 200), Data(json.utf8))
        }
        do {
            _ = try await makeClient().sendAll(CFAPI.zones())
            XCTFail("Expected failure")
        } catch let error as CloudflareKit.CFError {
            guard case .http(let status) = error else { return XCTFail("Expected .http, got \(error)") }
            XCTAssertEqual(status, 502)
        }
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
