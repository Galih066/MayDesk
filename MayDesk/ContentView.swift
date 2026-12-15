import SwiftUI
import SwiftData

enum Feature: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case deployment = "Deployment"
    case repos = "Repo"
    case servers = "Server"

    var id: String { rawValue }

    static let initialization: [Feature] = [.repos, .servers]
}

struct ContentView: View {
    @State private var selected: Feature? = .dashboard
    @State private var isInitializationExpanded = true
    @State private var isUnlocked = false

    var body: some View {
        if isUnlocked {
            mainView
        } else {
            LockView {
                withAnimation(.easeOut(duration: 0.2)) {
                    isUnlocked = true
                }
            }
        }
    }

    private var mainView: some View {
        NavigationSplitView {
            List(selection: $selected) {
                NavigationLink(value: Feature.dashboard) {
                    Label(Feature.dashboard.rawValue, systemImage: "square.grid.2x2")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                        .pointerStyle(.link)
                }

                NavigationLink(value: Feature.deployment) {
                    Label(Feature.deployment.rawValue, systemImage: "paperplane")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                        .pointerStyle(.link)
                }

                DisclosureGroup(isExpanded: $isInitializationExpanded) {
                    ForEach(Feature.initialization) { feature in
                        NavigationLink(value: feature) {
                            SidebarSubmenuLabel(title: feature.rawValue)
                        }
                    }
                } label: {
                    Label("Initialization", systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                        .pointerStyle(.link)
                }
            }
            .safeAreaInset(edge: .bottom) {
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .pointerStyle(.link)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            switch selected {
            case .dashboard, nil: DashboardView()
            case .deployment: DeploymentView()
            case .repos: RepoListView()
            case .servers: ServerListView()
            }
        }
    }
}

#Preview {
    ContentView().modelContainer(for: [Server.self, Deployment.self, Repo.self], inMemory: true)
}
