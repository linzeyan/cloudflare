import SwiftUI

/// The app's top-level sections. Shared by the iPhone tab bar and the iPad sidebar.
private enum AppSection: String, CaseIterable, Identifiable {
    case dns, network, compute, analytics, settings

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .dns: "DNS"
        case .network: "Network"
        case .compute: "Compute"
        case .analytics: "Analytics"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .dns: "square.stack.3d.up"
        case .network: "network"
        case .compute: "bolt"
        case .analytics: "chart.bar"
        case .settings: "gearshape"
        }
    }

    @ViewBuilder
    var destination: some View {
        switch self {
        case .dns: ZonesView()
        case .network: NetworkView()
        case .compute: ComputeView()
        case .analytics: AnalyticsView()
        case .settings: SettingsView()
        }
    }
}

/// Adapts the shell to the device: a tab bar on iPhone (compact width),
/// a sidebar split view on iPad / landscape (regular width).
struct MainView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        if horizontalSizeClass == .compact {
            TabbedShell()
        } else {
            SidebarShell()
        }
    }
}

private struct TabbedShell: View {
    var body: some View {
        TabView {
            ForEach(AppSection.allCases) { section in
                section.destination
                    .tabItem { Label(section.title, systemImage: section.symbol) }
            }
        }
        .tint(Color.accentColor)
    }
}

private struct SidebarShell: View {
    @State private var selection: AppSection? = .dns

    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.symbol).tag(section)
            }
            .navigationTitle("Simple CF")
        } detail: {
            if let selection {
                selection.destination
            } else {
                ContentUnavailableView("Select a section", systemImage: "sidebar.left")
            }
        }
        .tint(Color.accentColor)
    }
}
