import Foundation
import dnssd

// Live DNS lookups through the *system* resolver.
//
// `DNSServiceQueryRecord` goes to mDNSResponder, which is the one path every
// name on the device takes: a VPN's pushed DNS, a Pi-hole handed out by DHCP, an
// encrypted-DNS profile, the ISP's servers. That is the whole point of this
// screen — "what does *my* network answer" — so neither `getaddrinfo` (which
// exposes only final addresses, no CNAME or TTL) nor a DoH call to a public
// resolver (which bypasses local DNS entirely) would answer the question.

// MARK: - Answers

/// One resource record from a live answer.
public struct DNSAnswer: Sendable, Equatable, Identifiable {
    /// Owner name, without the trailing root dot.
    public let name: String
    /// Mnemonic type (`A`, `CNAME`, …), or `TYPE<n>` for anything unmapped.
    public let type: String
    public let ttl: Int
    /// Record data in presentation format, minus the trailing root dot.
    public let data: String

    public var id: String { "\(name)|\(type)|\(data)" }
}

/// The outcome of one live lookup.
public struct DNSLookup: Sendable, Equatable {
    /// Answer records in resolution order, so a CNAME hop precedes the addresses
    /// it lands on. Empty means the resolver had nothing for this name and type.
    public let answers: [DNSAnswer]
}

public enum DNSResolveError: Error, Sendable {
    /// The resolver did not answer in time — usually no route to the DNS server.
    case timedOut
    /// The app has no query type for this record type.
    case unsupportedType(String)
    /// mDNSResponder refused or failed the query.
    case failed(code: Int32)
}

extension DNSResolveError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .timedOut:
            return "The DNS server did not answer in time."
        case .unsupportedType(let type):
            return "\(type) records cannot be looked up."
        case .failed(let code):
            return "The lookup failed (\(code))."
        }
    }
}

// MARK: - Resolver

public struct SystemDNSResolver: Sendable {
    /// Long enough to survive a slow VPN link, short enough that a dead resolver
    /// does not hold a row's spinner forever.
    public static let defaultTimeout: TimeInterval = 5

    private let timeout: TimeInterval

    public init(timeout: TimeInterval = SystemDNSResolver.defaultTimeout) {
        self.timeout = timeout
    }

    public func resolve(name: String, type: String) async throws -> DNSLookup {
        guard let rrtype = DNSAnswer.rrtype(for: type) else {
            throw DNSResolveError.unsupportedType(type)
        }
        let query = DNSQuery(name: name, rrtype: rrtype, timeout: timeout)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                query.start(continuation)
            }
        } onCancel: {
            query.cancel()
        }
    }
}

/// One in-flight `DNSServiceQueryRecord`.
///
/// Every field is touched only on `queue`, which is also the queue mDNSResponder
/// delivers callbacks on (`DNSServiceSetDispatchQueue`), so the class needs no
/// lock despite being reachable from a C callback.
private final class DNSQuery: @unchecked Sendable {
    private let name: String
    private let rrtype: UInt16
    private let timeout: TimeInterval
    private let queue = DispatchQueue(label: "com.zeyanlin.simplecf.dns-query")

    private var sdRef: DNSServiceRef?
    private var answers: [DNSAnswer] = []
    private var continuation: CheckedContinuation<DNSLookup, Error>?
    private var timeoutWork: DispatchWorkItem?
    /// The +1 that keeps `self` alive for as long as C holds a pointer to it.
    private var selfReference: Unmanaged<DNSQuery>?

    init(name: String, rrtype: UInt16, timeout: TimeInterval) {
        self.name = name
        self.rrtype = rrtype
        self.timeout = timeout
    }

    func start(_ continuation: CheckedContinuation<DNSLookup, Error>) {
        queue.async {
            guard self.continuation == nil, self.selfReference == nil else {
                // Cancelled before it started.
                continuation.resume(throwing: CancellationError())
                return
            }
            self.continuation = continuation

            let reference = Unmanaged.passRetained(self)
            self.selfReference = reference

            var ref: DNSServiceRef?
            let status = DNSServiceQueryRecord(
                &ref,
                // Intermediates are the CNAME hops on the way to the answer —
                // without this flag the alias chain never reaches the UI.
                DNSServiceFlags(kDNSServiceFlagsReturnIntermediates),
                UInt32(kDNSServiceInterfaceIndexAny),
                self.name,
                self.rrtype,
                UInt16(kDNSServiceClass_IN),
                DNSQuery.reply,
                reference.toOpaque()
            )
            guard Int(status) == kDNSServiceErr_NoError, let ref else {
                self.finish(.failure(DNSResolveError.failed(code: status)))
                return
            }
            self.sdRef = ref
            DNSServiceSetDispatchQueue(ref, self.queue)

            let work = DispatchWorkItem { [weak self] in
                self?.finish(.failure(DNSResolveError.timedOut))
            }
            self.timeoutWork = work
            self.queue.asyncAfter(deadline: .now() + self.timeout, execute: work)
        }
    }

    func cancel() {
        queue.async { self.finish(.failure(CancellationError())) }
    }

