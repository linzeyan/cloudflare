import SwiftUI
import CloudflareKit

/// One configured name, with every record Cloudflare holds for it. The picker
/// works in names rather than zones because that is what a person checks after
/// an edit: `www.example.com`, not "everything in example.com".
struct NameEntry: Identifiable, Hashable, Sendable {
    let name: String
    let zoneName: String
    let records: [DNSRecord]

    var id: String { name }

    /// Record types on this name, de-duplicated in their configured order.
    var typeSummary: String {
        var seen: Set<String> = []
        return records.map(\.type).filter { seen.insert($0).inserted }.joined(separator: " · ")
    }
}

/// One row of the result list: a live answer for a configured record, or for a
/// bare name the user typed that Cloudflare knows nothing about.
struct LookupItem: Identifiable, Sendable {
    let name: String
    let record: DNSRecord?

    var id: String { record.map { "\(name)#\($0.id)" } ?? name }
    /// A name with no record behind it is checked as a plain address lookup.
    var queryType: String { record?.lookupType ?? DNSRecordType.a.rawValue }
    /// Badge text: the configured type, or the type being queried.
    var badge: String { record?.type ?? queryType }
}

@MainActor
@Observable
final class NetworkViewModel {
    var publicIP: LoadState<PublicIPInfo> = .idle
    /// Every name configured across the token's zones, for the picker.
    var names: LoadState<[NameEntry]> = .idle
    /// Names the user picked, in the order they picked them.
    var selectedNames: [String] = []

    private(set) var items: [LookupItem] = []
    private(set) var lookups: [String: LoadState<DNSLookup>] = [:]
    private(set) var isLookingUp = false

    /// Enough parallelism to keep a handful of names quick without dumping a
    /// burst of queries on a Pi-hole or a VPN link.
    private static let maxConcurrentLookups = 6
    nonisolated private static let maxConcurrentZones = 10

    private let client: CloudflareClient
    private let publicIPClient = PublicIPClient()
    private let resolver = SystemDNSResolver()

    init(client: CloudflareClient) { self.client = client }

    var loadedNames: [NameEntry] {
        if case .loaded(let entries) = names { return entries }
        return []
    }

    func loadPublicIP() async {
        publicIP = .loading
        do {
            publicIP = .loaded(try await publicIPClient.fetch())
        } catch {
            publicIP = .failed(LoadFailure(error))
        }
    }

    /// Builds the picker's name list from the Cloudflare API. Nothing is
    /// resolved here — opening the screen must not query anyone's DNS.
    func loadNames() async {
        if case .loaded = names {} else { names = .loading }
        do {
            let zones = try await client.sendAll(CFAPI.zones())
            names = .loaded(try await Self.collectNames(in: zones, using: client))
        } catch {
            names = .failed(LoadFailure(error))
        }
    }

    /// Results belong to the names they were fetched for, so changing the
    /// selection drops them rather than leaving stale rows on screen.
    func clearResults() {
        items = []
        lookups.removeAll()
    }

