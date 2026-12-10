import SwiftUI
import SwiftData

enum Feature: String, CaseIterable, Identifiable {
    case repos = "Repo"
    case servers = "Server"

    var id: String { rawValue }
}

struct ContentView: View {
    @State private var selected: Feature? = .repos
    @State private var isInitializationExpanded = true

    var body: some View {
        NavigationSplitView {
            List(selection: $selected) {
                DisclosureGroup(isExpanded: $isInitializationExpanded) {
                    ForEach(Feature.allCases) { feature in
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
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            switch selected {
            case .repos: RepoListView()
            case .servers: ServerListView()
            case nil:
                Text("Henloo, hooman!").foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    ContentView().modelContainer(for: [Server.self, Deployment.self, Repo.self], inMemory: true)
}
