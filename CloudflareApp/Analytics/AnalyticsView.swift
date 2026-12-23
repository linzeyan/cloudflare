import SwiftUI
import Charts
import CloudflareKit

@MainActor
@Observable
final class AnalyticsViewModel {
    /// Which dataset the screen is showing.
    enum Mode: String, CaseIterable, Identifiable {
        case traffic
        case web

        var id: String { rawValue }

        var label: LocalizedStringKey {
            switch self {
            case .traffic: "Traffic"
            case .web: "Web Analytics"
            }
        }
    }

    var mode: Mode = .traffic
    var rangeDays: Int = 7

    // Traffic (zone-level HTTP analytics)
    var zones: LoadState<[Zone]> = .idle
    var selectedZoneID: String?
    var data: LoadState<[Analytics.DailyGroup]> = .idle

    // Web Analytics (account-level RUM, grouped by host)
    var webRows: LoadState<[Analytics.RUMHostDay]> = .idle
    /// nil == all sites combined.
    var selectedHost: String?
    /// Pages subdomains, used to surface sites that have no traffic yet (Cloudflare
    /// auto-enables Web Analytics for Pages). Best-effort; fetched once.
    var pagesHosts: [String] = []
    private var pagesFetched = false

    private let client: CloudflareClient
    private let accountID: String?

    init(client: CloudflareClient, accountID: String?) {
        self.client = client
        self.accountID = accountID
    }

    /// Lazily loads the dataset for whichever mode just became active.
    func onModeChange() async {
        switch mode {
        case .traffic:
            if case .idle = zones { await loadZones() }
        case .web:
            if case .idle = webRows { await loadWeb() }
        }
    }

    /// Reloads the active mode after the date range changes.
    func reloadForRange() async {
        switch mode {
        case .traffic: await loadAnalytics()
        case .web: await loadWeb()
        }
    }

    private var dateRange: (since: Date, until: Date) {
        let until = Date()
        let since = Calendar.current.date(byAdding: .day, value: -(rangeDays - 1), to: until) ?? until
        return (since, until)
    }

    // MARK: Traffic

    func loadZones() async {
        if case .loaded = zones {} else { zones = .loading }
        do {
            let list = try await client.send(CFAPI.zones(perPage: 50))
            zones = .loaded(list)
            if selectedZoneID == nil { selectedZoneID = list.first?.id }
            await loadAnalytics()
        } catch {
            zones = .failed(LoadFailure(error))
        }
    }

    func loadAnalytics() async {
        guard let zoneID = selectedZoneID else { return }
        data = .loading
        let range = dateRange
        let days = rangeDays
        let result: LoadState<[Analytics.DailyGroup]>
        do {
            result = .loaded(try await client.fetchDailyAnalytics(
                zoneTag: zoneID, since: range.since, until: range.until, limit: days))
        } catch {
            result = .failed(LoadFailure(error))
        }
        guard zoneID == selectedZoneID, days == rangeDays else { return }
        data = result
    }

    // MARK: Web Analytics

    func loadWeb() async {
        guard let accountID else {
            webRows = .failed(LoadFailure(
                message: String(localized: "No Cloudflare account is available for this token.",
                                locale: AppLanguage.lookupLocale)))
            return
        }
        if case .loaded = webRows {} else { webRows = .loading }
        let range = dateRange
        let days = rangeDays
        // Pages list doesn't depend on the date range, so fetch it just once.
        if !pagesFetched {
            pagesHosts = await loadPagesHosts(accountID: accountID)
            pagesFetched = true
        }
        let result: LoadState<[Analytics.RUMHostDay]>
        do {
            result = .loaded(try await client.fetchWebAnalyticsByHost(
                accountTag: accountID, since: range.since, until: range.until))
        } catch {
            result = .failed(LoadFailure(error))
        }
        guard days == rangeDays else { return }
        webRows = result
    }

    /// Best-effort: the account's Pages subdomains. Returns [] if Pages isn't
    /// readable — the site list then just falls back to hosts with traffic.
    private func loadPagesHosts(accountID: String) async -> [String] {
        do {
            return try await client.send(CFAPI.pagesProjects(accountID: accountID))
                .compactMap(\.subdomain)
        } catch {
            return []
        }
    }

