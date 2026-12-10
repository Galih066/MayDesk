//
//  ServerListView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 09/12/26.
//

import SwiftUI
import SwiftData

private enum ConnectionStatus {
    case unknown
    case testing
    case success
    case failed(String)
}

struct ServerListView: View {
    @Query(sort: \Server.createdAt) private var servers: [Server]
    @Environment(\.modelContext) private var context
    
    @State private var isAdding = false
    @State private var showDeleteAlert = false
    @State private var showTestAlert = false
    @State private var editingServer: Server?
    @State private var deletingServer: Server?
    @State private var statuses: [PersistentIdentifier: ConnectionStatus] = [:]
    
    
    var body: some View {
        List {
            ForEach(servers) { server in
                HStack {
                    
                    statusIndicator(for: server)
                    
                    VStack(alignment: .leading) {
                        Text(server.name).font(.headline)
                        Text("\(server.username)@\(server.host):@\(server.port)").font(.caption).foregroundStyle(.secondary)
                    }
                    
                    Spacer()
                    
                    Button("Test", systemImage: "bolt.horizontal") { Task { await testConnection(server) } }
                        .pointerStyle(.link)
                    Button("Edit", systemImage: "pencil") { editingServer = server }
                        .pointerStyle(.link)
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        deletingServer = server
                        showDeleteAlert = true
                    }
                    .pointerStyle(.link)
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
        .toolbar { Button("Add Server", systemImage: "plus") { isAdding = true }.labelStyle(.titleAndIcon).pointingHandCursor() }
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
    
    @ViewBuilder
    private func statusIndicator (for server: Server) -> some View {
        Group {
            switch statuses[server.persistentModelID] ?? .unknown {
            case .unknown:
                Circle().fill(.gray.opacity(0.4)).frame(width: 10, height: 10).help("Uncheck")
            case .testing:
                ProgressView().controlSize(.mini)
            case .success:
                Circle().fill(.green).frame(width: 10, height: 10).help("Connected")
            case .failed(let message):
                Circle().fill(.red).frame(width: 10, height: 10).help(message)
            }
        }
    }
    
    private func isTesting (_ server: Server) -> Bool {
        if case .testing = statuses[server.persistentModelID] { return true }
        return false
    }
    
    private func testConnection (_ server: Server) async {
        let id = server.persistentModelID
        statuses[id] = .testing
        
        do {
            _ = try await SSHService.testConnection(server)
            statuses[id] = .success
        } catch {
            statuses[id] = .failed(error.localizedDescription)
        }
    }
}
