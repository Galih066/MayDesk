//
//  ServerListView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 09/12/26.
//

import SwiftUI
import SwiftData

struct ServerListView: View {
    @Query(sort: \Server.createdAt) private var servers: [Server]
    @Environment(\.modelContext) private var context
    
    var body: some View {
        List {
            ForEach(servers) { server in
                VStack(alignment: .leading) {
                    Text(server.name).font(.headline)
                    Text("\(server.username)@\(server.host):@\(server.port)").font(.caption).foregroundStyle(.secondary)
                }
                .contextMenu {
                    Button("Delete", role: .destructive) {
                        context.delete(server)
                    }
                }
            }
        }
        .overlay {
            if servers.isEmpty {
                ContentUnavailableView(
                    "There is no server's data yet",
                    systemImage: "server.rack",
                    description: Text("Click + to add server")
                )
            }
        }
        .toolbar {
            Button("Add",systemImage: "plus") {
                let sample = Server(name: "Server \(servers.count + 1)", host: "192.168.1.10", username: "deploy")
                context.insert(sample)
            }
        }
    }
}
