import SwiftUI
import CloudflareKit

@MainActor
@Observable
final class ZonesViewModel {
    var state: LoadState<[Zone]> = .idle
    private let client: CloudflareClient

    init(client: CloudflareClient) { self.client = client }

    func load() async {
        if case .loaded = state {} else { state = .loading }
        do {
            state = .loaded(try await client.send(CFAPI.zones(perPage: 50)))
        } catch {
            state = .failed(LoadFailure(error))
        }
    }
}

/// DNS section root: lists the account's zones (domains) and drills into records.
struct ZonesView: View {
    @Environment(AppState.self) private var appState
    @State private var model: ZonesViewModel?
    @State private var query = ""

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("DNS")
                .searchable(text: $query, prompt: "Search domains")
                .refreshable { await model?.load() }
                .navigationDestination(for: Zone.self) { DNSRecordsView(zone: $0) }
        }
        .task {
            guard model == nil, let client = appState.client else { return }
            let viewModel = ZonesViewModel(client: client)
            model = viewModel
            await viewModel.load()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model?.state {
        case .loaded(let zones):
            let filtered = zones.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            if filtered.isEmpty {
                ContentUnavailableView("No domains", systemImage: "globe",
                                       description: Text("No zones match your search."))
            } else {
                List(filtered) { zone in
                    NavigationLink(value: zone) { ZoneRow(zone: zone) }
                }
            }
        case .failed(let failure):
            ErrorStateView(message: failure.message,
                           requiredPermission: failure.isAuthError ? "Zone · Read" : nil) {
                Task { await model?.load() }
            }
        case .loading, .idle, .none:
            LoadingStateView()
        }
    }
}

private struct ZoneRow: View {
    let zone: Zone

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(zone.name).font(.body.weight(.medium))
                Text(zone.status.capitalized).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Circle()
                .fill(zone.status == "active" ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
        }
    }
}
