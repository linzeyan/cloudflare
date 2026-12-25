import SwiftUI
import UIKit
import CloudflareKit

@MainActor
@Observable
final class ComputeViewModel {
    var workers: LoadState<[WorkerScript]> = .idle
    var pages: LoadState<[PagesProject]> = .idle

    private let client: CloudflareClient
    private let accountID: String

    init(client: CloudflareClient, accountID: String) {
        self.client = client
        self.accountID = accountID
    }

    func load() async {
        async let workersTask: Void = loadWorkers()
        async let pagesTask: Void = loadPages()
        _ = await (workersTask, pagesTask)
    }

    private func loadWorkers() async {
        if case .loaded = workers {} else { workers = .loading }
        do {
            workers = .loaded(try await client.send(CFAPI.workerScripts(accountID: accountID)))
        } catch {
            workers = .failed(LoadFailure(error))
        }
    }

    private func loadPages() async {
        if case .loaded = pages {} else { pages = .loading }
        do {
            pages = .loaded(try await client.sendAll(CFAPI.pagesProjects(accountID: accountID)))
        } catch {
            pages = .failed(LoadFailure(error))
        }
    }
}

/// Read-only view of Workers scripts and Pages projects for the selected account.
struct ComputeView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL
    @State private var model: ComputeViewModel?
    /// The Pages project whose open/copy action sheet is showing.
    @State private var pageAction: PagesProject?

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    List {
                        workersSection(model)
                        pagesSection(model)
                    }
                    .refreshable { await model.load() }
                } else {
                    ContentUnavailableView("No account", systemImage: "person.crop.circle.badge.questionmark",
                                           description: Text("No Cloudflare account is available for this token."))
                }
            }
            .navigationTitle("Compute")
            .confirmationDialog(
                pageAction?.subdomain ?? "",
                isPresented: Binding(get: { pageAction != nil }, set: { if !$0 { pageAction = nil } }),
                titleVisibility: .visible
            ) {
                if let subdomain = pageAction?.subdomain, let url = URL(string: "https://\(subdomain)") {
                    Button("Open in browser") { openURL(url) }
                    Button("Copy domain") { UIPasteboard.general.string = subdomain }
                }
            }
        }
        .task { await setUpIfNeeded() }
    }

    @ViewBuilder
    private func workersSection(_ model: ComputeViewModel) -> some View {
        Section("Workers") {
            switch model.workers {
            case .loaded(let scripts):
                if scripts.isEmpty {
                    Text("No Workers scripts").foregroundStyle(.secondary)
                } else {
                    ForEach(scripts) { script in
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(script.id).font(.subheadline.weight(.medium)).lineLimit(1)
                                if let modified = script.modifiedOn {
                                    Text("Updated \(modified.formatted(.relative(presentation: .named)))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        } icon: {
                            Image(systemName: "bolt.fill").foregroundStyle(Color.accentColor)
                        }
                    }
                }
            case .failed(let failure):
                sectionError(failure, permission: "Account · Workers Scripts · Read")
            case .loading, .idle:
                ProgressView()
            }
        }
    }

    @ViewBuilder
    private func pagesSection(_ model: ComputeViewModel) -> some View {
        Section("Pages") {
            switch model.pages {
            case .loaded(let projects):
                if projects.isEmpty {
                    Text("No Pages projects").foregroundStyle(.secondary)
                } else {
                    ForEach(projects) { project in
                        pageRow(project)
                    }
                }
            case .failed(let failure):
                sectionError(failure, permission: "Account · Cloudflare Pages · Read")
            case .loading, .idle:
                ProgressView()
            }
        }
    }

    /// Inline error for a Compute section, naming the missing token permission
    /// when the failure was an auth/permission error.
    @ViewBuilder
    private func sectionError(_ failure: LoadFailure, permission: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(failure.message).font(.footnote).foregroundStyle(.red)
            if failure.isAuthError {
                Text("Needs the \(permission) permission on your token.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// A Pages project row. When it has a live subdomain the row becomes a button
    /// that opens an action sheet to open the site or copy its domain.
    @ViewBuilder
    private func pageRow(_ project: PagesProject) -> some View {
        let label = Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name).font(.subheadline.weight(.medium)).lineLimit(1)
                if let subdomain = project.subdomain {
                    Text(subdomain).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        } icon: {
            Image(systemName: "doc.richtext").foregroundStyle(Color.accentColor)
        }

        if project.subdomain != nil {
            Button { pageAction = project } label: {
                HStack {
                    label
                    Spacer(minLength: 8)
                    Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
        } else {
            label
        }
    }

    private func setUpIfNeeded() async {
        await appState.loadAccountsIfNeeded()
        guard model == nil,
              let client = appState.client,
              let accountID = appState.selectedAccountID else { return }
        let viewModel = ComputeViewModel(client: client, accountID: accountID)
        model = viewModel
        await viewModel.load()
    }
}
