//
//  MultiDeploySheet.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import SwiftUI

struct DeployCandidate: Identifiable {
    let id: String
    let serverKey: String
    let serverName: String
    let branch: String
    let path: String
    let statusText: String
    let blockReason: String?
    let request: DeployRequest
    let selectedByDefault: Bool
}

enum MultiDeployMode: String, CaseIterable, Identifiable {
    case oneByOne
    case allAtOnce
    
    var id: String { rawValue }
    
    var title: String {
        switch self {
        case .oneByOne: return "One by one, pause when a server fails"
        case .allAtOnce: return "All at once"
        }
    }
}

private enum FailureDecision {
    case retry
    case skip
    case stop
}

@MainActor
@Observable
private final class MultiDeployRun {
    enum Status: Equatable {
        case pending
        case running(String)
        case succeeded
        case failed(String?)
        case skipped
        case notRun
    }
    
    struct Item: Identifiable {
        let candidate: DeployCandidate
        var status: Status = .pending
        var log = ""
        
        var id: String { candidate.id }
    }
    
    enum Phase: Equatable {
        case running
        case waitingDecision(String)
        case finished
    }
    
    var items: [Item]
    var phase: Phase = .running
    
    @ObservationIgnored private var continuation: CheckedContinuation<FailureDecision, Never>?
    private let logLimit = 200_000
    
    init (candidates: [DeployCandidate]) {
        items = candidates.map { Item(candidate: $0) }
    }
    
    var succeededCount: Int { items.filter { $0.status == .succeeded }.count }
    var failedCount: Int { items.filter { if case .failed = $0.status { true } else { false } }.count }
    
    func start (mode: MultiDeployMode) async {
        switch mode {
        case .oneByOne:
            await runOneByOne()
        case .allAtOnce:
            await runAllAtOnce()
        }
        phase = .finished
    }
    
    func decide (_ decision: FailureDecision) {
        continuation?.resume(returning: decision)
        continuation = nil
    }
    
    private func runOneByOne () async {
        var index = 0
        while index < items.count {
            let succeeded = await run(items[index].id)
            if succeeded {
                index += 1
                continue
            }
            
            phase = .waitingDecision(items[index].id)
            let decision = await withCheckedContinuation { continuation = $0 }
            phase = .running
            
            switch decision {
            case .retry:
                continue
            case .skip:
                index += 1
            case .stop:
                for remaining in items.indices where remaining > index {
                    items[remaining].status = .notRun
                }
                return
            }
        }
    }
    
    private func runAllAtOnce () async {
        let groups = Dictionary(grouping: items.map(\.id)) { id in
            items.first { $0.id == id }?.candidate.serverKey ?? id
        }
        
        await withTaskGroup(of: Void.self) { group in
            for ids in groups.values {
                group.addTask { @MainActor in
                    for id in ids {
                        _ = await self.run(id)
                    }
                }
            }
        }
    }
    
    private func run (_ id: String) async -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        let request = items[index].candidate.request
        
        items[index].status = .running("Connecting…")
        items[index].log = ""
        
        do {
            let succeeded = try await SSHService.deploy(request.target, plan: request.plan) { [weak self] event in
                self?.handle(event, for: id)
            }
            update(id) { $0.status = succeeded ? .succeeded : .failed(nil) }
            return succeeded
        } catch {
            update(id) {
                $0.log += "\n\(error.localizedDescription)\n"
                $0.status = .failed(error.localizedDescription)
            }
            return false
        }
    }
    
    private func handle (_ event: DeployEvent, for id: String) {
        update(id) { item in
            switch event {
            case .started(let step):
                let title = Self.title(for: step, plan: item.candidate.request.plan)
                item.status = .running(title)
                item.log += "\n$ \(title)\n"
            case .output(let text):
                item.log += text
            case .finished(let step, let success):
                if !success {
                    item.status = .failed("\(Self.title(for: step, plan: item.candidate.request.plan)) failed")
                }
            }
            if item.log.count > logLimit {
                item.log = String(item.log.suffix(logLimit))
            }
        }
    }
    
    private func update (_ id: String, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }
    
    static func title (for step: DeployStep, plan: DeployPlan) -> String {
        switch step {
        case .pull: return "git pull --ff-only"
        case .command(_, let command): return command
        case .restart(let name):
            let action = plan.processes.first { $0.name == name }?.action ?? "restart"
            return "pm2 \(action) \(name)"
        case .verify: return "Check PM2 status"
        }
    }
}

