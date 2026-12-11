//
//  RepoDeploymentView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import SwiftUI
import SwiftData

private enum RemoteState {
    case checking
    case upToDate
    case behind(Int)
    case ahead(Int)
    case diverged(behind: Int, ahead: Int)
    case detached
    case needsToken
    case invalidToken
    case failed(String)
}

private struct PathState {
    let path: String
    let branch: String
    let sha: String
    let dirtyCount: Int
    var remote: RemoteState
    
    var shortSHA: String {
        String(sha.prefix(7))
    }
}

private enum DiscoveryStatus {
    case waiting
    case connecting
    case scanning(String)
    case reading
    case found([PathState])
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
    
    func primaryState (for id: PersistentIdentifier) -> PathState? {
        if case .found(let states) = status(for: id) {
            return states.first
        }
        return nil
    }
    
    func isBusy (_ id: PersistentIdentifier) -> Bool {
        switch status(for: id) {
        case .connecting, .scanning, .reading:
            return true
        case .found(let states):
            return states.contains { if case .checking = $0.remote { return true } else { return false } }
        default:
            return false
        }
    }
    
    var isAnyBusy: Bool {
        statuses.keys.contains { isBusy($0) }
    }
    
    var tokenIssue: RemoteState? {
        let remotes = statuses.values.flatMap { status -> [RemoteState] in
            if case .found(let states) = status { return states.map(\.remote) }
            return []
        }
        if remotes.contains(where: { if case .needsToken = $0 { true } else { false } }) {
            return .needsToken
        }
        if remotes.contains(where: { if case .invalidToken = $0 { true } else { false } }) {
            return .invalidToken
        }
        return nil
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
    @State private var selection: Server.ID?
    
    private var selectedServer: Server? {
        servers.first { $0.id == selection }
    }
    
    var body: some View {
        Table(servers, selection: $selection) {
            TableColumn("") { server in
                DiscoveryIndicator(store: store, id: server.persistentModelID)
                    .frame(maxWidth: .infinity)
            }
            .width(24)
            
            TableColumn("Server") { server in
                Text(server.name).fontWeight(.medium)
            }
            .width(min: 100, ideal: 140)
            
            TableColumn("Host") { server in
                Text(server.host)
            }
            .width(min: 90, ideal: 120)
            
            TableColumn("Location") { server in
                DiscoveryDetail(store: store, id: server.persistentModelID)
            }
            .width(min: 180, ideal: 280)
            
            TableColumn("Branch") { server in
                BranchCell(store: store, id: server.persistentModelID)
            }
            .width(min: 60, ideal: 90)
            
            TableColumn("Commit") { server in
                CommitCell(store: store, id: server.persistentModelID)
            }
            .width(min: 60, ideal: 70)
            
            TableColumn("Status") { server in
                RemoteStatusCell(store: store, id: server.persistentModelID)
            }
            .width(min: 110, ideal: 170)
            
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
        .safeAreaInset(edge: .top, spacing: 0) {
            TokenBanner(store: store)
        }
        .inspector(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            if let server = selectedServer {
                ServerInspector(server: server, store: store) { selection = nil }
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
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
        .task {
            for await _ in NotificationCenter.default.notifications(named: .gitHubTokenDidChange) {
                refreshGitHubStatus()
            }
        }
    }
    
    private func refreshGitHubStatus () {
        for id in store.statuses.keys where !store.isBusy(id) {
            guard case .found(let states) = store.status(for: id) else { continue }
            store.tasks[id]?.cancel()
            store.tasks[id] = Task { await updateRemoteStates(id, states: states) }
        }
    }
    
    private func updateRemoteStates (_ id: PersistentIdentifier, states: [PathState]) async {
        var states = states
        for index in states.indices where !states[index].sha.isEmpty {
            states[index].remote = .checking
        }
        store.statuses[id] = .found(states)
        
        for index in states.indices {
            guard case .checking = states[index].remote else { continue }
            states[index].remote = await remoteState(for: states[index])
            guard !Task.isCancelled else { return }
            store.statuses[id] = .found(states)
        }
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
        let store = store
        
        store.statuses[id] = .connecting
        
        do {
            let inspection = try await SSHService.inspect(
                target,
                remoteURL: repo.remoteURL,
                knownPaths: knownPaths,
                projectsPath: projectsPath
            ) { phase in
                switch phase {
                case .scanning: store.statuses[id] = .scanning(projectsPath)
                case .reading: store.statuses[id] = .reading
                }
            }
            try Task.checkCancellation()
            
            switch inspection {
            case .noProjectsPath:
                store.statuses[id] = .noProjectsPath
            case .missingDirectory:
                store.statuses[id] = .failed("Folder \(projectsPath) not found on server")
            case .notFound:
                savedDeployments.forEach(context.delete)
                store.statuses[id] = .notFound(projectsPath)
            case .found(let gitStates, let discovered):
                if discovered {
                    savedDeployments.forEach(context.delete)
                    for state in gitStates {
                        let deployment = Deployment(path: state.path)
                        context.insert(deployment)
                        deployment.repo = repo
                        deployment.server = server
                    }
                }
                
                let states = gitStates.map { state in
                    PathState(
                        path: state.path,
                        branch: state.branch,
                        sha: state.sha,
                        dirtyCount: state.dirtyCount,
                        remote: state.sha.isEmpty ? .failed("Not a git repository anymore. Try rescan.") : .checking
                    )
                }
                await updateRemoteStates(id, states: states)
            }
        } catch {
            guard !Task.isCancelled else { return }
            store.statuses[id] = .failed(error.localizedDescription)
        }
    }
    
    private func remoteState (for state: PathState) async -> RemoteState {
        guard state.branch != "HEAD" else { return .detached }
        
        let token = GitHubService.savedToken()
        let hasToken = !(token ?? "").isEmpty
        
        do {
            let comparison = try await GitHubService.compare(
                remoteURL: repo.remoteURL,
                base: state.sha,
                head: state.branch,
                token: token
            )
            switch comparison.status {
            case "identical": return .upToDate
            case "ahead": return .behind(comparison.aheadBy)
            case "behind": return .ahead(comparison.behindBy)
            default: return .diverged(behind: comparison.aheadBy, ahead: comparison.behindBy)
            }
        } catch GitHubError.notFound where !hasToken {
            return .needsToken
        } catch GitHubError.rateLimited where !hasToken {
            return .needsToken
        } catch GitHubError.invalidToken {
            return .invalidToken
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

private struct DiscoveryIndicator: View {
    let store: DiscoveryStore
    let id: PersistentIdentifier
    
    var body: some View {
        switch store.status(for: id) {
        case .waiting:
            dot(.gray.opacity(0.4))
        case .connecting, .scanning, .reading:
            ProgressView().controlSize(.mini)
        case .found(let states):
            if let state = states.first {
                foundIndicator(for: state)
            }
        case .notFound:
            dot(.gray.opacity(0.4)).help("Not installed")
        case .noProjectsPath:
            dot(.orange).help("Projects path not set")
        case .failed(let message):
            dot(.red).help(message)
        }
    }
    
    @ViewBuilder
    private func foundIndicator (for state: PathState) -> some View {
        switch state.remote {
        case .checking:
            ProgressView().controlSize(.mini)
        case .upToDate:
            dot(state.dirtyCount > 0 ? .orange : .green)
        case .behind:
            dot(.yellow)
        case .ahead, .diverged, .detached:
            dot(.orange)
        case .needsToken, .invalidToken:
            dot(.gray.opacity(0.4))
        case .failed(let message):
            dot(.red).help(message)
        }
    }
    
    private func dot (_ color: Color) -> some View {
        Circle().fill(color).frame(width: 10, height: 10)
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
        case .reading:
            Text("Reading git status…").foregroundStyle(.secondary)
        case .found(let states):
            let paths = states.map(\.path)
            Text(paths.count > 1 ? "\(paths[0]) (+\(paths.count - 1) more)" : paths.first ?? "")
                .lineLimit(1)
                .truncationMode(.middle)
                .help(paths.joined(separator: "\n"))
        case .notFound(let path):
            Text("Not found in \(path)").foregroundStyle(.secondary)
        case .noProjectsPath:
            Text("Projects path not set. Edit this server to add one.").foregroundStyle(.orange)
        case .failed(let message):
            Text("Couldn't check this server")
                .foregroundStyle(.red)
                .lineLimit(1)
                .help(message)
        }
    }
}

private struct BranchCell: View {
    let store: DiscoveryStore
    let id: PersistentIdentifier
    
    var body: some View {
        Text(store.primaryState(for: id)?.branch ?? "")
            .lineLimit(1)
    }
}

private struct CommitCell: View {
    let store: DiscoveryStore
    let id: PersistentIdentifier
    
    var body: some View {
        let state = store.primaryState(for: id)
        Text(state?.shortSHA ?? "")
            .monospaced()
            .help(state?.sha ?? "")
    }
}

private struct RemoteStatusCell: View {
    let store: DiscoveryStore
    let id: PersistentIdentifier
    
    var body: some View {
        if let state = store.primaryState(for: id) {
            HStack(spacing: 4) {
                remoteBadge(for: state.remote)
                if state.dirtyCount > 0 {
                    StatusBadge(text: "\(state.dirtyCount) \(state.dirtyCount == 1 ? "change" : "changes")", color: .orange)
                }
            }
            .lineLimit(1)
        }
    }
    
    @ViewBuilder
    private func remoteBadge (for remote: RemoteState) -> some View {
        switch remote {
        case .checking:
            Text("Checking…").foregroundStyle(.secondary)
        case .upToDate:
            StatusBadge(text: "Up to date", color: .green)
        case .behind(let count):
            StatusBadge(text: "Behind \(count)", color: .yellow)
        case .ahead(let count):
            StatusBadge(text: "Ahead \(count)", color: .orange)
        case .diverged:
            StatusBadge(text: "Diverged", color: .orange)
        case .detached:
            StatusBadge(text: "Detached", color: .orange)
        case .needsToken, .invalidToken:
            Text("—").foregroundStyle(.secondary)
        case .failed:
            StatusBadge(text: "Error", color: .red)
        }
    }
}

private struct StatusBadge: View {
    let text: String
    let color: Color
    
    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: .capsule)
    }
}

private struct TokenBanner: View {
    let store: DiscoveryStore
    
    var body: some View {
        if let issue = store.tokenIssue {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message(for: issue))
                Spacer()
                SettingsLink {
                    Text("Open Settings")
                }
                .pointerStyle(.link)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.orange.opacity(0.12))
        }
    }
    
    private func message (for issue: RemoteState) -> String {
        if case .invalidToken = issue {
            return "GitHub token is invalid or expired. MayDesk can't compare servers with GitHub."
        }
        return "GitHub token not set. MayDesk can't compare servers with GitHub."
    }
}

private struct ServerInspector: View {
    let server: Server
    let store: DiscoveryStore
    let onClose: () -> Void
    
    private var id: PersistentIdentifier {
        server.persistentModelID
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(server.name).font(.title3.weight(.semibold))
                        Text("\(server.username)@\(server.host):\(server.port)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button("Close", systemImage: "xmark", action: onClose)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .pointerStyle(.link)
                }
                
                if server.useSudo {
                    StatusBadge(text: "Use sudo", color: .secondary)
                }
                
                content
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    
    @ViewBuilder
    private var content: some View {
        switch store.status(for: id) {
        case .waiting:
            InspectorRow(title: "Status", value: "Waiting…")
        case .connecting:
            InspectorRow(title: "Status", value: "Connecting…")
        case .scanning(let path):
            InspectorRow(title: "Status", value: "Scanning \(path)…")
        case .reading:
            InspectorRow(title: "Status", value: "Reading git status…")
        case .notFound(let path):
            InspectorRow(title: "Status", value: "Repository not found in \(path)")
        case .noProjectsPath:
            InspectorRow(title: "Status", value: "Projects path not set. Edit this server to add one.", color: .orange)
        case .failed(let message):
            InspectorRow(title: "Error", value: message, color: .red)
        case .found(let states):
            ForEach(states, id: \.path) { state in
                VStack(alignment: .leading, spacing: 10) {
                    Divider()
                    InspectorRow(title: "Location", value: state.path)
                    InspectorRow(title: "Branch", value: state.branch.isEmpty ? "—" : state.branch)
                    InspectorRow(title: "Commit", value: state.sha.isEmpty ? "—" : state.sha, monospaced: true)
                    remoteRow(for: state.remote)
                    InspectorRow(
                        title: "Local changes",
                        value: state.dirtyCount == 0
                            ? "None"
                            : "\(state.dirtyCount) uncommitted \(state.dirtyCount == 1 ? "change" : "changes") on the server",
                        color: state.dirtyCount == 0 ? nil : .orange
                    )
                }
            }
        }
    }
    
    @ViewBuilder
    private func remoteRow (for remote: RemoteState) -> some View {
        switch remote {
        case .checking:
            InspectorRow(title: "GitHub", value: "Checking…")
        case .upToDate:
            InspectorRow(title: "GitHub", value: "Up to date", color: .green)
        case .behind(let count):
            InspectorRow(title: "GitHub", value: "Behind by \(count) \(count == 1 ? "commit" : "commits"). GitHub has newer commits that are not pulled yet.", color: .yellow)
        case .ahead(let count):
            InspectorRow(title: "GitHub", value: "Ahead by \(count) \(count == 1 ? "commit" : "commits"). The server has commits that are not on GitHub.", color: .orange)
        case .diverged(let behind, let ahead):
            InspectorRow(title: "GitHub", value: "Diverged: \(behind) behind and \(ahead) ahead of GitHub.", color: .orange)
        case .detached:
            InspectorRow(title: "GitHub", value: "Detached HEAD. The server isn't on a branch.", color: .orange)
        case .needsToken:
            InspectorRow(title: "GitHub", value: "GitHub token not set. Add it in Settings to compare with GitHub.", color: .orange)
        case .invalidToken:
            InspectorRow(title: "GitHub", value: "GitHub token is invalid or expired. Update it in Settings.", color: .orange)
        case .failed(let message):
            InspectorRow(title: "GitHub", value: message, color: .red)
        }
    }
}

private struct InspectorRow: View {
    let title: String
    let value: String
    var color: Color? = nil
    var monospaced = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .foregroundStyle(color ?? .primary)
                .monospaced(monospaced)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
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
