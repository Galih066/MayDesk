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
    @State private var editingServer: Server?
    @State private var deletingServer: Server?
    @State private var statuses: [PersistentIdentifier: ConnectionStatus] = [:]
    @State private var searchText = ""
    
    private var filteredServers: [Server] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return servers }
        
        return servers.filter { server in
            server.name.localizedStandardContains(query)
                || server.host.localizedStandardContains(query)
                || server.username.localizedStandardContains(query)
        }
    }
    
    var body: some View {
        Table(filteredServers) {
            TableColumn("") { server in
                statusIndicator(for: server)
                    .frame(maxWidth: .infinity)
            }
            .width(24)
            
            TableColumn("Name") { server in
                Text(server.name).fontWeight(.medium)
            }
            .width(min: 120, ideal: 180)
            
            TableColumn("Host") { server in
                Text(server.host)
            }
            .width(min: 120, ideal: 160)
            
            TableColumn("Port") { server in
                Text(String(server.port)).monospacedDigit()
            }
            .width(min: 40, ideal: 60)
            
            TableColumn("User") { server in
                Text(server.username)
            }
            .width(min: 80, ideal: 120)
            
            TableColumn("Deploy") { server in
                Text("\(server.deployments.count)").monospacedDigit()
            }
            .width(min: 50, ideal: 60)
            
            TableColumn("") { server in
                HStack(spacing: 8) {
                    Button("Test", systemImage: "bolt.horizontal") { Task { await testConnection(server) } }
                        .disabled(isTesting(server))
                        .pointerStyle(.link)
                    Button("Edit", systemImage: "pencil") { editingServer = server }
                        .pointerStyle(.link)
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        deletingServer = server
                        showDeleteAlert = true
                    }
                    .pointerStyle(.link)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(90)
        }
        .overlay {
            if servers.isEmpty {
                ContentUnavailableView(
                    "There is no server's data yet",
                    systemImage: "server.rack",
                    description: Text("Click + to add server")
                )
            } else if filteredServers.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .searchable(text: $searchText, prompt: "Search name, host, or username")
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
            Text("Server \(server.name) will be deleted permanently")
        }
    }
    
    @ViewBuilder
    private func statusIndicator (for server: Server) -> some View {
        Group {
            switch statuses[server.persistentModelID] ?? .unknown {
            case .unknown:
                Circle().fill(.gray.opacity(0.4)).frame(width: 10, height: 10).help("Not checked")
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