    /// C callbacks cannot capture context, so the query is passed through the
    /// `context` pointer and recovered here.
    private static let reply: DNSServiceQueryRecordReply = { _, flags, _, errorCode, fullname, rrtype, _, rdlen, rdata, ttl, context in
        guard let context else { return }
        Unmanaged<DNSQuery>.fromOpaque(context).takeUnretainedValue().handle(
            flags: flags,
            errorCode: errorCode,
            fullname: fullname.map { String(cString: $0) } ?? "",
            rrtype: rrtype,
            rdata: rdata.map { UnsafeRawBufferPointer(start: $0, count: Int(rdlen)) },
            ttl: ttl
        )
    }

    private func handle(
        flags: DNSServiceFlags,
        errorCode: DNSServiceErrorType,
        fullname: String,
        rrtype: UInt16,
        rdata: UnsafeRawBufferPointer?,
        ttl: UInt32
    ) {
        // The `kDNSServiceErr_*` constants import as `Int`, the callback's code as `Int32`.
        switch Int(errorCode) {
        case kDNSServiceErr_NoError:
            if let rdata, let answer = DNSAnswer(name: fullname, rrtype: rrtype, ttl: ttl, rdata: rdata) {
                answers.append(answer)
            }
            // The batch is complete once mDNSResponder stops promising more.
            if flags & DNSServiceFlags(kDNSServiceFlagsMoreComing) == 0 {
                finish(.success(DNSLookup(answers: answers)))
            }
        case kDNSServiceErr_NoSuchRecord, kDNSServiceErr_NoSuchName:
            // No record of this type. Any CNAME hop on the way has already been
            // delivered, so the partial chain is still worth showing.
            finish(.success(DNSLookup(answers: answers)))
        case kDNSServiceErr_Timeout:
            finish(.failure(DNSResolveError.timedOut))
        default:
            finish(.failure(DNSResolveError.failed(code: errorCode)))
        }
    }

    /// Resumes the caller exactly once and tears the query down. Deallocating the
    /// service reference first guarantees no further callback can arrive.
    private func finish(_ result: Result<DNSLookup, Error>) {
        guard let continuation else { return }
        self.continuation = nil

        timeoutWork?.cancel()
        timeoutWork = nil
        if let sdRef {
            DNSServiceRefDeallocate(sdRef)
            self.sdRef = nil
        }

        let reference = selfReference
        selfReference = nil
        continuation.resume(with: result)
        // Last statement: this may be the release that deallocates `self`.
        reference?.release()
    }
}

// MARK: - Resource record decoding

extension DNSAnswer {
    /// Builds an answer from the raw resource-record data mDNSResponder hands
    /// back. Returns nil when the rdata does not parse, so a garbled record is
    /// dropped rather than shown.
    init?(name: String, rrtype: UInt16, ttl: UInt32, rdata: UnsafeRawBufferPointer) {
        guard let data = DNSAnswer.presentation(rrtype: rrtype, rdata: rdata) else { return nil }
        self.name = DNSAnswer.stripRootDot(name)
        self.type = DNSAnswer.mnemonic(for: Int(rrtype))
        self.ttl = Int(ttl)
        self.data = data
    }

    /// Renders rdata the way `dig` would print it, so the value can be compared
    /// against what Cloudflare stores in the record's `content`.
    static func presentation(rrtype: UInt16, rdata: UnsafeRawBufferPointer) -> String? {
        switch Int(rrtype) {
        case kDNSServiceType_A:
            return address(rdata, family: AF_INET, length: 4)
        case kDNSServiceType_AAAA:
            return address(rdata, family: AF_INET6, length: 16)
        case kDNSServiceType_CNAME, kDNSServiceType_NS, kDNSServiceType_PTR:
            return domainName(rdata, at: 0)?.value
        case kDNSServiceType_MX:
            guard rdata.count > 2, let exchange = domainName(rdata, at: 2)?.value else { return nil }
            return "\(integer(rdata, at: 0)) \(exchange)"
        case kDNSServiceType_TXT:
            return text(rdata)
        case kDNSServiceType_SRV:
            guard rdata.count > 6, let target = domainName(rdata, at: 6)?.value else { return nil }
            return "\(integer(rdata, at: 0)) \(integer(rdata, at: 2)) \(integer(rdata, at: 4)) \(target)"
        case DNSAnswer.caaType:
            // flags(1) + tag length(1) + tag + value, per RFC 8659.
            guard rdata.count > 2 else { return nil }
            let tagLength = Int(rdata[1])
            guard rdata.count >= 2 + tagLength else { return nil }
            let tag = String(decoding: rdata[2..<(2 + tagLength)], as: UTF8.self)
            let value = String(decoding: rdata[(2 + tagLength)...], as: UTF8.self)
            return "\(rdata[0]) \(tag) \"\(value)\""
        default:
            return rdata.map { String(format: "%02x", $0) }.joined()
        }
    }

