//
//  RepoDeploymentView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import SwiftUI
import SwiftData

private enum DiscoveryStatus {
    case waiting
    case connecting
    case scanning(String)
    case found([String])
    case notFound(String)
    case noProjectsPath
    case failed(String)
}

@Observable
private final class DiscoveryStore {
    var statuses: [PersistentIdentifier: DiscoveryStatus] = [:]
    @ObservationIgnored var tasks: [PersistentIdentifier: Task<Void, Never>] = [:]
    
    func status (for id: PersistentIdentifier) -> DiscoveryStatus {
        statuses[id] ?? .waiting
    }
    
    func isBusy (_ id: PersistentIdentifier) -> Bool {
        switch status(for: id) {
        case .connecting, .scanning: return true
        default: return false
        }
    }
    
    var isAnyBusy: Bool {
        statuses.keys.contains { isBusy($0) }
    }
    
    func cancelAll () {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
    }
}

struct RepoDeploymentView: View {
    let repo: Repo
    
    @Query(sort: \Server.createdAt) private var servers: [Server]
    @Environment(\.modelContext) private var context
    
    @State private var store = DiscoveryStore()
    
    var body: some View {
        Table(servers) {
            TableColumn("") { server in
                DiscoveryIndicator(store: store, id: server.persistentModelID)
                    .frame(maxWidth: .infinity)
            }
            .width(24)
            
            TableColumn("Server") { server in
                Text(server.name).fontWeight(.medium)
            }
            .width(min: 120, ideal: 160)
            
            TableColumn("Host") { server in
                Text(server.host)
            }
            .width(min: 100, ideal: 140)
            
            TableColumn("Location") { server in
                DiscoveryDetail(store: store, id: server.persistentModelID)
            }
            .width(min: 220, ideal: 360)
            
            TableColumn("") { server in
                RescanButton(store: store, id: server.persistentModelID) {
                    start(server.persistentModelID, rescan: true)
                }
                .frame(maxWidth: .infinity)
            }
            .width(32)
        }
        .overlay {
            if servers.isEmpty {
                ContentUnavailableView(
                    "There is no server yet",
                    systemImage: "server.rack",
                    description: Text("Add a server from Initialization → Server")
                )
            }
        }
        .navigationTitle(repo.name)
        .toolbar {
            Button("Rescan All", systemImage: "arrow.clockwise") { startAll(rescan: true) }
                .labelStyle(.iconOnly)
                .help("Rescan all servers")
                .disabled(servers.isEmpty || store.isAnyBusy)
                .pointingHandCursor()
        }
        .onAppear { startAll(rescan: false) }
        .onDisappear { store.cancelAll() }
    }
    
    private func startAll (rescan: Bool) {
        for server in servers {
            start(server.persistentModelID, rescan: rescan)
        }
    }
    
    private func start (_ id: PersistentIdentifier, rescan: Bool) {
        store.tasks[id]?.cancel()
        store.tasks[id] = Task { await check(id, rescan: rescan) }
    }
    
    private func check (_ id: PersistentIdentifier, rescan: Bool) async {
        guard let server = servers.first(where: { $0.persistentModelID == id }) else { return }
        
        let target = SSHTarget(server)
        let projectsPath = server.projectsPath.trimmingCharacters(in: .whitespaces)
        let savedDeployments = repo.deployments.filter { $0.server === server }
        let knownPaths = rescan ? [] : savedDeployments.map(\.path)
        let pathToScan: String? = knownPaths.isEmpty && !projectsPath.isEmpty ? projectsPath : nil
        let store = store
        
        store.statuses[id] = .connecting
        
        do {
            let scan = try await SSHService.scanProjects(target, in: pathToScan) {
                store.statuses[id] = .scanning(projectsPath)
            }
            try Task.checkCancellation()
            
            if !knownPaths.isEmpty {
                store.statuses[id] = .found(knownPaths)
                return
            }
            
            switch scan {
            case .connected:
                store.statuses[id] = .noProjectsPath
            case .missingDirectory:
                store.statuses[id] = .failed("Folder \(projectsPath) not found on server")
            case .repos(let repos):
                let wanted = Repo.normalizedRemote(repo.remoteURL)
                let matches = repos
                    .filter { Repo.normalizedRemote($0.remoteURL) == wanted }
                    .map(\.path)
                
                savedDeployments.forEach(context.delete)
                
                if matches.isEmpty {
                    store.statuses[id] = .notFound(projectsPath)
                } else {
                    for path in matches {
                        let deployment = Deployment(path: path)
                        context.insert(deployment)
                        deployment.repo = repo
                        deployment.server = server
                    }
                    store.statuses[id] = .found(matches)
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            store.statuses[id] = .failed(error.localizedDescription)
        }
    }
}

private struct DiscoveryIndicator: View {
    let store: DiscoveryStore
    let id: PersistentIdentifier
    
    var body: some View {
        switch store.status(for: id) {
        case .waiting:
            Circle().fill(.gray.opacity(0.4)).frame(width: 10, height: 10)
        case .connecting, .scanning:
            ProgressView().controlSize(.mini)
        case .found:
            Circle().fill(.green).frame(width: 10, height: 10).help("Found")
        case .notFound:
            Circle().fill(.gray.opacity(0.4)).frame(width: 10, height: 10).help("Not installed")
        case .noProjectsPath:
            Circle().fill(.orange).frame(width: 10, height: 10).help("Projects path not set")
        case .failed(let message):
            Circle().fill(.red).frame(width: 10, height: 10).help(message)
        }
    }
}

private struct DiscoveryDetail: View {
    let store: DiscoveryStore
    let id: PersistentIdentifier
    
    var body: some View {
        switch store.status(for: id) {
        case .waiting:
            Text("Waiting…").foregroundStyle(.secondary)
        case .connecting:
            Text("Connecting…").foregroundStyle(.secondary)
        case .scanning(let path):
            Text("Scanning \(path)…").foregroundStyle(.secondary)
        case .found(let paths):
            Text(paths.joined(separator: ", "))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(paths.joined(separator: "\n"))
        case .notFound(let path):
            Text("Not found in \(path)").foregroundStyle(.secondary)
        case .noProjectsPath:
            Text("Projects path not set. Edit this server to add one.").foregroundStyle(.orange)
        case .failed(let message):
            Text(message)
                .foregroundStyle(.red)
                .lineLimit(1)
                .help(message)
        }
    }
}

private struct RescanButton: View {
    let store: DiscoveryStore
    let id: PersistentIdentifier
    let action: () -> Void
    
    var body: some View {
        Button("Rescan", systemImage: "arrow.clockwise", action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Rescan this server")
            .disabled(store.isBusy(id))
            .pointerStyle(.link)
    }
}