    // MARK: Derivations (Web)

    /// The site picker order: every host with traffic (most page views first),
    /// then any Pages site with no traffic yet (alphabetical), so the list mirrors
    /// the dashboard without needing the site-list permission.
    func siteList(rows: [Analytics.RUMHostDay]) -> [String] {
        var views: [String: Int] = [:]
        for row in rows { views[row.host, default: 0] += row.pageViews }
        for host in pagesHosts where views[host] == nil { views[host] = 0 }
        return views
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map(\.key)
    }

    /// Per-day series for the selected host (or all sites when `selectedHost` is nil).
    func dailySeries(in rows: [Analytics.RUMHostDay]) -> [Analytics.RUMDailyGroup] {
        let filtered = selectedHost.map { host in rows.filter { $0.host == host } } ?? rows
        var byDate: [String: (pv: Int, visits: Int)] = [:]
        for row in filtered {
            byDate[row.date, default: (0, 0)].pv += row.pageViews
            byDate[row.date, default: (0, 0)].visits += row.visits
        }
        return byDate
            .map { Analytics.RUMDailyGroup(date: $0.key, pageViews: $0.value.pv, visits: $0.value.visits) }
            .sorted { $0.date < $1.date }
    }
}

/// Analytics screen with two modes: per-zone HTTP traffic and account Web Analytics.
struct AnalyticsView: View {
    @Environment(AppState.self) private var appState
    @State private var model: AnalyticsViewModel?