struct MultiDeploySheet: View {
    let repoName: String
    let candidates: [DeployCandidate]
    let commands: [String]
    var usesPM2 = true
    let onFinish: () -> Void
    
    @Environment(\.dismiss) private var dismiss
    
    @State private var selected: Set<String> = []
    @State private var mode: MultiDeployMode = .oneByOne
    @State private var run: MultiDeployRun?
    @State private var shownLogID: String?
    
    private var branches: [String] {
        let primary = ["main", "master"]
        return Array(Set(candidates.map(\.branch))).sorted { left, right in
            let leftRank = primary.firstIndex(of: left) ?? primary.count
            let rightRank = primary.firstIndex(of: right) ?? primary.count
            return leftRank != rightRank ? leftRank < rightRank : left < right
        }
    }
    
    private var actionTitle: String {
        usesPM2 ? "Pull & Restart" : "Pull"
    }
    
    private var isLocked: Bool {
        guard let run else { return false }
        return run.phase != .finished
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(actionTitle) \(repoName)").font(.title3.weight(.semibold))
                Text("Each server runs: \((["git pull --ff-only"] + commands + (usesPM2 ? ["pm2 restart/reload", "check online"] : [])).joined(separator: " → "))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            if let run {
                progressContent(run)
            } else {
                selectionContent
            }
            
            footer
        }
        .padding(20)
        .frame(width: 680, height: 560)
        .interactiveDismissDisabled(isLocked)
        .onAppear {
            selected = Set(candidates.filter(\.selectedByDefault).map(\.id))
        }
    }
    
    private var selectionContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(branches, id: \.self) { branch in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(branch.isEmpty ? "Unknown branch" : branch)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(candidates.filter { $0.branch == branch }) { candidate in
                                candidateRow(candidate)
                            }
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(.fill.quaternary, in: .rect(cornerRadius: 8))
            
            Picker("Mode", selection: $mode) {
                ForEach(MultiDeployMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.radioGroup)
            
            Text(mode == .oneByOne
                 ? "If a server fails, MayDesk pauses so you can retry it, skip it, or stop. Servers not processed yet stay untouched."
                 : "Servers run at the same time. Folders on the same server still run one after another.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    
    private func candidateRow (_ candidate: DeployCandidate) -> some View {
        Toggle(isOn: Binding(
            get: { selected.contains(candidate.id) },
            set: { isOn in
                if isOn { selected.insert(candidate.id) } else { selected.remove(candidate.id) }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(candidate.serverName).fontWeight(.medium)
                    Text(candidate.statusText).font(.caption).foregroundStyle(.secondary)
                }
                Text(candidate.blockReason ?? candidate.path)
                    .font(.caption)
                    .foregroundStyle(candidate.blockReason == nil ? Color.secondary : Color.orange)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(candidate.blockReason ?? candidate.path)
            }
        }
        .toggleStyle(.checkbox)
        .disabled(candidate.blockReason != nil)
    }
    
    private func progressContent (_ run: MultiDeployRun) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(run.items) { item in
                        HStack(spacing: 8) {
                            statusIcon(item.status).frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.candidate.serverName).fontWeight(.medium)
                                    Text(item.candidate.branch).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(statusText(item.status))
                                    .font(.caption)
                                    .foregroundStyle(statusColor(item.status))
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(shownLogID == item.id ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                        .onTapGesture { shownLogID = item.id }
                        .pointerStyle(.link)
                    }
                }
                .padding(4)
            }
            .frame(height: 160)
            .background(.fill.quaternary, in: .rect(cornerRadius: 8))
            
            if case .waitingDecision(let id) = run.phase, let item = run.items.first(where: { $0.id == id }) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("\(item.candidate.serverName) failed. What next?")
                    Spacer()
                    Button("Retry") { run.decide(.retry) }
                    Button("Skip & continue") { run.decide(.skip) }
                    Button("Stop", role: .destructive) { run.decide(.stop) }
                }
                .padding(10)
                .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
            }
            
            logView(run)
        }
    }
    
    private func logView (_ run: MultiDeployRun) -> some View {
        let item = run.items.first { $0.id == shownLogID } ?? run.items.first { if case .running = $0.status { true } else { false } } ?? run.items.first
        return VStack(alignment: .leading, spacing: 4) {
            Text("Log · \(item?.candidate.serverName ?? "")  (click a server above to switch)")
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    Text(item?.log.isEmpty == false ? item?.log ?? "" : " ")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                    Color.clear.frame(height: 1).id("bottom")
                }
                .background(.fill.quaternary, in: .rect(cornerRadius: 8))
                .onChange(of: item?.log) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
    }
    
    @ViewBuilder
    private var footer: some View {
        HStack {
            if let run {
                switch run.phase {
                case .running, .waitingDecision:
                    ProgressView().controlSize(.small)
                    Text("Running… Don't close MayDesk.").foregroundStyle(.secondary)
                case .finished:
                    Label("\(run.succeededCount) succeeded · \(run.failedCount) failed", systemImage: run.failedCount == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(run.failedCount == 0 ? .green : .orange)
                }
            } else {
                Text("\(selected.count) selected").foregroundStyle(.secondary)
            }
            
            Spacer()
            
            if run == nil {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Start") { start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty)
            } else {
                Button("Close") { dismiss() }
                    .disabled(isLocked)
            }
        }
    }
    
    private func start () {
        let chosen = candidates.filter { selected.contains($0.id) }
        let newRun = MultiDeployRun(candidates: chosen)
        run = newRun
        let mode = mode
        let activity = ActivityTracker.shared.begin("\(actionTitle) \(repoName)")
        Task {
            await newRun.start(mode: mode)
            ActivityTracker.shared.end(activity)
            onFinish()
        }
    }
    
    @ViewBuilder
    private func statusIcon (_ status: MultiDeployRun.Status) -> some View {
        switch status {
        case .pending, .notRun:
            Image(systemName: "circle").foregroundStyle(.secondary)
        case .running:
            ProgressView().controlSize(.mini)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .skipped:
            Image(systemName: "forward.circle").foregroundStyle(.secondary)
        }
    }
    
    private func statusText (_ status: MultiDeployRun.Status) -> String {
        switch status {
        case .pending: return "Waiting"
        case .running(let step): return step
        case .succeeded: return "Done"
        case .failed(let message): return message ?? "Failed"
        case .skipped: return "Skipped"
        case .notRun: return "Not run"
        }
    }
    
    private func statusColor (_ status: MultiDeployRun.Status) -> Color {
        switch status {
        case .failed: return .red
        case .succeeded: return .green
        default: return .secondary
        }
    }
}

