import SwiftUI
import SwiftData

enum Feature: String, CaseIterable, Identifiable {
    case gitPull = "GitHub"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .gitPull: return "arrow.down.circle"
        }
    }
}

struct ContentView: View {
    @State private var selected: Feature? = .gitPull

    var body: some View {
        NavigationSplitView {
            List(selection: $selected) {
                ForEach(Feature.allCases) { feature in
                    NavigationLink(value: feature) {
                        Label(feature.rawValue, systemImage: feature.icon)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            switch selected {
            case .gitPull: ServerListView()
            case nil:
                Text("Pilih fitur di sidebar")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    ContentView().modelContainer(for: Server.self, inMemory: true)
}
