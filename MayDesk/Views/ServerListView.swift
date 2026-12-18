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

@Observable
private final class ConnectionStatusStore {
    var statuses: [PersistentIdentifier: ConnectionStatus] = [:]
    
    func status (for id: PersistentIdentifier) -> ConnectionStatus {
        statuses[id] ?? .unknown
    }
    
    func isTesting (_ id: PersistentIdentifier) -> Bool {
        if case .testing = status(for: id) { return true }
        return false
    }
}

struct ServerListView: View {
    @Query(sort: \Server.createdAt) private var storedServers: [Server]
    
    private var servers: [Server] {
        storedServers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    @Environment(\.modelContext) private var context
    
    @State private var isAdding = false
    @State private var showDeleteAlert = false
    @State private var editingServer: Server?
    @State private var deletingServer: Server?
    @State private var statusStore = ConnectionStatusStore()
    @State private var searchText = ""
    @State private var selection: Set<Server.ID> = []
    @State private var showExport = false
    @State private var exportSelection: [Server] = []
    
    private var filteredServers: [Server] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return servers }
        
        return servers.filter { server in
            server.name.localizedStandardContains(query)
                || server.host.localizedStandardContains(query)
                || server.username.localizedStandardContains(query)
                || server.scanPaths.contains { $0.localizedStandardContains(query) }
        }
    }
    
    var body: some View {
        Table(filteredServers, selection: $selection) {
            TableColumn("") { server in
                StatusIndicator(store: statusStore, id: server.persistentModelID)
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
            
            TableColumn("Projects Paths") { server in
                let paths = server.scanPaths
                if let first = paths.first {
                    Text(paths.count > 1 ? "\(first) (+\(paths.count - 1) more)" : first)
                        .monospaced()
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(paths.joined(separator: "\n"))
                } else {
                    Text("Not set")
                        .foregroundStyle(.orange)
                        .help("Edit this server to add a projects path")
                }
            }
            .width(min: 140, ideal: 220)
            
            TableColumn("Deploy") { server in
                Text("\(server.deployments.count)").monospacedDigit()
            }
            .width(min: 50, ideal: 60)
        }
        .contextMenu(forSelectionType: Server.ID.self) { ids in
            if let server = server(for: ids) {
                Button("Edit…", systemImage: "pencil") {
                    editingServer = server
                }
                Button("Test Connection", systemImage: "bolt.horizontal") {
                    Task { await testConnection(server) }
                }
                .disabled(statusStore.isTesting(server.persistentModelID))
                Divider()
                Button("Copy Host", systemImage: "doc.on.doc") {
                    Clipboard.copy(server.host)
                }
                Button("Copy SSH Command", systemImage: "terminal") {
                    Clipboard.copy(server.sshCommand)
                }
                Divider()
                Button(ids.count > 1 ? "Export \(ids.count) Servers…" : "Export…", systemImage: "square.and.arrow.up") {
                    presentExport(ids)
                }
                Divider()
                Button("Delete…", systemImage: "trash", role: .destructive) {
                    deletingServer = server
                    showDeleteAlert = true
                }
            }
        } primaryAction: { ids in
            if let server = server(for: ids) {
                editingServer = server
            }
        }
        .overlay {
            if servers.isEmpty {
                ContentUnavailableView(
                    "There is no server's data yet",
                    systemImage: "server.rack",
                    description: Text("Click Add Server to add a server")
                )
            } else if filteredServers.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .searchable(text: $searchText, prompt: "Search name, host, username, or path")
        .toolbar {
            ToolbarItem {
                Button("Export…", systemImage: "square.and.arrow.up") { presentExport(selection) }
                    .help("Export servers to a file")
                    .disabled(servers.isEmpty)
                    .pointingHandCursor()
            }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Button("Add Server", systemImage: "plus") { isAdding = true }.labelStyle(.titleAndIcon).pointingHandCursor()
            }
        }
        .sheet(isPresented: $showExport) {
            ExportServersSheet(allServers: servers, selectedServers: exportSelection)
        }
        .sheet(isPresented: $isAdding) { ServerFormView(server: nil) }
        .sheet(item: $editingServer) { server in ServerFormView(server: server)}
        .alert("Are you sure you want to delete this server?", isPresented: $showDeleteAlert, presenting: deletingServer) { server in
            Button("Delete", role: .destructive) {
                KeychainService.delete(for: server.credentialId.uuidString)
                context.delete(server)
            }
            Button("Cancel", role: .cancel) { }
        } message: { server in
            Text("Server \(server.name) will be deleted permanently")
        }
    }
    
    private func presentExport (_ ids: Set<Server.ID>) {
        exportSelection = servers.filter { ids.contains($0.id) }
        showExport = true
    }
    
    private func server (for ids: Set<Server.ID>) -> Server? {
        guard let id = ids.first else { return nil }
        return servers.first { $0.id == id }
    }
    
    private func testConnection (_ server: Server) async {
        let id = server.persistentModelID
        statusStore.statuses[id] = .testing
        
        do {
            _ = try await SSHService.testConnection(server)
            statusStore.statuses[id] = .success
        } catch {
            statusStore.statuses[id] = .failed(error.localizedDescription)
        }
    }
}

private struct StatusIndicator: View {
    let store: ConnectionStatusStore
    let id: PersistentIdentifier
    
    var body: some View {
        switch store.status(for: id) {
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