#Preview {
    let server = Server(name: "Primary MIFA", host: "10.11.10.11", username: "deploy")
    let plan = DeployPlan(path: "/var/www/html/api/maydesk-api", pull: true, commands: [], processes: [], githubToken: nil)
    let request = DeployRequest(title: "", serverName: "", target: SSHTarget(server), plan: plan, summary: [], warnings: [])
    MultiDeploySheet(
        repoName: "maydesk-api",
        candidates: [
            DeployCandidate(id: "1", serverKey: "a", serverName: "Primary MIFA", branch: "main", path: "/var/www/html/api/maydesk-api", statusText: "Behind 4", blockReason: nil, request: request, selectedByDefault: true),
            DeployCandidate(id: "2", serverKey: "b", serverName: "Primary BIB", branch: "main", path: "/var/www/html/api/maydesk-api", statusText: "Behind 4", blockReason: nil, request: request, selectedByDefault: true),
            DeployCandidate(id: "3", serverKey: "c", serverName: "Dev", branch: "main", path: "/srv/api/maydesk-api", statusText: "Will conflict", blockReason: "Resolve the conflict on the server before pulling.", request: request, selectedByDefault: false),
            DeployCandidate(id: "4", serverKey: "a", serverName: "Primary MIFA", branch: "develop", path: "/var/www/html/api/maydesk-api-dev", statusText: "Behind 1", blockReason: nil, request: request, selectedByDefault: true)
        ],
        commands: ["npm ci", "npm run build"],
        onFinish: {}
    )
}
