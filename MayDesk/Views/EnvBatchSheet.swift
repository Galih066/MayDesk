//
//  EnvBatchSheet.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 12/12/26.
//

import SwiftUI

struct EnvBatchTarget: Identifiable, Sendable {
    let id: String
    let serverName: String
    let folder: String
    let target: SSHTarget
    let restartPlan: DeployPlan?
    let restartBlock: String?
}

private struct BatchRow: Identifiable {
    enum State {
        case loading
        case failed(String)
        case skipped(String)
        case ready(EnvBatchResult, hash: String, isTracked: Bool)
    }
    
    enum ApplyStatus {
        case pending
        case running
        case applied
        case failed(String)
        case skipped(String)
    }
    
    enum RestartStatus {
        case running
        case restarted
        case failed(String)
        case unavailable(String)
    }
    
    let target: EnvBatchTarget
    var state: State = .loading
    var isSelected = false
    var hasDraft = false
    var apply: ApplyStatus?
    var restart: RestartStatus?
    
    var id: String { target.id }
    
    var isApplied: Bool {
        if case .applied = apply { return true }
        return false
    }
    
    var restartFailed: Bool {
        if case .failed = restart { return true }
        return false
    }
    
    var result: EnvBatchResult? {
        if case .ready(let result, _, _) = state { return result }
        return nil
    }
    
    var isSelectable: Bool {
        result?.hasChanges ?? false
    }
}

nonisolated private enum BatchSnapshot: Sendable {
    case missing
    case failed(String)
    case loaded(text: String, hash: String, isTracked: Bool, keys: Set<String>)
}

struct EnvBatchSheet: View {
    let targets: [EnvBatchTarget]
    let onApplied: () -> Void
    
    @Environment(\.dismiss) private var dismiss
    
    private enum Phase {
        case compose
        case preview
        case applying
        case done
    }
    
    @State private var phase: Phase = .compose
    @State private var fileName = ".env"
    @State private var operations = [EnvBatchOperation()]
    @State private var revealed: Set<EnvBatchOperation.ID> = []
    @State private var rows: [BatchRow] = []
    @State private var snapshots: [EnvBatchTarget.ID: BatchSnapshot] = [:]
    @State private var snapshotFile: String?
    @State private var queue: [BatchRow.ID] = []
    @State private var pausedAt: Int?
    @State private var stopRequested = false
    @State private var confirmApply = false
    @State private var restartAfter = false
    @State private var restartLogs: [BatchRow.ID: String] = [:]
    
    private let drafts = EnvDraftStore.shared
    
    private var operationErrors: [EnvBatchOperation.ID: String] {
        EnvBatch.validationErrors(operations)
    }
    
    private var fileNameError: String? {
        let name = fileName.trimmingCharacters(in: .whitespaces)
        if name != ".env" && !name.hasPrefix(".env.") { return "File name must be .env or start with .env." }
        if name.contains("/") { return "File name can't contain /." }
        if [".example", ".sample", ".template", ".dist"].contains(where: { name.hasSuffix($0) }) { return "Templates are read-only." }
        if name.hasSuffix(".bak") { return "Backups can't be edited." }
        return nil
    }
    
    private var validFileName: String? {
        fileNameError == nil ? fileName.trimmingCharacters(in: .whitespaces) : nil
    }
    
    private var currentSnapshots: [EnvBatchTarget.ID: BatchSnapshot] {
        snapshotFile != nil && snapshotFile == validFileName ? snapshots : [:]
    }
    
    private var isLoadingKeys: Bool {
        validFileName != nil && currentSnapshots.count < targets.count
    }
    
    private var readableCount: Int {
        currentSnapshots.values.filter { if case .loaded = $0 { true } else { false } }.count
    }
    
    private var keyCounts: [String: Int] {
        var counts: [String: Int] = [:]
        for snapshot in currentSnapshots.values {
            if case .loaded(_, _, _, let keys) = snapshot {
                for key in keys {
                    counts[key, default: 0] += 1
                }
            }
        }
        return counts
    }
    