    /// Resolves the picked names against this device's DNS.
    func lookUp() async {
        guard !selectedNames.isEmpty, !isLookingUp else { return }
        isLookingUp = true
        defer { isLookingUp = false }

        let targets = makeItems()
        items = targets
        lookups = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, LoadState<DNSLookup>.loading) })
        await resolveAll(targets)
    }

    /// Expands each picked name into what to check: every record Cloudflare
    /// holds for it, or a single address query for a name it does not know.
    private func makeItems() -> [LookupItem] {
        let known = Dictionary(uniqueKeysWithValues: loadedNames.map { ($0.name, $0) })
        return selectedNames.flatMap { name -> [LookupItem] in
            guard let entry = known[name], !entry.records.isEmpty else {
                return [LookupItem(name: name, record: nil)]
            }
            return entry.records.map { LookupItem(name: name, record: $0) }
        }
    }

    /// Resolves a few at a time, storing each answer as it lands so the rows
    /// fill in progressively instead of all at the end.
    private func resolveAll(_ targets: [LookupItem]) async {
        let resolver = self.resolver
        var pending = targets.makeIterator()

        await withTaskGroup(of: (String, LoadState<DNSLookup>).self) { group in
            for _ in 0..<Self.maxConcurrentLookups {
                guard let item = pending.next() else { break }
                group.addTask { await Self.resolve(item, using: resolver) }
            }
            while let (id, state) = await group.next() {
                lookups[id] = state
                if let item = pending.next() {
                    group.addTask { await Self.resolve(item, using: resolver) }
                }
            }
        }
    }

    nonisolated private static func resolve(
        _ item: LookupItem,
        using resolver: SystemDNSResolver
    ) async -> (String, LoadState<DNSLookup>) {
        do {
            let lookup = try await resolver.resolve(name: item.name, type: item.queryType)
            return (item.id, .loaded(lookup))
        } catch {
            // Leaving the screen cancels the group; that is not a lookup failure.
            return (item.id, Task.isCancelled ? .idle : .failed(LoadFailure(error)))
        }
    }

    /// Fetches the zones' records a few zones at a time and groups them by name. A zone
    /// the token cannot read is skipped, but *every* zone failing is a token
    /// problem rather than an empty account, so that error is rethrown.
    nonisolated private static func collectNames(
        in zones: [Zone],
        using client: CloudflareClient
    ) async throws -> [NameEntry] {
        var byName: [String: (zone: String, records: [DNSRecord])] = [:]
        var firstFailure: Error?
        var succeeded = 0

        await withTaskGroup(of: (Zone, Result<[DNSRecord], Error>).self) { group in
            var pending = zones.makeIterator()
            func addNext() {
                guard let zone = pending.next() else { return }
                group.addTask {
                    do {
                        return (zone, .success(try await client.sendAll(CFAPI.dnsRecords(zoneID: zone.id))))
                    } catch {
                        return (zone, .failure(error))
                    }
                }
            }
            for _ in 0..<maxConcurrentZones { addNext() }
            while let (zone, result) = await group.next() {
                addNext()
                switch result {
                case .success(let records):
                    succeeded += 1
                    for record in records {
                        byName[record.name, default: (zone.name, [])].records.append(record)
                    }
                case .failure(let error):
                    if firstFailure == nil { firstFailure = error }
                }
            }
        }

        if succeeded == 0, let firstFailure { throw firstFailure }
        return byName
            .map { NameEntry(name: $0.key, zoneName: $0.value.zone, records: $0.value.records) }
            .sorted { $0.name < $1.name }
    }
}

