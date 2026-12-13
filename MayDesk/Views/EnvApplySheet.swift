//
//  EnvApplySheet.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 12/12/26.
//

import SwiftUI

struct EnvApplyRequest: Identifiable {
    let id = UUID()
    let serverName: String
    let folder: String
    let fileName: String
    let target: SSHTarget
    let baseHash: String
    let text: String
    let added: [String]
    let changed: [String]
    let removed: [String]
    let isTracked: Bool
    
    var hasKeyChanges: Bool {
        !added.isEmpty || !changed.isEmpty || !removed.isEmpty
    }
}

struct EnvApplySheet: View {
    let request: EnvApplyRequest
    let onApplied: (EnvFileContent) -> Void
    let onReload: () -> Void
    
    @Environment(\.dismiss) private var dismiss
    
    private enum Phase {
        case confirm
        case applying
        case changedOnServer
        case failed(String)
    }
    
    @State private var phase: Phase = .confirm
    
    private var isApplying: Bool {
        if case .applying = phase { return true }
        return false
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Apply \(request.fileName) to Server").font(.title3.weight(.semibold))
                Text("\(request.serverName) · \(request.folder)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            
            content
            
            footer
        }
        .padding(20)
        .frame(width: 540)
        .interactiveDismissDisabled(isApplying)
    }
    
    @ViewBuilder
    private var content: some View {
        switch phase {
        case .confirm:
            confirmContent
        case .applying:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Saving to the server…").foregroundStyle(.secondary)
            }
        case .changedOnServer:
            Label {
                Text("\(request.fileName) was changed on the server after you opened it. Applying now would overwrite those newer changes.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        case .failed(let message):
            Label {
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            }
        }
    }
    
    private var confirmContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if request.hasKeyChanges {
                KeyGroup(title: "Added", keys: request.added, color: .green)
                KeyGroup(title: "Changed", keys: request.changed, color: .orange)
                KeyGroup(title: "Removed", keys: request.removed, color: .red)
            } else {
                Text("Only comments or formatting changed.")
            }
            
            Divider()
            
            VStack(alignment: .leading, spacing: 6) {
                Label("The current file is backed up as \(request.fileName).bak first (replacing any older backup).", systemImage: "externaldrive")
                Label("MayDesk checks that the file hasn't changed on the server since you opened it.", systemImage: "checkmark.shield")
                Label("Running apps keep the old values until they restart.", systemImage: "info.circle")
                if request.isTracked {
                    Label("This file is tracked by git. Changing it on the server can make the next pull fail.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if request.target.useSudo {
                    Label("Written as root via sudo. The file keeps its owner and permissions.", systemImage: "lock.shield")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
    
    @ViewBuilder
    private var footer: some View {
        HStack {
            Spacer()
            switch phase {
            case .confirm:
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply to Server") { apply(expectedHash: request.baseHash) }
                    .keyboardShortcut(.defaultAction)
            case .applying:
                Button("Cancel") { }
                    .disabled(true)
            case .changedOnServer:
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Reload from Server") {
                    onReload()
                    dismiss()
                }
                Button("Overwrite Anyway", role: .destructive) { apply(expectedHash: nil) }
            case .failed:
                Button("Close", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Try Again") { apply(expectedHash: request.baseHash) }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
    
    private func apply (expectedHash: String?) {
        phase = .applying
        let request = request
        let activity = ActivityTracker.shared.begin("Saving \(request.fileName) to \(request.serverName)")
        
        Task {
            defer { ActivityTracker.shared.end(activity) }
            do {
                let content = try await SSHService.writeEnvFile(
                    request.target,
                    folder: request.folder,
                    name: request.fileName,
                    expectedHash: expectedHash,
                    text: request.text
                )
                onApplied(content)
                dismiss()
            } catch EnvError.changedOnServer {
                phase = .changedOnServer
            } catch EnvError.notWritable(let name) where !request.target.useSudo {
                phase = .failed("No permission to write \(name). Turn on Use sudo for this server.")
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}

private struct KeyGroup: View {
    let title: String
    let keys: [String]
    let color: Color
    
    var body: some View {
        if !keys.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(title) · \(keys.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(keys, id: \.self) { key in
                    HStack(spacing: 6) {
                        Circle().fill(color).frame(width: 6, height: 6)
                        Text(key).monospaced()
                    }
                }
            }
        }
    }
}