    private var sortedKeys: [(key: String, count: Int)] {
        keyCounts
            .map { (key: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.key < $1.key }
    }
    
    private var canPreview: Bool {
        !operations.isEmpty && operationErrors.isEmpty && fileNameError == nil && !targets.isEmpty
    }
    
    private var isLoading: Bool {
        rows.contains { if case .loading = $0.state { true } else { false } }
    }
    
    private var selectedCount: Int {
        rows.filter(\.isSelected).count
    }
    
    private var appliedCount: Int {
        rows.filter { if case .applied = $0.apply { true } else { false } }.count
    }
    
    private var failedCount: Int {
        rows.filter { if case .failed = $0.apply { true } else { false } }.count
    }
    
    private var skippedCount: Int {
        rows.filter { if case .skipped = $0.apply { true } else { false } }.count
    }
    
    private var isRunning: Bool {
        phase == .applying && pausedAt == nil
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Batch Edit").font(.title3.weight(.semibold))
                Text(subtitle)
                    .foregroundStyle(.secondary)
            }
            
            switch phase {
            case .compose:
                composeContent
            case .preview, .applying, .done:
                previewContent
            }
            
            if let pausedAt, queue.indices.contains(pausedAt) {
                pausedBanner(queue[pausedAt])
            }
            
            footer
        }
        .padding(20)
        .frame(width: 720, height: 520)
        .interactiveDismissDisabled(phase == .applying)
        .task(id: validFileName) {
            await loadSnapshots(validFileName)
        }
        .confirmationDialog(
            "Apply to \(selectedCount) \(selectedCount == 1 ? "location" : "locations")?",
            isPresented: $confirmApply,
            titleVisibility: .visible
        ) {
            Button("Apply") { startApply() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Locations are updated one at a time. Each file is backed up as \(fileName).bak first.\(restartAfter ? " PM2 is restarted after each save where possible." : "")")
        }
    }
    
    private var subtitle: String {
        switch phase {
        case .compose:
            "Set or remove variables in the same file across \(targets.count) \(targets.count == 1 ? "location" : "locations")."
        case .preview:
            "Review what changes in \(fileName) at each location. Values are never shown here."
        case .applying:
            "Applying \(fileName) one location at a time…"
        case .done:
            summary
        }
    }
    
    private var summary: String {
        var parts = ["\(appliedCount) applied"]
        if skippedCount > 0 { parts.append("\(skippedCount) skipped") }
        if failedCount > 0 { parts.append("\(failedCount) failed") }
        guard restartAfter else {
            return parts.joined(separator: " · ") + ". Restart the apps to use the new values."
        }
        let restarted = rows.filter { if case .restarted = $0.restart { true } else { false } }.count
        let restartFailed = rows.filter(\.restartFailed).count
        parts.append("\(restarted) restarted")
        if restartFailed > 0 { parts.append("\(restartFailed) restart failed") }
        let notRestarted = appliedCount - restarted
        return parts.joined(separator: " · ") + (notRestarted > 0 ? ". Apps that weren't restarted still use the old values." : ".")
    }
    
