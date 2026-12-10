//
//  InitializationView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 10/12/26.
//

import SwiftUI

enum InitializationTab: String, CaseIterable, Identifiable {
    case repos = "Repo"
    case servers = "Server"
    
    var id: String { rawValue }
}

struct InitializationView: View {
    @State private var tab: InitializationTab = .repos
    
    var body: some View {
        Group {
            switch tab {
            case .repos: RepoListView()
            case .servers: ServerListView()
            }
        }
        .toolbar {
            ToolbarItem (placement: .principal) {
                Picker("View", selection: $tab) {
                    ForEach(InitializationTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
            }
        }
    }
}
