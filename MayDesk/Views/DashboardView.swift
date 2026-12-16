//
//  DashboardView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 10/12/26.
//

import SwiftUI
import SwiftData

private enum HealthState {
    case loading(previous: ServerHealth?)
    case loaded(ServerHealth)
    case failed(String, previous: ServerHealth?)
    
    var health: ServerHealth? {
        switch self {
        case .loading(let previous): previous
        case .loaded(let health): health
        case .failed(_, let previous): previous
        }
    }
    
    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }
}

private struct ConnectionFailure {
    let message: String
    let triedAt: Date
}

@MainActor
@Observable
private final class HealthStore {
    var states: [PersistentIdentifier: HealthState] = [:]
    var failures: [PersistentIdentifier: ConnectionFailure] = [:]
    
    var isAnyLoading: Bool {
        states.values.contains { $0.isLoading }
    }
    
    func refresh (_ servers: [Server]) async {
        let jobs = servers
            .filter { !(states[$0.persistentModelID]?.isLoading ?? false) }
            .map { (id: $0.persistentModelID, target: SSHTarget($0)) }
        for job in jobs {
            states[job.id] = .loading(previous: states[job.id]?.health)
        }
        
        await withTaskGroup(of: (PersistentIdentifier, Result<ServerHealth, Error>).self) { group in
            for job in jobs {
                group.addTask {
                    do {
                        return (job.id, .success(try await MetricsService.health(of: job.target)))
                    } catch {
                        return (job.id, .failure(error))
                    }
                }
            }
            
            for await (id, result) in group {
                switch result {
                case .success(let health):
                    states[id] = .loaded(health)
                    failures[id] = nil
                case .failure(let error):
                    if Task.isCancelled || error is CancellationError {
                        states[id] = states[id]?.health.map { .loaded($0) }
                    } else {
                        states[id] = .failed(error.localizedDescription, previous: states[id]?.health)
                        failures[id] = ConnectionFailure(message: error.localizedDescription, triedAt: .now)
                    }
                }
            }
        }
    }
}

struct DashboardView: View {
    @Query(sort: \Server.createdAt) private var storedServers: [Server]
    
    @State private var store = HealthStore()
    @State private var tasks: [Task<Void, Never>] = []
    
    private var servers: [Server] {
        storedServers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    
    private var unreachable: [Server] {
        servers.filter { store.failures[$0.persistentModelID] != nil }
    }
    
    private var reachable: [Server] {
        servers.filter { store.failures[$0.persistentModelID] == nil }
    }
    
    private func warnings (for server: Server) -> [MetricWarning] {
        store.states[server.persistentModelID]?.health?.metrics.warnings ?? []
    }
    
    private var needsAttention: [Server] {
        reachable.filter { !warnings(for: $0).isEmpty }
    }
    
    private var healthy: [Server] {
        reachable.filter { warnings(for: $0).isEmpty }
    }
    
    private let columns = [GridItem(.adaptive(minimum: 280), spacing: 16)]
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !unreachable.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Not Connected (\(unreachable.count))", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                            .foregroundStyle(.red)
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(unreachable) { server in
                                if let failure = store.failures[server.persistentModelID] {
                                    UnreachableCard(
                                        server: server,
                                        failure: failure,
                                        isRetrying: store.states[server.persistentModelID]?.isLoading ?? false,
                                        onRetry: { refresh([server]) }
                                    )
                                }
                            }
                        }
                    }
                }
                
                if !needsAttention.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Needs Attention (\(needsAttention.count))", systemImage: "exclamationmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        serverGrid(needsAttention)
                    }
                }
                
                if !healthy.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        if !unreachable.isEmpty || !needsAttention.isEmpty {
                            Text("Healthy (\(healthy.count))")
                                .font(.headline)
                        }
                        serverGrid(healthy)
                    }
                }
            }
            .padding()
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
        .navigationTitle("Dashboard")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Refresh All", systemImage: "arrow.clockwise") {
                    refresh(servers)
                }
                .help("Check all servers again")
                .disabled(servers.isEmpty || store.isAnyLoading)
                .pointingHandCursor()
            }
        }
        .task {
            await store.refresh(servers)
        }
        .onDisappear {
            tasks.forEach { $0.cancel() }
            tasks = []
        }
    }
    
    private func serverGrid (_ list: [Server]) -> some View {
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(list) { server in
                ServerCard(
                    server: server,
                    state: store.states[server.persistentModelID],
                    warnings: warnings(for: server),
                    onRefresh: { refresh([server]) }
                )
            }
        }
    }
    
    private func refresh (_ targets: [Server]) {
        tasks.append(Task { await store.refresh(targets) })
    }
}