    private var composeContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("File")
                TextField("File", text: $fileName, prompt: Text(".env"))
                    .textFieldStyle(.roundedBorder)
                    .monospaced()
                    .frame(width: 200)
                    .labelsHidden()
                if let fileNameError {
                    Text(fileNameError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            
            Divider()
            
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach($operations) { $operation in
                        operationRow($operation)
                    }
                    
                    Button("Add Operation", systemImage: "plus") {
                        operations.append(EnvBatchOperation())
                    }
                    .buttonStyle(.borderless)
                    .pointerStyle(.link)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            
            if targets.isEmpty {
                Text("No locations are ready. Wait for the scan to finish or rescan.")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
    
    private func operationRow (_ operation: Binding<EnvBatchOperation>) -> some View {
        let id = operation.wrappedValue.id
        let isRevealed = revealed.contains(id)
        let error = operationErrors[id]
        let showError = error != nil && !operation.wrappedValue.key.isEmpty
        
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Picker("Operation", selection: operation.kind) {
                    ForEach(EnvBatchOperation.Kind.allCases) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                
                HStack(spacing: 2) {
                    TextField("Key", text: operation.key, prompt: Text("KEY"))
                        .textFieldStyle(.roundedBorder)
                        .monospaced()
                        .labelsHidden()
                        .textInputSuggestions(suggestions(for: operation.wrappedValue.key), id: \.key) { item in
                            Text("\(item.key)  ·  \(item.count) of \(readableCount)")
                                .textInputCompletion(item.key)
                        }
                    
                    keyMenu(operation)
                }
                .frame(width: 230)
                
                if operation.wrappedValue.kind == .set {
                    Text("=").foregroundStyle(.secondary)
                    Group {
                        if isRevealed {
                            TextField("Value", text: operation.value, prompt: Text("value"))
                        } else {
                            SecureField("Value", text: operation.value, prompt: Text("value"))
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .monospaced()
                    .labelsHidden()
                    
                    Button(isRevealed ? "Hide" : "Show", systemImage: isRevealed ? "eye.slash" : "eye") {
                        if isRevealed {
                            revealed.remove(id)
                        } else {
                            revealed.insert(id)
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .pointerStyle(.link)
                } else {
                    Spacer()
                }
                
                Button("Remove Operation", systemImage: "minus.circle") {
                    operations.removeAll { $0.id == id }
                    revealed.remove(id)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(operations.count == 1)
                .pointerStyle(.link)
            }
            
            if showError, let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            } else {
                keyHint(operation.wrappedValue)
            }
        }
    }
    
    private func suggestions (for text: String) -> [(key: String, count: Int)] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return [] }
        return Array(sortedKeys.filter { $0.key != query && $0.key.localizedCaseInsensitiveContains(query) }.prefix(20))
    }
    
    private func keyMenu (_ operation: Binding<EnvBatchOperation>) -> some View {
        Menu {
            if sortedKeys.isEmpty {
                Text(isLoadingKeys ? "Loading keys…" : "No variables found in \(validFileName ?? "this file")")
            } else {
                ForEach(sortedKeys, id: \.key) { item in
                    Button("\(item.key)  ·  \(item.count) of \(readableCount)") {
                        operation.key.wrappedValue = item.key
                    }
                }
                if isLoadingKeys {
                    Divider()
                    Text("Still loading some locations…")
                }
            }
        } label: {
            Image(systemName: "chevron.down")
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose an existing variable")
        .pointerStyle(.link)
    }
    
    @ViewBuilder
    private func keyHint (_ operation: EnvBatchOperation) -> some View {
        let key = operation.trimmedKey
        if !key.isEmpty {
            if isLoadingKeys && keyCounts[key] == nil {
                Text("Checking locations…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                let count = keyCounts[key] ?? 0
                switch (operation.kind, count) {
                case (.set, 0):
                    Text("New key. It will be added to every selected location.")
                        .font(.caption)
                        .foregroundStyle(.green)
                case (.remove, 0):
                    Text("Not found in any location.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                default:
                    Text("Exists in \(count) of \(readableCount) \(readableCount == 1 ? "location" : "locations").")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
    
    private var previewContent: some View {
        let keys = operations.map(\.trimmedKey)
        
        return ScrollView([.vertical, .horizontal]) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Text("")
                    Text("Location")
                    ForEach(keys, id: \.self) { key in
                        Text(key).monospaced()
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                
                Divider()
                
                ForEach($rows) { $row in
                    GridRow(alignment: .firstTextBaseline) {
                        if phase == .preview {
                            Toggle("Include", isOn: $row.isSelected)
                                .labelsHidden()
                                .disabled(!row.isSelectable)
                        } else {
                            applyIcon(row.apply)
                        }
                        
                        locationCell(row)
                        
                        switch row.state {
                        case .loading:
                            ProgressView().controlSize(.small)
                                .gridCellColumns(max(keys.count, 1))
                        case .failed(let message):
                            Text(message)
                                .foregroundStyle(.red)
                                .gridCellColumns(max(keys.count, 1))
                        case .skipped(let reason):
                            Text(reason)
                                .foregroundStyle(.secondary)
                                .gridCellColumns(max(keys.count, 1))
                        case .ready(let result, _, _):
                            ForEach(keys, id: \.self) { key in
                                changeLabel(result.changes[key] ?? .notPresent)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }
    
    @ViewBuilder
    private func applyIcon (_ status: BatchRow.ApplyStatus?) -> some View {
        switch status {
        case nil:
            Image(systemName: "minus").foregroundStyle(.tertiary)
                .help("Not selected")
        case .pending:
            Image(systemName: "circle").foregroundStyle(.secondary)
        case .running:
            ProgressView().controlSize(.small)
        case .applied:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .skipped:
            Image(systemName: "arrow.uturn.right.circle").foregroundStyle(.secondary)
        }
    }
    
    private func locationCell (_ row: BatchRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.target.serverName).fontWeight(.medium)
            Text(row.target.folder)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 4) {
                if case .ready(_, _, let isTracked) = row.state, isTracked {
                    BatchBadge(text: "Tracked by git", color: .orange)
                }
                if row.hasDraft, row.isSelectable, phase == .preview {
                    BatchBadge(text: "Your unapplied changes here will be dropped", color: .orange)
                }
            }
            switch row.apply {
            case .applied:
                Text("Saved. Backup: \(fileName).bak").font(.caption).foregroundStyle(.green)
            case .failed(let message):
                Text(message).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            case .skipped(let reason):
                Text(reason).font(.caption).foregroundStyle(.secondary)
            case .pending, .running, nil:
                EmptyView()
            }
            restartText(row)
        }
        .frame(minWidth: 200, maxWidth: 280, alignment: .leading)
    }
    
    @ViewBuilder
    private func restartText (_ row: BatchRow) -> some View {
        switch row.restart {
        case .running:
            Text("Restarting PM2…").font(.caption).foregroundStyle(.secondary)
        case .restarted:
            Text("PM2 restarted · online").font(.caption).foregroundStyle(.green)
        case .failed(let message):
            Text("PM2 restart failed: \(message)").font(.caption).foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        case .unavailable(let reason):
            Text("Not restarted: \(reason)").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case nil:
            if phase == .preview, restartAfter, row.isSelectable, row.target.restartPlan == nil {
                Text("Won't restart: \(row.target.restartBlock ?? "PM2 isn't available.")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    
    private func changeLabel (_ change: EnvKeyChange) -> some View {
        let color: Color = switch change {
        case .add: .green
        case .update: .orange
        case .remove: .red
        case .same, .notPresent: .secondary
        }
        return Text(change.label)
            .font(.callout.weight(change.isChange ? .medium : .regular))
            .foregroundStyle(color)
    }
    
    private func pausedBanner (_ id: BatchRow.ID) -> some View {
        let row = rows.first { $0.id == id }
        let name = row?.target.serverName ?? "This location"
        let message = row?.restartFailed == true
            ? "\(name): PM2 restart failed. The file is already saved. Retry restarts it again."
            : "\(name) failed. Retry reads the file again before writing."
        
        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
            Spacer()
            Button("Stop") { stop() }
                .pointerStyle(.link)
            Button("Skip & Continue") { skipAndContinue() }
                .pointerStyle(.link)
            Button("Retry") { retry() }
                .buttonStyle(.borderedProminent)
                .pointerStyle(.link)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
    }
    
    @ViewBuilder
    private var footer: some View {
        HStack {
            if phase == .preview {
                Button("Back") {
                    phase = .compose
                }
                .pointerStyle(.link)
                
                if !isLoading {
                    Text("\(selectedCount) of \(rows.count) \(rows.count == 1 ? "location" : "locations") selected")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                
                Toggle("Restart PM2 after saving", isOn: $restartAfter)
                    .toggleStyle(.checkbox)
                    .padding(.leading, 8)
                    .pointerStyle(.link)
            }
            
            Spacer()
            
            switch phase {
            case .compose:
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .pointerStyle(.link)
                Button("Preview") { startPreview() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canPreview)
                    .pointerStyle(.link)
            case .preview:
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .pointerStyle(.link)
                Button("Apply to \(selectedCount) \(selectedCount == 1 ? "Location" : "Locations")…") {
                    confirmApply = true
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selectedCount == 0 || isLoading)
                .pointerStyle(.link)
            case .applying:
                Button(stopRequested ? "Stopping…" : "Stop After Current") {
                    stopRequested = true
                }
                .disabled(stopRequested || pausedAt != nil)
                .pointerStyle(.link)
            case .done:
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .pointerStyle(.link)
            }
        }
    }
    
    private func startPreview () {
        let name = fileName.trimmingCharacters(in: .whitespaces)
        fileName = name
        let available = currentSnapshots
        
        rows = targets.map { target in
            var row = BatchRow(
                target: target,
                hasDraft: drafts.draft(for: EnvDraftKey(locationID: target.id, fileName: name)) != nil
            )
            if let snapshot = available[target.id] {
                row.state = Self.state(from: snapshot, fileName: name, operations: operations)
                row.isSelected = row.isSelectable
            }
            return row
        }
        phase = .preview
    }
    
    private func loadSnapshots (_ name: String?) async {
        guard let name else {
            snapshots = [:]
            snapshotFile = nil
            return
        }
        guard name != snapshotFile else { return }
        
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        
        snapshots = [:]
        snapshotFile = name
        
        await withTaskGroup(of: (String, BatchSnapshot).self) { group in
            for target in targets {
                group.addTask {
                    (target.id, await Self.read(target, fileName: name))
                }
            }
            for await (id, snapshot) in group {
                guard !Task.isCancelled, snapshotFile == name else { continue }
                snapshots[id] = snapshot
                
                if phase == .preview, let index = rows.firstIndex(where: { $0.id == id }), case .loading = rows[index].state {
                    rows[index].state = Self.state(from: snapshot, fileName: name, operations: operations)
                    rows[index].isSelected = rows[index].isSelectable
                }
            }
        }
        
        if Task.isCancelled, snapshotFile == name {
            snapshotFile = nil
        }
    }
    
    private func startApply () {
        queue = rows.filter(\.isSelected).map(\.id)
        for index in rows.indices {
            rows[index].apply = rows[index].isSelected ? .pending : nil
            rows[index].restart = nil
        }
        restartLogs = [:]
        stopRequested = false
        pausedAt = nil
        phase = .applying
        run(from: 0, refresh: false)
    }
    
    private func run (from start: Int, refresh: Bool) {
        pausedAt = nil
        let activity = ActivityTracker.shared.begin("Batch edit of \(fileName)")
        
        Task {
            defer { ActivityTracker.shared.end(activity) }
            var index = start
            var shouldRefresh = refresh
            
            while index < queue.count {
                if stopRequested {
                    markRemainingStopped(from: index)
                    break
                }
                
                let succeeded = await process(queue[index], refresh: shouldRefresh)
                shouldRefresh = false
                if !succeeded {
                    pausedAt = index
                    return
                }
                index += 1
            }
            finish()
        }
    }
    
    private func process (_ id: BatchRow.ID, refresh: Bool) async -> Bool {
        if rows.first(where: { $0.id == id })?.isApplied != true {
            guard await write(id, refresh: refresh) else { return false }
        }
        guard restartAfter, rows.first(where: { $0.id == id })?.isApplied == true else { return true }
        return await restart(id)
    }
    
    private func restart (_ id: BatchRow.ID) async -> Bool {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return true }
        let target = rows[index].target
        guard let plan = target.restartPlan else {
            rows[index].restart = .unavailable(target.restartBlock ?? "PM2 isn't available for this folder.")
            return true
        }
        
        rows[index].restart = .running
        restartLogs[id] = ""
        
        let result: BatchRow.RestartStatus
        do {
            let succeeded = try await SSHService.deploy(target.target, plan: plan) { event in
                if case .output(let text) = event {
                    restartLogs[id, default: ""] += text
                }
            }
            result = succeeded ? .restarted : .failed(lastLines(of: restartLogs[id] ?? "") ?? "PM2 didn't report the process as online.")
        } catch {
            result = .failed(error.localizedDescription)
        }
        
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return true }
        rows[index].restart = result
        if case .failed = result { return false }
        return true
    }
    
    private func lastLines (of log: String) -> String? {
        let lines = log.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        return lines.suffix(2).joined(separator: " · ")
    }
    
    private func write (_ id: BatchRow.ID, refresh: Bool) async -> Bool {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return true }
        rows[index].apply = .running
        let target = rows[index].target
        let name = fileName
        
        if refresh {
            let state = await Self.preview(target, fileName: name, operations: operations)
            rows[index].state = state
            switch state {
            case .ready(let result, _, _) where !result.hasChanges:
                rows[index].apply = .skipped("Already up to date.")
                return true
            case .ready:
                break
            case .failed(let message), .skipped(let message):
                rows[index].apply = .failed(message)
                return false
            case .loading:
                rows[index].apply = .failed("Couldn't read \(name).")
                return false
            }
        }
        
        guard case .ready(let result, let hash, _) = rows[index].state else {
            rows[index].apply = .failed("Couldn't read \(name).")
            return false
        }
        
        do {
            _ = try await SSHService.writeEnvFile(target.target, folder: target.folder, name: name, expectedHash: hash, text: result.text)
            rows[index].apply = .applied
            drafts.discard(EnvDraftKey(locationID: target.id, fileName: name))
            return true
        } catch EnvError.changedOnServer {
            rows[index].apply = .failed("\(name) changed on the server after the preview.")
            return false
        } catch EnvError.notWritable where !target.target.useSudo {
            rows[index].apply = .failed("No permission to write \(name). Turn on Use sudo for this server.")
            return false
        } catch {
            rows[index].apply = .failed(error.localizedDescription)
            return false
        }
    }
    
    private func retry () {
        guard let pausedAt else { return }
        run(from: pausedAt, refresh: true)
    }
    
    private func skipAndContinue () {
        guard let pausedAt else { return }
        if let index = rows.firstIndex(where: { $0.id == queue[pausedAt] }), case .failed(let message) = rows[index].apply {
            rows[index].apply = .skipped("Skipped: \(message)")
        }
        run(from: pausedAt + 1, refresh: false)
    }
    
    private func stop () {
        guard let pausedAt else { return }
        markRemainingStopped(from: pausedAt + 1)
        self.pausedAt = nil
        finish()
    }
    
    private func markRemainingStopped (from start: Int) {
        for id in queue[min(start, queue.count)...] {
            if let index = rows.firstIndex(where: { $0.id == id }) {
                rows[index].apply = .skipped("Stopped before this location.")
            }
        }
    }
    
    private func finish () {
        phase = .done
        if appliedCount > 0 {
            onApplied()
        }
    }
    
    private nonisolated static func preview (_ target: EnvBatchTarget, fileName: String, operations: [EnvBatchOperation]) async -> BatchRow.State {
        state(from: await read(target, fileName: fileName), fileName: fileName, operations: operations)
    }
    
    private nonisolated static func read (_ target: EnvBatchTarget, fileName: String) async -> BatchSnapshot {
        do {
            let folder = try await SSHService.openEnvFolder(target.target, folder: target.folder, preferred: fileName)
            guard let file = folder.files.first(where: { $0.name == fileName }) else {
                return .missing
            }
            guard file.isReadable else {
                return .failed(target.target.useSudo ? "No permission to read \(fileName)." : "No permission to read \(fileName). Turn on Use sudo for this server.")
            }
            guard let content = folder.opened, content.name == fileName else {
                return .failed(file.size > SSHService.envSizeLimit ? "\(fileName) is too large." : "Couldn't read \(fileName).")
            }
            let keys = Set(EnvDocument(parsing: content.text).entries.map(\.key))
            return .loaded(text: content.text, hash: content.hash, isTracked: file.isTracked, keys: keys)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
    
    private nonisolated static func state (from snapshot: BatchSnapshot, fileName: String, operations: [EnvBatchOperation]) -> BatchRow.State {
        switch snapshot {
        case .missing:
            return .skipped("No \(fileName) here. Skipped.")
        case .failed(let message):
            return .failed(message)
        case .loaded(let text, let hash, let isTracked, _):
            let duplicates = EnvBatch.duplicateKeys(in: text, among: operations)
            if !duplicates.isEmpty {
                return .skipped("Duplicate key \(duplicates.joined(separator: ", ")). Fix it manually first.")
            }
            return .ready(EnvBatch.apply(operations, to: text), hash: hash, isTracked: isTracked)
        }
    }
}

private struct BatchBadge: View {
    let text: String
    let color: Color
    
    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.15), in: .capsule)
    }
}
