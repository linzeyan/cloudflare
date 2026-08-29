import XCTest
import dnssd
@testable import CloudflareKit

final class DiagnosticsTests: XCTestCase {

    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        MockURLProtocol.lastRequest = nil
        super.tearDown()
    }

    /// `DNSRecord` is decode-only, so tests build one the way the API delivers it.
    private func makeRecord(
        type: String,
        name: String,
        content: String,
        proxied: Bool? = nil,
        priority: Int? = nil
    ) throws -> DNSRecord {
        let json = """
        { "id": "r1", "type": "\(type)", "name": "\(name)", "content": "\(content)",
          "ttl": 1, "proxied": \(proxied.map(String.init) ?? "null"), "proxiable": true,
          "comment": null, "priority": \(priority.map(String.init) ?? "null") }
        """
        return try JSONDecoder().decode(DNSRecord.self, from: Data(json.utf8))
    }

    /// Renders rdata the way mDNSResponder hands it over: a raw byte buffer.
    private func presentation(_ rrtype: Int, _ bytes: [UInt8]) -> String? {
        bytes.withUnsafeBytes { DNSAnswer.presentation(rrtype: UInt16(rrtype), rdata: $0) }
    }

    /// Encodes a domain name in wire format (length-prefixed labels, root byte).
    private func wireName(_ name: String) -> [UInt8] {
        var bytes: [UInt8] = []
        for label in name.split(separator: ".") {
            bytes.append(UInt8(label.utf8.count))
            bytes.append(contentsOf: Array(label.utf8))
        }
        bytes.append(0)
        return bytes
    }

    // MARK: - Public IP

    func testTraceBodyParsesAddressAndEdge() async throws {
        let body = """
        fl=123abc
        h=www.cloudflare.com
        ip=203.0.113.9
        ts=1751200000.1
        colo=TPE
        loc=TW
        warp=off
        """
        MockURLProtocol.requestHandler = { request in
            (.make(url: request.url!, status: 200), Data(body.utf8))
        }

        let info = try await PublicIPClient(session: MockURLProtocol.makeSession()).fetch()
        XCTAssertEqual(info.ip, "203.0.113.9")
        XCTAssertEqual(info.colo, "TPE")
        XCTAssertEqual(info.country, "TW")
        XCTAssertFalse(info.isWARP)
        XCTAssertFalse(info.isIPv6)
    }

    func testTraceBodyDetectsIPv6AndWARP() throws {
        let info = try XCTUnwrap(PublicIPInfo(trace: "ip=2001:db8::1\nwarp=plus\n"))
        XCTAssertTrue(info.isIPv6)
        XCTAssertTrue(info.isWARP)
        XCTAssertNil(info.colo)
    }

    /// A body without `ip` carries nothing the screen can show, so it is an error
    /// rather than a half-filled result.
    func testTraceWithoutAddressFails() async throws {
        MockURLProtocol.requestHandler = { request in
            (.make(url: request.url!, status: 200), Data("colo=TPE\n".utf8))
        }
        do {
            _ = try await PublicIPClient(session: MockURLProtocol.makeSession()).fetch()
            XCTFail("Expected failure")
        } catch let error as CloudflareKit.CFError {
            guard case .missingResult = error else { return XCTFail("Expected .missingResult, got \(error)") }
        }
    }

    // MARK: - Resource record decoding

    func testAddressRecordsDecodeToPresentationForm() throws {
        XCTAssertEqual(presentation(kDNSServiceType_A, [192, 0, 2, 10]), "192.0.2.10")
        let v6: [UInt8] = [0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x01]
        XCTAssertEqual(presentation(kDNSServiceType_AAAA, v6), "2001:db8::1")
    }

    /// The wrong rdata length must not be rendered as a plausible address.
    func testTruncatedAddressIsRejected() throws {
        XCTAssertNil(presentation(kDNSServiceType_A, [192, 0, 2]))
    }

    func testCNAMEDecodesWireFormatName() throws {
        XCTAssertEqual(presentation(kDNSServiceType_CNAME, wireName("target.example.net")),
                       "target.example.net")
    }

    /// A compression pointer only resolves against a whole DNS message, which
    /// standalone rdata is not — decoding one would yield a bogus name.
    func testCompressedNameIsRefused() throws {
        XCTAssertNil(presentation(kDNSServiceType_CNAME, [0xC0, 0x0C]))
    }

    func testMXDecodesPreferenceAndExchange() throws {
        XCTAssertEqual(presentation(kDNSServiceType_MX, [0, 10] + wireName("mail.example.net")),
                       "10 mail.example.net")
    }

    func testSRVDecodesAllFourFields() throws {
        let rdata: [UInt8] = [0, 1, 0, 5, 0x01, 0xBB] + wireName("sip.example.net")
        XCTAssertEqual(presentation(kDNSServiceType_SRV, rdata), "1 5 443 sip.example.net")
    }

    /// TXT rdata is length-prefixed chunks; DNS defines the value as their
    /// concatenation, which is how Cloudflare stores it.
    func testTXTChunksAreConcatenated() throws {
        let rdata: [UInt8] = [20] + Array("v=spf1 include:_spf.".utf8)
            + [16] + Array("example.net ~all".utf8)
        XCTAssertEqual(presentation(kDNSServiceType_TXT, rdata), "v=spf1 include:_spf.example.net ~all")
    }

    func testCAADecodesFlagsTagAndValue() throws {
        let rdata: [UInt8] = [0, 5] + Array("issue".utf8) + Array("letsencrypt.org".utf8)
        XCTAssertEqual(presentation(257, rdata), "0 issue \"letsencrypt.org\"")
    }

    func testUnknownTypeFallsBackToHexAndRFC3597Name() throws {
        XCTAssertEqual(presentation(99, [0xde, 0xad]), "dead")
        XCTAssertEqual(DNSAnswer.mnemonic(for: 99), "TYPE99")
    }

    func testQueryTypesMapBothWays() throws {
        XCTAssertEqual(DNSAnswer.rrtype(for: "AAAA"), UInt16(kDNSServiceType_AAAA))
        XCTAssertEqual(DNSAnswer.rrtype(for: "caa"), 257)
        XCTAssertNil(DNSAnswer.rrtype(for: "NAPTR"))
    }

    // MARK: - Propagation status

    func testMatchIgnoresTrailingDotOnCNAME() throws {
        let record = try makeRecord(type: "CNAME", name: "www.example.com", content: "target.example.net")
        let lookup = DNSLookup(answers: [
            DNSAnswer(name: "www.example.com", type: "CNAME", ttl: 300, data: "target.example.net"),
            DNSAnswer(name: "target.example.net", type: "A", ttl: 60, data: "192.0.2.10"),
        ])
        XCTAssertEqual(lookup.propagationStatus(for: record), .matched)
    }

    func testStaleAnswerReportsMismatch() throws {
        let record = try makeRecord(type: "A", name: "api.example.com", content: "192.0.2.20")
        let lookup = DNSLookup(answers: [
            DNSAnswer(name: "api.example.com", type: "A", ttl: 300, data: "192.0.2.10"),
        ])
        XCTAssertEqual(lookup.propagationStatus(for: record), .mismatch)
    }

    func testEmptyAnswerReportsNotFound() throws {
        let record = try makeRecord(type: "A", name: "new.example.com", content: "192.0.2.20")
        XCTAssertEqual(DNSLookup(answers: []).propagationStatus(for: record), .notFound)
    }

    /// A proxied record resolves to Cloudflare's edge, never to the origin it
    /// stores — comparing the two would report every orange-cloud row as broken.
    func testProxiedRecordIsNotComparedAgainstItsOrigin() throws {
        let record = try makeRecord(type: "A", name: "www.example.com", content: "192.0.2.20", proxied: true)
        let lookup = DNSLookup(answers: [
            DNSAnswer(name: "www.example.com", type: "A", ttl: 300, data: "104.21.0.1"),
        ])
        XCTAssertEqual(lookup.propagationStatus(for: record), .proxied)
    }

    func testTXTMatchIgnoresQuotingStoredByCloudflare() throws {
        let record = try makeRecord(type: "TXT", name: "example.com",
                                    content: "\\\"v=spf1 include:_spf.example.net ~all\\\"")
        let lookup = DNSLookup(answers: [
            DNSAnswer(name: "example.com", type: "TXT", ttl: 300,
                      data: "v=spf1 include:_spf.example.net ~all"),
        ])
        XCTAssertEqual(lookup.propagationStatus(for: record), .matched)
    }

    func testMXMatchComparesPreferenceAndExchange() throws {
        let record = try makeRecord(type: "MX", name: "example.com", content: "mail.example.net", priority: 10)
        let matching = DNSLookup(answers: [
            DNSAnswer(name: "example.com", type: "MX", ttl: 300, data: "10 mail.example.net"),
        ])
        let wrongPreference = DNSLookup(answers: [
            DNSAnswer(name: "example.com", type: "MX", ttl: 300, data: "20 mail.example.net"),
        ])
        XCTAssertEqual(matching.propagationStatus(for: record), .matched)
        XCTAssertEqual(wrongPreference.propagationStatus(for: record), .mismatch)
    }

    /// CNAMEs are queried as `A` so the chain comes back whole; every other type
    /// is queried as itself.
    func testCNAMERecordIsLookedUpAsAddress() throws {
        XCTAssertEqual(try makeRecord(type: "CNAME", name: "www.example.com", content: "t.example.net").lookupType, "A")
        XCTAssertEqual(try makeRecord(type: "TXT", name: "example.com", content: "hello").lookupType, "TXT")
    }

    func testUnsupportedRecordTypeFailsBeforeQuerying() async throws {
        do {
            _ = try await SystemDNSResolver().resolve(name: "example.com", type: "NAPTR")
            XCTFail("Expected failure")
        } catch let error as DNSResolveError {
            guard case .unsupportedType(let type) = error else {
                return XCTFail("Expected .unsupportedType, got \(error)")
            }
            XCTAssertEqual(type, "NAPTR")
        }
    }
}
