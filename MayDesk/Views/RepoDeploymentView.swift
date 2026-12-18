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
    case unpushed
    case needsToken
    case invalidToken
    case failed(String)
}

private struct IncomingFile: Hashable {
    let path: String
    let status: String
}

private enum ConflictState {
    case inProgress(GitOperation, [String])
    case willConflict([String])
}

private struct PathState {
    let path: String
    let branch: String
    let sha: String
    let operation: GitOperation
    let changes: [LocalChange]
    let pm2: PM2Snapshot
    var remote: RemoteState
    var incomingFiles: [IncomingFile] = []
    
    var shortSHA: String {
        String(sha.prefix(7))
    }
    
    var modifiedFiles: [String] {
        changes.filter { $0.kind == .modified }.map(\.path)
    }
    
    var untrackedFiles: [String] {
        changes.filter { $0.kind == .untracked }.map(\.path)
    }
    
    var unmergedFiles: [String] {
        changes.filter { $0.kind == .unmerged }.map(\.path)
    }
    
    var overlappingFiles: [String] {
        let incoming = Set(incomingFiles.map(\.path))
        return changes.filter { $0.kind != .untracked && incoming.contains($0.path) }.map(\.path)
    }
    
    var conflict: ConflictState? {
        if operation != .none || !unmergedFiles.isEmpty {
            return .inProgress(operation, unmergedFiles)
        }
        let overlapping = overlappingFiles
        return overlapping.isEmpty ? nil : .willConflict(overlapping)
    }
}

private func shortPathList (_ paths: [String]) -> String {
    guard let first = paths.first else { return "" }
    return paths.count > 1 ? "\(first) (+\(paths.count - 1) more)" : first
}

private func fullPathList (_ paths: [String]) -> String {
    paths.count > 1 ? "\n" + paths.joined(separator: "\n") : paths.first ?? ""
}

private enum DiscoveryStatus {
    case waiting
    case connecting
    case scanning([String])
    case reading
    case found([PathState])
    case notFound([String])
    case noProjectsPath
    case failed(String)
}

@Observable
private final class DiscoveryStore {
    var statuses: [PersistentIdentifier: DiscoveryStatus] = [:]
    var checkedAt: [PersistentIdentifier: Date] = [:]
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

private enum RepoSection: String, CaseIterable, Identifiable {
    case deploy = "Deploy"
    case environment = "Environment"
    
    var id: String { rawValue }
}

struct RepoDeploymentView: View {
    let repo: Repo
    
    @Query(sort: \Server.createdAt) private var storedServers: [Server]
    
