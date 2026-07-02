import SwiftUI
import CloudflareKit

@MainActor
@Observable
final class DNSRecordsViewModel {
    var state: LoadState<[DNSRecord]> = .idle
    var mutationError: String?

    let zone: Zone
    private let client: CloudflareClient

    init(zone: Zone, client: CloudflareClient) {
        self.zone = zone
        self.client = client
    }

    func load() async {
        if case .loaded = state {} else { state = .loading }
        do {
            state = .loaded(try await client.send(CFAPI.dnsRecords(zoneID: zone.id, perPage: 100)))
        } catch {
            state = .failed(LoadFailure(error))
        }
    }

    /// Returns true on success so the editor can dismiss itself.
    func save(_ input: DNSRecordInput, recordID: String?) async -> Bool {
        do {
            if let recordID {
                _ = try await client.send(CFAPI.updateDNSRecord(zoneID: zone.id, id: recordID, input))
            } else {
                _ = try await client.send(CFAPI.createDNSRecord(zoneID: zone.id, input))
            }
            await load()
            return true
        } catch {
            mutationError = error.userFacingMessage
            return false
        }
    }

    func delete(_ record: DNSRecord) async {
        do {
            _ = try await client.send(CFAPI.deleteDNSRecord(zoneID: zone.id, id: record.id))
            await load()
        } catch {
            mutationError = error.userFacingMessage
        }
    }
}

/// Lists a zone's DNS records with search, swipe-to-edit/delete, and an add button.
struct DNSRecordsView: View {
    @Environment(AppState.self) private var appState
    let zone: Zone

    @State private var model: DNSRecordsViewModel?
    @State private var query = ""
    @State private var editorMode: DNSRecordEditView.Mode?
    @State private var pendingDelete: DNSRecord?

    var body: some View {
        content
            .navigationTitle(zone.name)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search records")
            .refreshable { await model?.load() }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { editorMode = .create } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add record")
                }
            }
            .sheet(item: $editorMode) { mode in
                DNSRecordEditView(mode: mode) { input, recordID in
                    await model?.save(input, recordID: recordID) ?? false
                }
            }
            .confirmationDialog("Delete this record?",
                                isPresented: deleteDialogBinding,
                                titleVisibility: .visible,
                                presenting: pendingDelete) { record in
                Button("Delete \(record.type) record", role: .destructive) {
                    Task { await model?.delete(record) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Error", isPresented: mutationErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model?.mutationError ?? "")
            }
            .task {
                guard model == nil, let client = appState.client else { return }
                let viewModel = DNSRecordsViewModel(zone: zone, client: client)
                model = viewModel
                await viewModel.load()
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model?.state {
        case .loaded(let records):
            let filtered = filter(records)
            if filtered.isEmpty {
                ContentUnavailableView("No records", systemImage: "square.stack.3d.up",
                                       description: Text("Tap + to add a DNS record."))
            } else {
                List {
                    ForEach(filtered) { record in
                        Button { editorMode = .edit(record) } label: { DNSRecordRow(record: record) }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { pendingDelete = record } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                Button { editorMode = .edit(record) } label: {
                                    Label("Edit", systemImage: "pencil")
                                }
                                .tint(.blue)
                            }
                    }
                }
            }
        case .failed(let failure):
            ErrorStateView(message: failure.message,
                           requiredPermission: failure.isAuthError ? "Zone · DNS · Edit" : nil) {
                Task { await model?.load() }
            }
        case .loading, .idle, .none:
            LoadingStateView()
        }
    }

    private func filter(_ records: [DNSRecord]) -> [DNSRecord] {
        guard !query.isEmpty else { return records }
        return records.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.content.localizedCaseInsensitiveContains(query)
                || $0.type.localizedCaseInsensitiveContains(query)
        }
    }

    private var deleteDialogBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var mutationErrorBinding: Binding<Bool> {
        Binding(get: { model?.mutationError != nil }, set: { if !$0 { model?.mutationError = nil } })
    }
}

private struct DNSRecordRow: View {
    let record: DNSRecord

    var body: some View {
        HStack(spacing: 12) {
            Text(record.type)
                .font(.caption2.weight(.bold))
                .frame(width: 50)
                .padding(.vertical, 5)
                .background(.quaternary, in: Capsule())
            VStack(alignment: .leading, spacing: 2) {
                Text(record.name).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(record.content).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if record.proxied == true {
                Image(systemName: "shield.fill")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel("Proxied")
            }
        }
        .contentShape(Rectangle())
    }
}
