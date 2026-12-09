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
    
    @State private var isAdding = false
    @State private var showDeleteAlert = false
    @State private var editingServer: Server?
    @State private var deletingServer: Server?
    
    var body: some View {
        List {
            ForEach(servers) { server in
                HStack {
                    VStack(alignment: .leading) {
                        Text(server.name).font(.headline)
                        Text("\(server.username)@\(server.host):@\(server.port)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Edit", systemImage: "pencil") { editingServer = server }
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        deletingServer = server
                        showDeleteAlert = true
                    }
                    .contextMenu {
                        Button("Delete", role: .destructive) {
                            context.delete(server)
                        }
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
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
        .toolbar { Button("Add",systemImage: "plus") { isAdding = true }}
        .sheet(isPresented: $isAdding) { ServerFormView(server: nil) }
        .sheet(item: $editingServer) { server in ServerFormView(server: server)}
        .alert("Are you sure delete this server?", isPresented: $showDeleteAlert, presenting: deletingServer) { server in
            Button("Delete", role: .destructive) {
                KeychainService.delete(for: server.credentialId.uuidString)
                context.delete(server)
            }
            Button("Cancel", role: .cancel) { }
        } message: { server in
            Text("Server \(server.name) will deleted permanently")
        }
    }
}