    private var servers: [Server] {
        storedServers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    @Environment(\.modelContext) private var context
    
    @State private var store = DiscoveryStore()
    @State private var selection: Server.ID?
    @State private var showMultiDeploy = false
    @State private var section: RepoSection = .deploy
    @State private var pendingLeave: LeaveAction?
    @State private var contextDeploy: DeployRequest?
    @State private var contextDeployServer: PersistentIdentifier?
    @Environment(\.dismiss) private var dismiss
    
    private let envDrafts = EnvDraftStore.shared
    
    private enum LeaveAction {
        case section(RepoSection)
        case back
    }
    
    private var selectedServer: Server? {
        servers.first { $0.id == selection }
    }
    
    private var envLocationIDs: Set<String> {
        Set(envLocations.map(\.id))
    }
    
    private var hasEnvDrafts: Bool {
        envDrafts.hasDrafts(in: envLocationIDs)
    }
    
    private var sectionSelection: Binding<RepoSection> {
        Binding(
            get: { section },
            set: { newSection in
                if section == .environment, newSection != .environment, hasEnvDrafts {
                    pendingLeave = .section(newSection)
                } else {
                    section = newSection
                }
            }
        )
    }
    
    var body: some View {
        Group {
            switch section {
            case .deploy: deployContent
            case .environment: EnvironmentView(locations: envLocations)
            }
        }
        .navigationTitle(repo.name)
        .navigationBarBackButtonHidden(hasEnvDrafts)
        .confirmationDialog(
            "Discard .env changes?",
            isPresented: Binding(get: { pendingLeave != nil }, set: { if !$0 { pendingLeave = nil } }),
            titleVisibility: .visible
        ) {
            Button("Discard Changes", role: .destructive) {
                leave()
            }
            Button("Keep Editing", role: .cancel) {
                pendingLeave = nil
            }
        } message: {
            Text("You have .env changes on this repository that aren't on the server yet.")
        }
        .toolbar {
            if hasEnvDrafts {
                ToolbarItem(placement: .navigation) {
                    Button("Back", systemImage: "chevron.left") {
                        pendingLeave = .back
                    }
                    .help("Back")
                    .pointingHandCursor()
                }
            }
            ToolbarItem(placement: .principal) {
                Picker("Section", selection: sectionSelection) {
                    ForEach(RepoSection.allCases) { section in
                        Text(section.rawValue).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .pointerStyle(.link)
            }
            if section == .deploy {
                ToolbarItem(placement: .primaryAction) {
                    Button("\(repo.pullActionTitle)…", systemImage: "arrow.down.circle") { showMultiDeploy = true }
                        .labelStyle(.titleAndIcon)
                        .help("\(repo.pullActionTitle) several servers")
                        .disabled(store.isAnyBusy || deployCandidates.isEmpty)
                        .pointingHandCursor()
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            if let lastChecked, !store.isAnyBusy {
                ToolbarItem(placement: .primaryAction) {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        Text("Checked \(lastChecked.formatted(.relative(presentation: .named)))")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .help("Last checked \(lastChecked.formatted(date: .abbreviated, time: .standard))")
                }
                .sharedBackgroundVisibility(.hidden)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Rescan All", systemImage: "arrow.clockwise") { startAll(rescan: true) }
                    .labelStyle(.iconOnly)
                    .keyboardShortcut("r", modifiers: .command)
                    .help("Rescan all servers (⌘R)")
                    .disabled(servers.isEmpty || store.isAnyBusy)
                    .pointingHandCursor()
            }
        }
        .sheet(isPresented: $showMultiDeploy) {
            MultiDeploySheet(
                repoName: repo.name,
                candidates: deployCandidates,
                commands: repo.additionalCommands,
                usesPM2: repo.usesPM2,
                onFinish: { startAll(rescan: false) }
            )
        }
        .onAppear { startAll(rescan: false) }
        .onDisappear { store.cancelAll() }
        .task {
            for await _ in NotificationCenter.default.notifications(named: .gitHubTokenDidChange) {
                refreshGitHubStatus()
            }
        }
    }
    
    private func leave () {
        guard let action = pendingLeave else { return }
        pendingLeave = nil
        envDrafts.discardAll(in: envLocationIDs)
        
        switch action {
        case .section(let newSection):
            section = newSection
        case .back:
            dismiss()
        }
    }
    
    private var deployContent: some View {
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
        .contextMenu(forSelectionType: Server.ID.self) { ids in
            serverMenu(ids)
        }
        .sheet(item: $contextDeploy) { request in
            DeploySheet(request: request) {
                if let id = contextDeployServer {
                    start(id, rescan: false)
                }
            }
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
                ServerInspector(
                    server: server,
                    repo: repo,
                    store: store,
                    onDeployed: { start(server.persistentModelID, rescan: false) }
                ) { selection = nil }
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
            }
        }
    }
    
    @ViewBuilder
    private func serverMenu (_ ids: Set<Server.ID>) -> some View {
        if let id = ids.first, let server = servers.first(where: { $0.id == id }) {
            let modelID = server.persistentModelID
            
            Button("Rescan This Server", systemImage: "arrow.clockwise") {
                start(modelID, rescan: true)
            }
            .disabled(store.isBusy(modelID))
            Button("Show Details", systemImage: "sidebar.right") {
                selection = id
            }
            
            Divider()
            
            deployItems(for: server)
            
            Divider()
            
            Button("Copy Host", systemImage: "doc.on.doc") {
                Clipboard.copy(server.host)
            }
            Button("Copy SSH Command", systemImage: "terminal") {
                Clipboard.copy(server.sshCommand)
            }
            copyPathItems(for: server)
        }
    }
    
    private func foundStates (for server: Server) -> [PathState] {
        if case .found(let states) = store.status(for: server.persistentModelID) {
            return states
        }
        return []
    }
    
    private func deployBlocks (for server: Server, state: PathState) -> (processes: [PM2Process], pull: String?, restart: String?) {
        let deployment = repo.deployments.first { $0.server === server && $0.path == state.path }
        let processes = resolvedPM2Processes(state.pm2, path: state.path, deployment: deployment)
        let pull = pullBlockReason(for: state, processes: processes, repo: repo)
        let restart = restartBlockReason(processes: processes, repo: repo)
        return (processes, pull, restart)
    }
    
    private func presentDeploy (server: Server, state: PathState, processes: [PM2Process], pull: Bool) {
        contextDeployServer = server.persistentModelID
        contextDeploy = makeDeployRequest(repo: repo, server: server, state: state, processes: processes, pull: pull)
    }
    
    @ViewBuilder
    private func deployItems (for server: Server) -> some View {
        let states = foundStates(for: server)
        let isBusy = store.isBusy(server.persistentModelID)
        
        if states.count > 1 {
            Menu(repo.pullActionTitle, systemImage: "arrow.down.circle") {
                ForEach(states, id: \.path) { state in
                    let blocks = deployBlocks(for: server, state: state)
                    Button(state.path) {
                        presentDeploy(server: server, state: state, processes: blocks.processes, pull: true)
                    }
                    .disabled(blocks.pull != nil || isBusy)
                }
            }
            if repo.usesPM2 {
                Menu("Restart Only", systemImage: "arrow.clockwise.circle") {
                    ForEach(states, id: \.path) { state in
                        let blocks = deployBlocks(for: server, state: state)
                        Button(state.path) {
                            presentDeploy(server: server, state: state, processes: blocks.processes, pull: false)
                        }
                        .disabled(blocks.restart != nil || isBusy)
                    }
                }
            }
        } else if let state = states.first {
            let blocks = deployBlocks(for: server, state: state)
            Button("\(repo.pullActionTitle)…", systemImage: "arrow.down.circle") {
                presentDeploy(server: server, state: state, processes: blocks.processes, pull: true)
            }
            .disabled(blocks.pull != nil || isBusy)
            if repo.usesPM2 {
                Button("Restart Only…", systemImage: "arrow.clockwise.circle") {
                    presentDeploy(server: server, state: state, processes: blocks.processes, pull: false)
                }
                .disabled(blocks.restart != nil || isBusy)
            }
            if let reason = blocks.pull ?? blocks.restart {
                Text(reason)
            }
        } else {
            Button("\(repo.pullActionTitle)…", systemImage: "arrow.down.circle") { }
                .disabled(true)
            if repo.usesPM2 {
                Button("Restart Only…", systemImage: "arrow.clockwise.circle") { }
                    .disabled(true)
            }
            Text(isBusy ? "Checking the server…" : "No deploy folder found on this server.")
        }
    }
    
    @ViewBuilder
    private func copyPathItems (for server: Server) -> some View {
        let paths = foundStates(for: server).map(\.path)
        if paths.count > 1 {
            Menu("Copy Path", systemImage: "folder") {
                ForEach(paths, id: \.self) { path in
                    Button(path) {
                        Clipboard.copy(path)
                    }
                }
            }
        } else if let path = paths.first {
            Button("Copy Path", systemImage: "folder") {
                Clipboard.copy(path)
            }
        }
    }
    
    private var lastChecked: Date? {
        guard !servers.isEmpty else { return nil }
        let dates = servers.compactMap { store.checkedAt[$0.persistentModelID] }
        guard dates.count == servers.count else { return nil }
        return dates.min()
    }
    
    private var envLocations: [EnvLocation] {
        servers.flatMap { server -> [EnvLocation] in
            let key = "\(server.host):\(server.port)|\(server.name)"
            
            func single (_ availability: EnvLocation.Availability) -> [EnvLocation] {
                var location = EnvLocation(id: key, serverName: server.name, host: server.host, path: nil, target: nil, availability: availability, restart: .unavailable(""))
                location.sshCommand = server.sshCommand
                if case .unavailable = availability {
                    location.onRescan = { start(server.persistentModelID, rescan: true) }
                }
                return [location]
            }
            
            switch store.status(for: server.persistentModelID) {
            case .waiting: return single(.busy("Waiting…"))
            case .connecting: return single(.busy("Connecting…"))
            case .scanning: return single(.busy("Scanning…"))
            case .reading: return single(.busy("Reading…"))
            case .notFound(let paths): return single(.unavailable("Not found in \(shortPathList(paths))"))
            case .noProjectsPath: return single(.unavailable("Projects path not set"))
            case .failed(let message): return single(.unavailable(message))
            case .found(let states):
                return states.map { state in
                    let deployment = repo.deployments.first { $0.server === server && $0.path == state.path }
                    let processes = resolvedPM2Processes(state.pm2, path: state.path, deployment: deployment)
                    let restart: EnvLocation.Restart
                    switch state.pm2 {
                    case _ where !repo.usesPM2:
                        restart = .unavailable("This repository is set to restart nothing after changes.")
                    case .missing:
                        restart = .unavailable(server.useSudo
                            ? "pm2 command not found for root on this server."
                            : "pm2 command not found for \(server.username). If PM2 runs as root, turn on Use sudo for this server.")
                    case .failed:
                        restart = .unavailable("Couldn't read the PM2 process list. Try rescan.")
                    case .processes where processes.isEmpty:
                        restart = .unavailable("Choose the PM2 process for this folder in the Deploy tab first.")
                    case .processes:
                        restart = .ready(makeDeployRequest(repo: repo, server: server, state: state, processes: processes, pull: false))
                    }
                    
                    return EnvLocation(
                        id: "\(key)|\(state.path)",
                        serverName: server.name,
                        host: server.host,
                        path: state.path,
                        target: SSHTarget(server),
                        availability: .ready,
                        restart: restart,
                        sshCommand: server.sshCommand,
                        onRescan: { start(server.persistentModelID, rescan: true) }
                    )
                }
            }
        }
    }
    
    private var deployCandidates: [DeployCandidate] {
        servers.flatMap { server -> [DeployCandidate] in
            guard case .found(let states) = store.status(for: server.persistentModelID) else { return [] }
            
            return states.map { state in
                let deployment = repo.deployments.first { $0.server === server && $0.path == state.path }
                let processes = resolvedPM2Processes(state.pm2, path: state.path, deployment: deployment)
                let block = pullBlockReason(for: state, processes: processes, repo: repo)
                var isBehind = false
                if case .behind = state.remote { isBehind = true }
                
                return DeployCandidate(
                    id: "\(server.host):\(server.port)|\(server.name)|\(state.path)",
                    serverKey: "\(server.username)@\(server.host):\(server.port)",
                    serverName: server.name,
                    branch: state.branch,
                    path: state.path,
                    statusText: candidateStatus(for: state),
                    blockReason: block,
                    request: makeDeployRequest(repo: repo, server: server, state: state, processes: processes, pull: true),
                    selectedByDefault: block == nil && isBehind
                )
            }
        }
    }
    
    private func candidateStatus (for state: PathState) -> String {
        switch state.conflict {
        case .inProgress: return "Conflict"
        case .willConflict: return "Will conflict"
        case nil: break
        }
        
        switch state.remote {
        case .checking: return "Checking…"
        case .upToDate: return "Up to date"
        case .behind(let count): return "Behind \(count)"
        case .ahead(let count): return "Ahead \(count)"
        case .diverged: return "Diverged"
        case .detached: return "Detached"
        case .unpushed: return "Unpushed"
        case .needsToken: return "Not checked: no GitHub token"
        case .invalidToken: return "Not checked: invalid GitHub token"
        case .failed: return "GitHub error"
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
            let (remote, incomingFiles) = await remoteInfo(for: states[index])
            guard !Task.isCancelled else { return }
            states[index].remote = remote
            states[index].incomingFiles = incomingFiles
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
        let projectsPaths = server.scanPaths
        let projectsPath = projectsPaths.joined(separator: ", ")
        let savedDeployments = repo.deployments.filter { $0.server === server }
        let knownPaths = rescan ? [] : savedDeployments.map(\.path)
        let store = store
        
        store.statuses[id] = .connecting
        
        do {
            let inspection = try await SSHService.inspect(
                target,
                remoteURL: repo.remoteURL,
                knownPaths: knownPaths,
                projectsPaths: projectsPaths
            ) { phase in
                switch phase {
                case .scanning: store.statuses[id] = .scanning(projectsPaths)
                case .reading: store.statuses[id] = .reading
                }
            }
            try Task.checkCancellation()
            store.checkedAt[id] = .now
            
            switch inspection {
            case .noProjectsPath:
                store.statuses[id] = .noProjectsPath
            case .missingDirectory:
                store.statuses[id] = .failed(projectsPaths.count == 1 ? "Folder \(projectsPath) not found on server" : "None of these folders exist on the server: \(projectsPath)")
            case .notFound:
                savedDeployments.forEach(context.delete)
                store.statuses[id] = .notFound(projectsPaths)
            case .found(let gitStates, let discovered, let pm2):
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
                        operation: state.operation,
                        changes: state.changes,
                        pm2: pm2,
                        remote: state.sha.isEmpty ? .failed("Not a git repository anymore. Try rescan.") : .checking
                    )
                }
                await updateRemoteStates(id, states: states)
            }
        } catch {
            guard !Task.isCancelled else { return }
            store.checkedAt[id] = .now
            store.statuses[id] = .failed(error.localizedDescription)
        }
    }
    
    private func remoteInfo (for state: PathState) async -> (RemoteState, [IncomingFile]) {
        guard state.branch != "HEAD" else { return (.detached, []) }
        
        let token = GitHubService.savedToken()
        let hasToken = !(token ?? "").isEmpty
        
        do {
            let comparison = try await GitHubService.compare(
                remoteURL: repo.remoteURL,
                base: state.sha,
                head: state.branch,
                token: token
            )
            let incoming = (comparison.files ?? []).map { IncomingFile(path: $0.filename, status: $0.status) }
            
            switch comparison.status {
            case "identical": return (.upToDate, [])
            case "ahead": return (.behind(comparison.aheadBy), incoming)
            case "behind": return (.ahead(comparison.behindBy), [])
            default: return (.diverged(behind: comparison.aheadBy, ahead: comparison.behindBy), incoming)
            }
        } catch GitHubError.notFound where !hasToken {
            return (.needsToken, [])
        } catch GitHubError.notFound {
            let canAccess = await GitHubService.canAccessRepo(remoteURL: repo.remoteURL, token: token)
            return (canAccess ? .unpushed : .failed("Your GitHub token has no access to this repository"), [])
        } catch GitHubError.rateLimited where !hasToken {
            return (.needsToken, [])
        } catch GitHubError.invalidToken {
            return (.invalidToken, [])
        } catch {
            return (.failed(error.localizedDescription), [])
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
        if state.conflict != nil {
            dot(.red)
        } else {
            remoteIndicator(for: state)
        }
    }
    
    @ViewBuilder
    private func remoteIndicator (for state: PathState) -> some View {
        switch state.remote {
        case .checking:
            ProgressView().controlSize(.mini)
        case .upToDate:
            dot(state.modifiedFiles.isEmpty ? .green : .orange)
        case .behind:
            dot(.yellow)
        case .ahead, .diverged, .detached, .unpushed:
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
        case .scanning(let paths):
            Text("Scanning \(shortPathList(paths))…")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(paths.joined(separator: "\n"))
        case .reading:
            Text("Reading git status…").foregroundStyle(.secondary)
        case .found(let states):
            let paths = states.map(\.path)
            Text(shortPathList(paths))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(paths.joined(separator: "\n"))
        case .notFound(let paths):
            Text("Not found in \(shortPathList(paths))")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(paths.joined(separator: "\n"))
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
                switch state.conflict {
                case .inProgress:
                    StatusBadge(text: "Conflict", color: .red)
                case .willConflict:
                    StatusBadge(text: "Will conflict", color: .red)
                case nil:
                    remoteBadge(for: state.remote)
                }
                let modified = state.modifiedFiles.count
                if modified > 0, state.conflict == nil {
                    StatusBadge(text: "\(modified) \(modified == 1 ? "change" : "changes")", color: .orange)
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
        case .unpushed:
            StatusBadge(text: "Unpushed", color: .orange)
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
    let repo: Repo
    let store: DiscoveryStore
    let onDeployed: () -> Void
    let onClose: () -> Void
    
    @State private var deployRequest: DeployRequest?
    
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
        .sheet(item: $deployRequest) { request in
            DeploySheet(request: request, onFinish: onDeployed)
        }
    }
    
    @ViewBuilder
    private var content: some View {
        switch store.status(for: id) {
        case .waiting:
            InspectorRow(title: "Status", value: "Waiting…")
        case .connecting:
            InspectorRow(title: "Status", value: "Connecting…")
        case .scanning(let paths):
            InspectorRow(title: "Status", value: "Scanning \(fullPathList(paths))")
        case .reading:
            InspectorRow(title: "Status", value: "Reading git status…")
        case .notFound(let paths):
            InspectorRow(title: "Status", value: "Repository not found in \(fullPathList(paths))")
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
                    conflictRow(for: state)
                    if repo.usesPM2 {
                        PM2Section(
                            snapshot: state.pm2,
                            path: state.path,
                            server: server,
                            repo: repo,
                            deployment: deployment(for: state)
                        )
                    }
                    actions(for: state)
                    fileLists(for: state)
                }
            }
        }
    }
    
    private func deployment (for state: PathState) -> Deployment? {
        repo.deployments.first { $0.server === server && $0.path == state.path }
    }
    
    @ViewBuilder
    private func actions (for state: PathState) -> some View {
        let processes = resolvedPM2Processes(state.pm2, path: state.path, deployment: deployment(for: state))
        let pullBlock = pullBlockReason(for: state, processes: processes, repo: repo)
        let restartBlock = repo.usesPM2 ? restartBlockReason(processes: processes, repo: repo) : nil
        
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(repo.pullActionTitle, systemImage: "arrow.down.circle") {
                    deployRequest = makeRequest(for: state, processes: processes, pull: true)
                }
                .buttonStyle(.borderedProminent)
                .disabled(pullBlock != nil || store.isBusy(id))
                .pointerStyle(.link)
                
                if repo.usesPM2 {
                    Button("Restart only", systemImage: "arrow.clockwise.circle") {
                        deployRequest = makeRequest(for: state, processes: processes, pull: false)
                    }
                    .disabled(restartBlock != nil || store.isBusy(id))
                    .pointerStyle(.link)
                }
            }
            
            if let reason = pullBlock ?? restartBlock {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    
    private func makeRequest (for state: PathState, processes: [PM2Process], pull: Bool) -> DeployRequest {
        makeDeployRequest(repo: repo, server: server, state: state, processes: processes, pull: pull)
    }
    
    @ViewBuilder
    private func conflictRow (for state: PathState) -> some View {
        switch state.conflict {
        case .inProgress(let operation, let files):
            InspectorRow(
                title: "Conflict",
                value: inProgressMessage(operation: operation, files: files),
                color: .red
            )
        case .willConflict(let files):
            InspectorRow(
                title: "Conflict",
                value: "\(files.count) \(files.count == 1 ? "file was" : "files were") changed on the server and on GitHub. Pulling will fail until the server changes are resolved.",
                color: .red
            )
        case nil:
            if !state.modifiedFiles.isEmpty, !state.incomingFiles.isEmpty {
                InspectorRow(title: "Conflict", value: "None expected. Server changes don't touch the files changed on GitHub.", color: .green)
            }
        }
    }
    
    private func inProgressMessage (operation: GitOperation, files: [String]) -> String {
        let action: String
        switch operation {
        case .merge: action = "An unfinished merge is in progress on the server."
        case .rebase: action = "An unfinished rebase is in progress on the server."
        case .none: action = "The server has unresolved conflicts."
        }
        guard !files.isEmpty else { return action }
        return "\(action) \(files.count) conflicted \(files.count == 1 ? "file" : "files")."
    }
    
    @ViewBuilder
    private func fileLists (for state: PathState) -> some View {
        let overlapping = Set(state.overlappingFiles)
        
        if state.changes.isEmpty {
            InspectorRow(title: "Changed on server", value: "None")
        } else {
            FileList(
                title: "Changed on server (not committed)",
                files: state.unmergedFiles.map { FileItem(path: $0, note: "conflicted", color: .red) }
                    + state.modifiedFiles.map { FileItem(path: $0, note: nil, color: overlapping.contains($0) ? .red : .orange) }
                    + state.untrackedFiles.map { FileItem(path: $0, note: "new", color: .secondary) }
            )
        }
        
        if !state.incomingFiles.isEmpty {
            FileList(
                title: "Changed on GitHub (not pulled yet)",
                files: state.incomingFiles.map { FileItem(path: $0.path, note: $0.status, color: overlapping.contains($0.path) ? .red : .primary) }
            )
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
        case .unpushed:
            InspectorRow(title: "GitHub", value: "The server's current commit isn't on GitHub. The server has local commits that were never pushed.", color: .orange)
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

private func restartBlockReason (processes: [PM2Process], repo: Repo) -> String? {
    guard repo.usesPM2 else { return "This repository is set to restart nothing after pull." }
    return processes.isEmpty ? "Choose the PM2 process first." : nil
}

private func pullBlockReason (for state: PathState, processes: [PM2Process], repo: Repo) -> String? {
    if state.sha.isEmpty { return "This folder isn't a git repository anymore. Try rescan." }
    if state.conflict != nil { return "Resolve the conflict on the server before pulling." }
    
    switch state.remote {
    case .checking: return "Checking GitHub…"
    case .upToDate: return "Already up to date with GitHub."
    case .ahead, .diverged, .unpushed: return "The server has commits that aren't on GitHub, so a fast-forward pull isn't possible."
    case .detached: return "The server isn't on a branch, so it can't be pulled."
    case .failed: return "Couldn't check GitHub for this repository."
    case .behind, .needsToken, .invalidToken: break
    }
    
    return repo.usesPM2 && processes.isEmpty ? "Choose the PM2 process first." : nil
}

private func makeDeployRequest (repo: Repo, server: Server, state: PathState, processes: [PM2Process], pull: Bool) -> DeployRequest {
    let targets = repo.usesPM2 ? processes.map { PM2Target(name: $0.name, action: $0.restartAction) } : []
    let commands = pull ? repo.additionalCommands : []
    let restartLine = targets.map { "pm2 \($0.action) \($0.name)" }.joined(separator: ", ")
    
    var summary: [String] = []
    var warnings: [String] = []
    
    if pull {
        if case .behind(let count) = state.remote {
            summary.append("Pull \(count) \(count == 1 ? "commit" : "commits") from \(state.branch) with git pull --ff-only")
        } else {
            summary.append("Pull from \(state.branch) with git pull --ff-only")
            warnings.append("MayDesk couldn't check GitHub for new commits. The pull will run anyway and stops safely if it can't fast-forward.")
        }
        if !commands.isEmpty {
            summary.append("Run \(commands.count) additional \(commands.count == 1 ? "command" : "commands"): \(commands.joined(separator: " → "))")
        }
        let modified = state.modifiedFiles.count
        if modified > 0 {
            warnings.append("\(modified) local \(modified == 1 ? "change" : "changes") on the server will be kept.")
        }
    }
    if targets.isEmpty {
        summary.append("Nothing is restarted. Changes are live once the files are pulled.")
    } else {
        summary.append("Then \(restartLine)")
        summary.append("Check that PM2 reports the \(targets.count == 1 ? "process" : "processes") as online")
    }
    
    if server.useSudo {
        warnings.append("Runs as root via sudo.")
    }
    
    return DeployRequest(
        title: pull ? "\(repo.pullActionTitle) \(repo.name)" : "Restart \(repo.name)",
        serverName: "\(server.name) · \(state.path)",
        target: SSHTarget(server),
        plan: DeployPlan(
            path: state.path,
            pull: pull,
            commands: commands,
            processes: targets,
            githubToken: pull ? GitHubService.savedToken() : nil
        ),
        summary: summary,
        warnings: warnings
    )
}

private func manualPM2Matches (in processes: [PM2Process], deployment: Deployment?) -> [PM2Process] {
    guard let names = deployment?.pm2ProcessNames, !names.isEmpty else { return [] }
    return processes.filter { names.contains($0.name) }
}

private func resolvedPM2Processes (_ snapshot: PM2Snapshot, path: String, deployment: Deployment?) -> [PM2Process] {
    guard case .processes(let processes) = snapshot else { return [] }
    let manual = manualPM2Matches(in: processes, deployment: deployment)
    return manual.isEmpty ? processes.filter { $0.runs(from: path) } : manual
}

private struct PM2Section: View {
    let snapshot: PM2Snapshot
    let path: String
    let server: Server
    let repo: Repo
    let deployment: Deployment?
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PM2")
                .font(.caption)
                .foregroundStyle(.secondary)
            
            switch snapshot {
            case .missing:
                Text(server.useSudo
                     ? "pm2 command not found for root on this server."
                     : "pm2 command not found for \(server.username). If PM2 runs as root, turn on Use sudo for this server.")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            case .failed(let message):
                Text(message)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            case .processes(let processes):
                processContent(processes)
            }
        }
    }
    
    @ViewBuilder
    private func processContent (_ processes: [PM2Process]) -> some View {
        let manual = manualPM2Matches(in: processes, deployment: deployment)
        let automatic = processes.filter { $0.runs(from: path) }
        
        if !manual.isEmpty {
            ForEach(manual, id: \.self) { ProcessRow(process: $0) }
            HStack(spacing: 8) {
                Text("Chosen manually").font(.caption).foregroundStyle(.secondary)
                if !automatic.isEmpty {
                    Button("Use detected") { setManual([]) }
                        .buttonStyle(.link)
                        .font(.caption)
                        .pointerStyle(.link)
                }
                chooseMenu(processes, title: "Change")
            }
        } else if !automatic.isEmpty {
            ForEach(automatic, id: \.self) { ProcessRow(process: $0) }
            Text(automatic.count == 1 ? "Detected automatically" : "Detected automatically. All \(automatic.count) processes will be restarted.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if processes.isEmpty {
            Text("No PM2 processes are running on this server.")
                .foregroundStyle(.orange)
        } else {
            Text("No PM2 process runs from this folder. Choose the process to restart for this repository.")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            chooseMenu(processes, title: "Choose process")
        }
    }
    
    private func chooseMenu (_ processes: [PM2Process], title: String) -> some View {
        Menu(title) {
            ForEach(recommendations(from: processes), id: \.self) { process in
                Button("\(process.name) (id \(process.id)) · \(process.cwd)") {
                    setManual([process.name])
                }
            }
        }
        .menuStyle(.button)
        .fixedSize()
        .pointerStyle(.link)
    }
    
    private func setManual (_ names: [String]) {
        deployment?.pm2ProcessNames = names
    }
    
    private func recommendations (from processes: [PM2Process]) -> [PM2Process] {
        let folderName = (path as NSString).lastPathComponent.lowercased()
        let repoName = repo.name.lowercased()
        let projectsPaths = server.scanPaths
        
        func score (_ process: PM2Process) -> Int {
            let name = process.name.lowercased()
            var score = 0
            if name.contains(folderName) || folderName.contains(name) { score += 2 }
            if name.contains(repoName) || repoName.contains(name) { score += 2 }
            if projectsPaths.contains(where: { process.cwd.hasPrefix($0) }) { score += 1 }
            return score
        }
        
        return processes.sorted {
            let left = score($0), right = score($1)
            return left != right ? left > right : $0.name < $1.name
        }
    }
}

private struct ProcessRow: View {
    let process: PM2Process
    
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(process.name).fontWeight(.medium)
                Text("id \(process.id)").font(.caption).foregroundStyle(.secondary)
                StatusBadge(text: process.status, color: process.status == "online" ? .green : .red)
            }
            Text("\(process.isCluster ? "cluster" : "fork") mode · will \(process.restartAction) · \(process.restarts) restarts")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(process.cwd)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(process.cwd)
        }
        .textSelection(.enabled)
    }
}

private struct FileItem: Hashable {
    let path: String
    let note: String?
    let color: Color
}

private struct FileList: View {
    let title: String
    let files: [FileItem]
    
    private let limit = 50
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title) · \(files.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
            
            ForEach(files.prefix(limit), id: \.self) { file in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(file.path)
                        .font(.callout.monospaced())
                        .foregroundStyle(file.color)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(file.path)
                    if let note = file.note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .textSelection(.enabled)
            }
            
            if files.count > limit {
                Text("+\(files.count - limit) more")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