private struct ServerCard: View {
    let server: Server
    let state: HealthState?
    let warnings: [MetricWarning]
    let onRefresh: () -> Void
    
    private func warns (_ kind: MetricWarning.Kind) -> Bool {
        warnings.contains { $0.kind == kind }
    }
    
    private var address: String {
        server.port == 22 ? "\(server.username)@\(server.host)" : "\(server.username)@\(server.host):\(server.port)"
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            
            if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(warnings, id: \.self) { warning in
                        Label(warning.message, systemImage: "exclamationmark.triangle.fill")
                    }
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }
            
            if let health = state?.health {
                metrics(health.metrics)
                Divider()
                pm2Summary(health.pm2)
            } else if state?.isLoading ?? true {
                HStack {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Spacer()
                }
                .frame(minHeight: 120)
            }
            
            Spacer(minLength: 0)
            
            footer
        }
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
        .padding(14)
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
        .overlay {
            if warnings.isEmpty {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.separator)
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.orange.opacity(0.6), lineWidth: 1.5)
            }
        }
    }
    
    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    statusDot
                    Text(server.name)
                        .font(.headline)
                        .lineLimit(1)
                }
                Text(address)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(address)
            }
            
            Spacer()
            
            if state?.isLoading ?? false {
                ProgressView().controlSize(.small)
            } else {
                Button("Refresh", systemImage: "arrow.clockwise", action: onRefresh)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Check this server again")
                    .pointerStyle(.link)
            }
        }
    }
    
    @ViewBuilder
    private var statusDot: some View {
        switch state {
        case .loaded:
            Circle().fill(.green).frame(width: 8, height: 8).help("Reachable")
        case .failed(let message, _):
            Circle().fill(.red).frame(width: 8, height: 8).help(message)
        default:
            Circle().fill(.gray.opacity(0.4)).frame(width: 8, height: 8).help("Checking…")
        }
    }
    
    private func metrics (_ metrics: ServerMetrics) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            MetricRow(title: "CPU", percent: metrics.cpuPercent, detail: cpuDetail(metrics), isWarning: warns(.cpu))
            MetricRow(title: "RAM", percent: metrics.memoryPercent, detail: memoryDetail(metrics), isWarning: warns(.memory))
            MetricRow(title: "Disk", percent: metrics.mainDisk?.percent, detail: diskDetail(metrics), isWarning: warns(.disk))
            if let uptime = metrics.uptime {
                HStack {
                    Text("Uptime")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)
                    Text(Self.uptimeText(uptime))
                }
                .font(.caption)
            }
        }
    }
    
    private func cpuDetail (_ metrics: ServerMetrics) -> String {
        var parts: [String] = []
        if let load = metrics.load.first {
            parts.append("load \(load.formatted(.number.precision(.fractionLength(2))))")
        }
        if let count = metrics.cpuCount {
            parts.append("\(count) \(count == 1 ? "core" : "cores")")
        }
        return parts.joined(separator: " · ")
    }
    
    private func memoryDetail (_ metrics: ServerMetrics) -> String {
        guard let used = metrics.memoryUsed, let total = metrics.memoryTotal else { return "" }
        return "\(used.formatted(.byteCount(style: .memory))) / \(total.formatted(.byteCount(style: .memory)))"
    }
    
    private func diskDetail (_ metrics: ServerMetrics) -> String {
        guard let disk = metrics.mainDisk else { return "" }
        let size = "\(disk.used.formatted(.byteCount(style: .file))) / \(disk.total.formatted(.byteCount(style: .file)))"
        return disk.mount == "/" ? size : "\(disk.mount)  \(size)"
    }
    
    private func pm2Summary (_ snapshot: PM2Snapshot) -> some View {
        HStack(spacing: 6) {
            Text("PM2")
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            switch snapshot {
            case .missing:
                Text("Not found on this server")
                    .foregroundStyle(.secondary)
            case .failed(let message):
                Text("Couldn't read")
                    .foregroundStyle(.secondary)
                    .help(message)
            case .processes(let processes):
                if processes.isEmpty {
                    Text("No processes")
                        .foregroundStyle(.secondary)
                } else {
                    PM2Counts(processes: processes)
                }
            }
        }
        .font(.caption)
    }
    
    private var footer: some View {
        HStack {
            if let checkedAt = state?.health?.checkedAt {
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text("Checked \(checkedAt.formatted(.relative(presentation: .named)))")
                }
                .help("Last checked \(checkedAt.formatted(date: .abbreviated, time: .standard))")
            }
            Spacer()
            if server.useSudo {
                Label("sudo", systemImage: "lock.shield")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    
    private static func uptimeText (_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }
}

private struct UnreachableCard: View {
    let server: Server
    let failure: ConnectionFailure
    let isRetrying: Bool
    let onRetry: () -> Void
    
    private var address: String {
        server.port == 22 ? "\(server.username)@\(server.host)" : "\(server.username)@\(server.host):\(server.port)"
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text(server.name)
                    .font(.headline)
                    .lineLimit(1)
            }
            
            Text(address)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(address)
            
            Text(failure.message)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .help(failure.message)
            
            Spacer(minLength: 0)
            
            HStack {
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text("Tried \(failure.triedAt.formatted(.relative(presentation: .named)))")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Last tried \(failure.triedAt.formatted(date: .abbreviated, time: .standard))")
                
                Spacer()
                
                if isRetrying {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Retry", action: onRetry)
                        .controlSize(.small)
                        .pointerStyle(.link)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .padding(14)
        .background(.red.opacity(0.06), in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.red.opacity(0.35))
        }
    }
}

private struct PM2Counts: View {
    let processes: [PM2Process]
    
    private static let main = ["online", "errored", "stopped"]
    
    private func names (_ status: String) -> [String] {
        processes.filter { $0.status == status }.map(\.name).sorted()
    }
    
    private var otherStatuses: [String] {
        Set(processes.map(\.status)).subtracting(Self.main).sorted()
    }
    
    var body: some View {
        HStack(spacing: 10) {
            count("online", label: "online", color: .green)
            count("errored", label: "error", color: .red)
            count("stopped", label: "stopped", color: .gray)
            ForEach(otherStatuses, id: \.self) { status in
                count(status, label: status, color: .orange)
            }
        }
    }
    
    private func count (_ status: String, label: String, color: Color) -> some View {
        let list = names(status)
        return HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text("\(list.count) \(label)")
                .monospacedDigit()
        }
        .opacity(list.isEmpty ? 0.4 : 1)
        .help(list.isEmpty ? "No \(label) processes" : list.joined(separator: ", "))
    }
}

private struct MetricRow: View {
    let title: String
    let percent: Double?
    let detail: String
    var isWarning = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                Text(percent.map { "\(Int($0.rounded()))%" } ?? "–")
                    .monospacedDigit()
                    .fontWeight(.medium)
                    .foregroundStyle(isWarning ? .orange : .primary)
                Spacer()
                Text(detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.caption)
            
            ProgressView(value: min(max(percent ?? 0, 0), 100), total: 100)
                .progressViewStyle(.linear)
                .controlSize(.small)
                .tint(isWarning ? .orange : nil)
        }
    }
}