    // The exact token permission each mode needs, named for the error hint.
    private static let trafficPermission = "Zone · Analytics · Read"
    private static let webPermission = "Account · Analytics · Read"

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    content(model)
                } else {
                    LoadingStateView()
                }
            }
            .navigationTitle("Analytics")
        }
        .task {
            await appState.loadAccountsIfNeeded()
            guard model == nil, let client = appState.client else { return }
            let viewModel = AnalyticsViewModel(client: client, accountID: appState.selectedAccountID)
            model = viewModel
            await viewModel.loadZones()
        }
    }

    @ViewBuilder
    private func content(_ model: AnalyticsViewModel) -> some View {
        @Bindable var model = model
        ScrollView {
            VStack(spacing: 20) {
                Picker("Mode", selection: $model.mode) {
                    ForEach(AnalyticsViewModel.Mode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: model.mode) { Task { await model.onModeChange() } }

                Picker("Range", selection: $model.rangeDays) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                }
                .pickerStyle(.segmented)
                .onChange(of: model.rangeDays) { Task { await model.reloadForRange() } }

                switch model.mode {
                case .traffic: trafficSection(model)
                case .web: webSection(model)
                }
            }
            .padding()
        }
    }

    // MARK: - Traffic

    @ViewBuilder
    private func trafficSection(_ model: AnalyticsViewModel) -> some View {
        @Bindable var model = model
        switch model.zones {
        case .loaded(let zones):
            Picker("Domain", selection: $model.selectedZoneID) {
                ForEach(zones) { zone in Text(zone.name).tag(Optional(zone.id)) }
            }
            .pickerStyle(.menu)
            .onChange(of: model.selectedZoneID) { Task { await model.loadAnalytics() } }

            trafficChart(model)
        case .failed(let failure):
            errorView(failure, permission: Self.trafficPermission) { Task { await model.loadZones() } }
        case .loading, .idle:
            LoadingStateView()
        }
    }

    @ViewBuilder
    private func trafficChart(_ model: AnalyticsViewModel) -> some View {
        switch model.data {
        case .loaded(let groups):
            if groups.isEmpty {
                ContentUnavailableView("No data", systemImage: "chart.bar",
                                       description: Text("No traffic in this period."))
                    .frame(height: 240)
            } else {
                trafficMetricCards(groups)
                dailyChart(title: "Requests per day",
                           points: groups.map { ($0.date, $0.requests) },
                           valueLabel: "Requests")
            }
        case .failed(let failure):
            errorView(failure, permission: Self.trafficPermission) { Task { await model.loadAnalytics() } }
                .frame(height: 240)
        case .loading, .idle:
            ProgressView().frame(height: 240)
        }
    }

    private func trafficMetricCards(_ groups: [Analytics.DailyGroup]) -> some View {
        let totalRequests = groups.reduce(0) { $0 + $1.requests }
        let totalBytes = groups.reduce(0) { $0 + $1.bytes }
        let totalThreats = groups.reduce(0) { $0 + $1.threats }
        let cached = groups.reduce(0) { $0 + $1.cachedRequests }
        let cachedPercent = totalRequests > 0 ? Int(Double(cached) / Double(totalRequests) * 100) : 0

        return metricGrid {
            MetricCard(title: "Requests", value: totalRequests.formatted(.number.notation(.compactName)), symbol: "arrow.left.arrow.right", tint: Color.accentColor)
            MetricCard(title: "Data served", value: ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .binary), symbol: "internaldrive", tint: .blue)
            MetricCard(title: "Cached", value: "\(cachedPercent)%", symbol: "bolt.horizontal", tint: .green)
            MetricCard(title: "Threats", value: totalThreats.formatted(.number.notation(.compactName)), symbol: "shield", tint: .red)
        }
    }

    // MARK: - Web Analytics

    @ViewBuilder
    private func webSection(_ model: AnalyticsViewModel) -> some View {
        @Bindable var model = model
        switch model.webRows {
        case .loaded(let rows):
            let sites = model.siteList(rows: rows)
            if sites.isEmpty {
                ContentUnavailableView("No sites", systemImage: "globe",
                                       description: Text("No Web Analytics sites on this account."))
                    .frame(height: 240)
            } else {
                Picker("Site", selection: $model.selectedHost) {
                    Text("All sites").tag(String?.none)
                    ForEach(sites, id: \.self) { host in
                        Text(host).tag(Optional(host))
                    }
                }
                .pickerStyle(.menu)

                let series = model.dailySeries(in: rows)
                webMetricCards(series)
                if series.isEmpty {
                    ContentUnavailableView("No data", systemImage: "chart.bar",
                                           description: Text("No page views in this period."))
                        .frame(height: 200)
                } else {
                    dailyChart(title: "Page views per day",
                               points: series.map { ($0.date, $0.pageViews) },
                               valueLabel: "Page views")
                }
            }
        case .failed(let failure):
            errorView(failure, permission: Self.webPermission) { Task { await model.loadWeb() } }
        case .loading, .idle:
            LoadingStateView().frame(height: 240)
        }
    }

    private func webMetricCards(_ series: [Analytics.RUMDailyGroup]) -> some View {
        let totalViews = series.reduce(0) { $0 + $1.pageViews }
        let totalVisits = series.reduce(0) { $0 + $1.visits }
        return metricGrid {
            MetricCard(title: "Page views", value: totalViews.formatted(.number.notation(.compactName)), symbol: "doc.text.magnifyingglass", tint: Color.accentColor)
            MetricCard(title: "Visits", value: totalVisits.formatted(.number.notation(.compactName)), symbol: "person.2", tint: .blue)
        }
    }

    // MARK: - Shared building blocks

    /// Full-page error; names the required token permission when the failure was
    /// an auth/permission error.
    private func errorView(_ failure: LoadFailure, permission: String, retry: @escaping () -> Void) -> some View {
        ErrorStateView(
            message: failure.message,
            requiredPermission: failure.isAuthError ? permission : nil,
            retry: retry
        )
        .frame(maxWidth: .infinity)
    }

    private func metricGrid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12, content: content)
    }

    private func dailyChart(title: LocalizedStringKey, points: [(String, Int)], valueLabel: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Chart(points, id: \.0) { point in
                BarMark(
                    x: .value("Date", parseDate(point.0) ?? Date(), unit: .day),
                    y: .value(valueLabel, point.1)
                )
                .foregroundStyle(Color.accentColor.gradient)
            }
            .frame(height: 220)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func parseDate(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: string)
    }
}

private struct MetricCard: View {
    let title: LocalizedStringKey
    let value: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.bold())
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