/// Local network diagnostics: this device's public egress address, and — on
/// request — what this device's own DNS answers for the names you pick, so a
/// just-saved change can be checked against what the network actually sees.
struct NetworkView: View {
    @Environment(AppState.self) private var appState
    @State private var model: NetworkViewModel?
    @State private var showingChooser = false

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    content(model)
                } else {
                    LoadingStateView()
                }
            }
            .navigationTitle("Network")
        }
        .task {
            guard model == nil, let client = appState.client else { return }
            let viewModel = NetworkViewModel(client: client)
            model = viewModel
            async let ip: Void = viewModel.loadPublicIP()
            async let names: Void = viewModel.loadNames()
            _ = await (ip, names)
        }
    }

    private func content(_ model: NetworkViewModel) -> some View {
        @Bindable var model = model
        return List {
            publicIPSection(model)
            dnsSection(model)
        }
        .sheet(isPresented: $showingChooser) {
            NameChooserView(entries: model.loadedNames, selection: $model.selectedNames)
        }
        .onChange(of: model.selectedNames) { model.clearResults() }
    }

    // MARK: - Public IP

    @ViewBuilder
    private func publicIPSection(_ model: NetworkViewModel) -> some View {
        Section {
            switch model.publicIP {
            case .loaded(let info):
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.ip)
                            .font(.title3.weight(.semibold).monospaced())
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        Text(verbatim: edgeSummary(info))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Button {
                        Task { await model.loadPublicIP() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    // `.borderless` keeps the tap target on the glyph rather
                    // than turning the whole row into a button.
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Refresh public IP")
                }
            case .failed(let failure):
                InlineErrorRow(message: failure.message) {
                    Task { await model.loadPublicIP() }
                }
            case .loading, .idle:
                ProgressView()
            }
        } header: {
            Text("Public IP")
        } footer: {
            Text("Your device's egress address, as Cloudflare's edge sees it.")
        }
    }

    /// The non-address trace fields on one line. Every part is a code (protocol
    /// family, IATA colo, ISO country), so none of it is translatable.
    private func edgeSummary(_ info: PublicIPInfo) -> String {
        var parts = [info.isIPv6 ? "IPv6" : "IPv4"]
        if let colo = info.colo { parts.append(colo) }
        if let country = info.country { parts.append(country) }
        if info.isWARP { parts.append("WARP") }
        return parts.joined(separator: " · ")
    }

    // MARK: - DNS lookup

    @ViewBuilder
    private func dnsSection(_ model: NetworkViewModel) -> some View {
        Section {
            switch model.names {
            case .failed(let failure):
                InlineErrorRow(message: failure.message) { Task { await model.loadNames() } }
            case .loading, .idle:
                ProgressView()
            case .loaded:
                namePickerRow(model)
                lookUpButton(model)
                results(model)
            }
        } header: {
            Text("DNS lookup")
        } footer: {
            Text("Answers come from the DNS this device actually uses — your VPN, Pi-hole, or whatever the network hands out. Proxied records answer with Cloudflare edge addresses, not your origin.")
        }
    }

    private func namePickerRow(_ model: NetworkViewModel) -> some View {
        Button {
            showingChooser = true
        } label: {
            HStack {
                Text("Names")
                Spacer(minLength: 12)
                selectionSummary(model)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func selectionSummary(_ model: NetworkViewModel) -> some View {
        if let first = model.selectedNames.first {
            let extra = model.selectedNames.count - 1
            Text(verbatim: extra == 0 ? first : "\(first) +\(extra)")
        } else {
            Text("None")
        }
    }

    private func lookUpButton(_ model: NetworkViewModel) -> some View {
        Button {
            Task { await model.lookUp() }
        } label: {
            HStack {
                Spacer()
                if model.isLookingUp {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Look up", systemImage: "magnifyingglass")
                }
                Spacer()
            }
        }
        .disabled(model.selectedNames.isEmpty || model.isLookingUp)
    }

    @ViewBuilder
    private func results(_ model: NetworkViewModel) -> some View {
        if model.items.isEmpty {
            Text("Choose the names you want to check, then look them up.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            ForEach(model.items) { item in
                LookupRow(item: item, state: model.lookups[item.id] ?? .idle)
            }
        }
    }
}

// MARK: - Rows

/// One checked name: what Cloudflare has configured, above what this device
/// resolves.
private struct LookupRow: View {
    let item: LookupItem
    let state: LoadState<DNSLookup>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(item.badge)
                    .font(.caption2.weight(.bold))
                    .frame(width: 50)
                    .padding(.vertical, 5)
                    .background(.quaternary, in: Capsule())
                Text(item.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                status
            }
            if let record = item.record {
                Text(record.content)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            answers
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var status: some View {
        switch state {
        case .loaded(let lookup):
            // With no configured record there is nothing to compare against, so
            // only the empty answer is worth flagging.
            if let record = item.record {
                chip(lookup.propagationStatus(for: record))
            } else if lookup.answers.isEmpty {
                chip(.notFound)
            }
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(.orange)
        case .loading:
            ProgressView().controlSize(.mini)
        case .idle:
            EmptyView()
        }
    }

    private func chip(_ status: DNSPropagationStatus) -> some View {
        Label(status.label, systemImage: status.symbol)
            .font(.caption2.weight(.medium))
            .foregroundStyle(status.tint)
    }

    @ViewBuilder
    private var answers: some View {
        switch state {
        case .loaded(let lookup) where lookup.answers.isEmpty:
            Text("No answer from this device's resolver.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .loaded(let lookup):
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lookup.answers) { AnswerLine(answer: $0) }
            }
            .padding(.leading, 8)
        case .failed(let failure):
            Text(failure.message)
                .font(.caption2)
                .foregroundStyle(.orange)
                .lineLimit(2)
        case .loading, .idle:
            EmptyView()
        }
    }
}

/// One resource record from the live answer. CNAME hops are tinted so an alias
/// chain stands out from the addresses it ends at.
private struct AnswerLine: View {
    let answer: DNSAnswer

    private var isAlias: Bool { answer.type == "CNAME" }

    var body: some View {
        HStack(spacing: 6) {
            Text(answer.type)
                .font(.caption2.weight(.semibold).monospaced())
                .foregroundStyle(isAlias ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .frame(width: 42, alignment: .leading)
            Text(answer.data)
                .font(.caption.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            Text(verbatim: "\(answer.ttl)s")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }
}

/// Compact failure row for a section, where the full-page ``ErrorStateView``
/// would not fit.
struct InlineErrorRow: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("Retry", action: retry)
                .font(.footnote)
                .buttonStyle(.borderless)
        }
    }
}

extension DNSPropagationStatus {
    var label: LocalizedStringKey {
        switch self {
        case .matched: "Match"
        case .mismatch: "Differs"
        case .notFound: "Not found"
        case .proxied: "Proxied"
        }
    }

    var symbol: String {
        switch self {
        case .matched: "checkmark.circle.fill"
        case .mismatch: "exclamationmark.triangle.fill"
        case .notFound: "questionmark.circle"
        case .proxied: "shield.fill"
        }
    }

    var tint: Color {
        switch self {
        case .matched: .green
        case .mismatch: .orange
        case .notFound: .secondary
        case .proxied: Color.accentColor
        }
    }
}
