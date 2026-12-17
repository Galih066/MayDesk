//
//  DeploySheet.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import SwiftUI

struct DeployRequest: Identifiable {
    let id = UUID()
    let title: String
    let serverName: String
    let target: SSHTarget
    let plan: DeployPlan
    let summary: [String]
    let warnings: [String]
    
    var actionTitle: String {
        guard plan.pull else { return "Restart" }
        return plan.processes.isEmpty ? "Pull" : "Pull & Restart"
    }
}

private enum StepStatus {
    case pending
    case running
    case succeeded
    case failed
}

private enum RunPhase {
    case confirm
    case running
    case succeeded
    case failed(String?)
}

struct DeploySheet: View {
    let request: DeployRequest
    let onFinish: () -> Void
    
    @Environment(\.dismiss) private var dismiss
    
    @State private var phase: RunPhase = .confirm
    @State private var statuses: [DeployStep: StepStatus] = [:]
    @State private var log = ""
    
    private let logLimit = 200_000
    
    private var steps: [DeployStep] {
        var steps: [DeployStep] = []
        if request.plan.pull { steps.append(.pull) }
        steps += request.plan.commands.enumerated().map { DeployStep.command($0.offset, $0.element) }
        steps += request.plan.processes.map { DeployStep.restart($0.name) }
        if !request.plan.processes.isEmpty { steps.append(.verify) }
        return steps
    }
    
    private var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            
            if case .confirm = phase {
                confirmContent
            } else {
                stepList
                logView
            }
            
            footer
        }
        .padding(20)
        .frame(width: 640, height: phaseIsConfirm ? nil : 520)
        .interactiveDismissDisabled(isRunning)
    }
    
    private var phaseIsConfirm: Bool {
        if case .confirm = phase { return true }
        return false
    }
    
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(request.title).font(.title3.weight(.semibold))
            Text(request.serverName).foregroundStyle(.secondary)
        }
    }
    
    private var confirmContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(request.summary.enumerated()), id: \.offset) { index, line in
                    Label(line, systemImage: "\(index + 1).circle")
                }
            }
            
            if !request.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(request.warnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    
    private var stepList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(steps, id: \.self) { step in
                HStack(spacing: 8) {
                    statusIcon(statuses[step] ?? .pending)
                        .frame(width: 16)
                    Text(title(for: step))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }
    
    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(log.isEmpty ? " " : log)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                Color.clear.frame(height: 1).id("bottom")
            }
            .background(.fill.quaternary, in: .rect(cornerRadius: 8))
            .onChange(of: log) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }
    
    @ViewBuilder
    private var footer: some View {
        HStack {
            resultLabel
            Spacer()
            switch phase {
            case .confirm:
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(request.actionTitle) { start() }
                    .keyboardShortcut(.defaultAction)
            case .running:
                Button("Close") { }
                    .disabled(true)
            case .succeeded, .failed:
                Button("Close") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
    
    @ViewBuilder
    private var resultLabel: some View {
        switch phase {
        case .confirm:
            EmptyView()
        case .running:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Running… Don't close MayDesk.").foregroundStyle(.secondary)
            }
        case .succeeded:
            Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message):
            Label(message ?? "Stopped at the failed step. Later steps were not run.", systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
                .lineLimit(2)
        }
    }
    
    @ViewBuilder
    private func statusIcon (_ status: StepStatus) -> some View {
        switch status {
        case .pending:
            Image(systemName: "circle").foregroundStyle(.secondary)
        case .running:
            ProgressView().controlSize(.mini)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
    
    private func title (for step: DeployStep) -> String {
        switch step {
        case .pull: return "git pull --ff-only"
        case .command(_, let command): return command
        case .restart(let name):
            let action = request.plan.processes.first { $0.name == name }?.action ?? "restart"
            return "pm2 \(action) \(name)"
        case .verify: return "Check PM2 status"
        }
    }
    
    private func start () {
        phase = .running
        let target = request.target
        let plan = request.plan
        let activity = ActivityTracker.shared.begin(request.title)
        
        Task {
            defer { ActivityTracker.shared.end(activity) }
            do {
                let succeeded = try await SSHService.deploy(target, plan: plan) { event in
                    handle(event)
                }
                phase = succeeded ? .succeeded : .failed(nil)
            } catch {
                append("\n\(error.localizedDescription)\n")
                phase = .failed(error.localizedDescription)
            }
            onFinish()
        }
    }
    
    private func handle (_ event: DeployEvent) {
        switch event {
        case .started(let step):
            statuses[step] = .running
            append("\n$ \(title(for: step))\n")
        case .output(let text):
            append(text)
        case .finished(let step, let success):
            statuses[step] = success ? .succeeded : .failed
        }
    }
    
    private func append (_ text: String) {
        log += text
        if log.count > logLimit {
            log = String(log.suffix(logLimit))
        }
    }
}

#Preview {
    let server = Server(name: "Primary MIFA", host: "10.11.10.11", username: "deploy")
    DeploySheet(
        request: DeployRequest(
            title: "Pull & Restart maydesk-api",
            serverName: "Primary MIFA · /var/www/html/api/maydesk-api",
            target: SSHTarget(server),
            plan: DeployPlan(
                path: "/var/www/html/api/maydesk-api",
                pull: true,
                commands: ["npm ci", "npm run build"],
                processes: [PM2Target(name: "maydesk-api", action: "reload")],
                githubToken: nil
            ),
            summary: [
                "Pull 4 commits from main with git pull --ff-only",
                "Run 2 additional commands: npm ci → npm run build",
                "Then pm2 reload maydesk-api",
                "Check that PM2 reports the process as online"
            ],
            warnings: ["2 local changes on the server will be kept.", "Runs as root via sudo."]
        ),
        onFinish: {}
    )
}