    private static func address(_ rdata: UnsafeRawBufferPointer, family: Int32, length: Int) -> String? {
        guard rdata.count == length, let base = rdata.baseAddress else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(family, base, &buffer, socklen_t(INET6_ADDRSTRLEN)) != nil else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Reads a wire-format domain name. Compression pointers are refused: they
    /// only resolve against a whole DNS message, and `dns_sd` hands over
    /// standalone rdata.
    private static func domainName(_ rdata: UnsafeRawBufferPointer, at start: Int) -> (value: String, next: Int)? {
        var labels: [String] = []
        var index = start
        while index < rdata.count {
            let length = Int(rdata[index])
            if length == 0 { return (labels.joined(separator: "."), index + 1) }
            guard length < 0xC0, index + 1 + length <= rdata.count else { return nil }
            labels.append(String(decoding: rdata[(index + 1)..<(index + 1 + length)], as: UTF8.self))
            index += 1 + length
        }
        return nil
    }

    /// TXT rdata is one or more length-prefixed chunks; the value is their
    /// concatenation, which is what Cloudflare stores unchunked.
    private static func text(_ rdata: UnsafeRawBufferPointer) -> String? {
        var parts: [String] = []
        var index = 0
        while index < rdata.count {
            let length = Int(rdata[index])
            guard index + 1 + length <= rdata.count else { return nil }
            parts.append(String(decoding: rdata[(index + 1)..<(index + 1 + length)], as: UTF8.self))
            index += 1 + length
        }
        return parts.joined()
    }

    private static func integer(_ rdata: UnsafeRawBufferPointer, at index: Int) -> UInt16 {
        UInt16(rdata[index]) << 8 | UInt16(rdata[index + 1])
    }

    /// `dnssd` has no constant for CAA.
    private static let caaType = 257

    /// RR type numbers the app can name. Anything else is shown as `TYPE<n>`,
    /// the standard presentation for an unknown type (RFC 3597).
    private static let mnemonics: [Int: String] = [
        kDNSServiceType_A: "A",
        kDNSServiceType_NS: "NS",
        kDNSServiceType_CNAME: "CNAME",
        kDNSServiceType_SOA: "SOA",
        kDNSServiceType_PTR: "PTR",
        kDNSServiceType_MX: "MX",
        kDNSServiceType_TXT: "TXT",
        kDNSServiceType_AAAA: "AAAA",
        kDNSServiceType_SRV: "SRV",
        caaType: "CAA",
    ]

    static func mnemonic(for type: Int) -> String {
        mnemonics[type] ?? "TYPE\(type)"
    }

    static func rrtype(for mnemonic: String) -> UInt16? {
        let wanted = mnemonic.uppercased()
        guard let entry = mnemonics.first(where: { $0.value == wanted }) else { return nil }
        return UInt16(entry.key)
    }
}

// MARK: - Propagation check

/// How a live answer compares with the record configured in Cloudflare.
public enum DNSPropagationStatus: Sendable, Equatable {
    /// The resolver returned the configured value — the change is live here.
    case matched
    /// The resolver answered, but with something else: still propagating, or a
    /// cached answer somewhere between this device and the authoritative server.
    case mismatch
    /// Nothing answered for this name and type.
    case notFound
    /// Proxied records resolve to Cloudflare's edge, so the origin value they
    /// hide cannot be compared.
    case proxied
}

extension DNSRecord {
    /// Query type to use when checking this record live.
    ///
    /// CNAMEs are looked up as `A` so the resolver returns the whole chain — the
    /// CNAME hop *and* the addresses it lands on. That is also the only thing a
    /// proxied CNAME resolves to, since Cloudflare flattens it at the edge.
    public var lookupType: String {
        recordType == .cname ? DNSRecordType.a.rawValue : type.uppercased()
    }
}

extension DNSLookup {
    public func propagationStatus(for record: DNSRecord) -> DNSPropagationStatus {
        guard !answers.isEmpty else { return .notFound }
        if record.proxied == true { return .proxied }
        return answers.contains { $0.matches(record) } ? .matched : .mismatch
    }
}

extension DNSAnswer {
    /// True when this answer carries the record's configured value.
    ///
    /// Comparison is case-insensitive and absorbs the presentation gap between
    /// the Cloudflare API and the DNS wire format: trailing root dots, TXT
    /// quoting, and the MX preference Cloudflare keeps in its own field rather
    /// than in `content`.
    func matches(_ record: DNSRecord) -> Bool {
        guard type == record.type.uppercased() else { return false }
        guard record.recordType == .mx else {
            return DNSAnswer.normalized(data) == DNSAnswer.normalized(record.content)
        }
        let parts = data.split(separator: " ", maxSplits: 1)
        guard parts.count == 2 else { return false }
        if let priority = record.priority, Int(parts[0]) != priority { return false }
        return DNSAnswer.normalized(String(parts[1])) == DNSAnswer.normalized(record.content)
    }

    static func normalized(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespaces).lowercased()
        // Cloudflare's stored TXT content sometimes keeps the quotes the user
        // pasted; the wire value never has them.
        if text.hasPrefix("\"") && text.hasSuffix("\"") && text.count > 1 {
            text = String(text.dropFirst().dropLast())
        }
        return stripRootDot(text)
    }

    static func stripRootDot(_ value: String) -> String {
        value.count > 1 && value.hasSuffix(".") ? String(value.dropLast()) : value
    }
}
