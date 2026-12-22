//
//  EnvironmentView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import SwiftUI

struct EnvLocation: Identifiable {
    enum Availability: Hashable {
        case ready
        case busy(String)
        case unavailable(String)
    }
    
    enum Restart {
        case ready(DeployRequest)
        case unavailable(String)
    }
    
    let id: String
    let serverName: String
    let host: String
    let path: String?
    let target: SSHTarget?
    let availability: Availability
    let restart: Restart
    var sshCommand: String? = nil
    var onRescan: (() -> Void)? = nil
    
    var isReady: Bool {
        availability == .ready
    }
}

struct EnvironmentView: View {
    let locations: [EnvLocation]
    
    @State private var selection: EnvLocation.ID?
    @State private var pendingSelection: EnvLocation.ID?
    @State private var showBatch = false
    @State private var batchRevision = 0
    
    private let drafts = EnvDraftStore.shared
    
    private var selectedLocation: EnvLocation? {
        locations.first { $0.id == selection && $0.isReady }
    }
    
    var body: some View {
        HStack(spacing: 0) {
            locationList
                .frame(width: 260)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .confirmationDialog(
            discardTitle,
            isPresented: Binding(get: { pendingSelection != nil }, set: { if !$0 { pendingSelection = nil } }),
            titleVisibility: .visible
        ) {
            Button("Discard Changes", role: .destructive) {
                if let selection {
                    drafts.discardAll(in: [selection])
                }
                selection = pendingSelection
                pendingSelection = nil
            }
            Button("Keep Editing", role: .cancel) {
                pendingSelection = nil
            }
        } message: {
            Text("These changes aren't on the server yet.")
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Batch Edit…", systemImage: "square.stack.3d.up") {
                    showBatch = true
                }
                .help("Set or remove variables across several locations")
                .disabled(batchTargets.isEmpty)
                .pointerStyle(.link)
            }
        }
        .sheet(isPresented: $showBatch) {
            EnvBatchSheet(targets: batchTargets, onApplied: { batchRevision += 1 })
        }
    }
    
    private var batchTargets: [EnvBatchTarget] {
        locations.compactMap { location in
            guard location.isReady, let target = location.target, let path = location.path else { return nil }
            let restartPlan: DeployPlan?
            let restartBlock: String?
            switch location.restart {
            case .ready(let request):
                restartPlan = request.plan
                restartBlock = nil
            case .unavailable(let reason):
                restartPlan = nil
                restartBlock = reason.isEmpty ? "PM2 isn't available for this folder." : reason
            }
            return EnvBatchTarget(
                id: location.id,
                serverName: location.serverName,
                folder: path,
                target: target,
                restartPlan: restartPlan,
                restartBlock: restartBlock
            )
        }
    }
    
    @ViewBuilder
    private func locationMenu (_ location: EnvLocation) -> some View {
        if let path = location.path {
            Button("Copy Path", systemImage: "folder") {
                Clipboard.copy(path)
            }
        }
        Button("Copy Host", systemImage: "doc.on.doc") {
            Clipboard.copy(location.host)
        }
        if let sshCommand = location.sshCommand {
            Button("Copy SSH Command", systemImage: "terminal") {
                Clipboard.copy(sshCommand)
            }
        }
        Divider()
        Button("Rescan This Server", systemImage: "arrow.clockwise") {
            location.onRescan?()
        }
        .disabled(location.onRescan == nil)
    }
    
    private var discardTitle: String {
        guard let selection else { return "Discard changes?" }
        let count = drafts.drafts(in: [selection]).reduce(0) { $0 + max($1.draft.changeCount, 1) }
        let server = locations.first { $0.id == selection }?.serverName ?? "this server"
        return "Discard \(count) \(count == 1 ? "change" : "changes") on \(server)?"
    }
    
    private var locationList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(locations) { location in
                    Button {
                        select(location.id)
                    } label: {
                        LocationRow(
                            location: location,
                            isSelected: location.id == selection && location.isReady,
                            hasDraft: drafts.hasDrafts(in: [location.id])
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!location.isReady)
                    .contextMenu {
                        locationMenu(location)
                    }
                }
            }
            .padding(8)
        }
        .overlay {
            if locations.isEmpty {
                ContentUnavailableView(
                    "There is no server yet",
                    systemImage: "server.rack",
                    description: Text("Add a server from Initialization → Server")
                )
            }
        }
    }
    
    @ViewBuilder
    private var detail: some View {
        if let location = selectedLocation, let target = location.target, let path = location.path {
            EnvFileViewer(locationID: location.id, serverName: location.serverName, folder: path, target: target, restart: location.restart)
                .id("\(location.id)|\(batchRevision)")
        } else {
            ContentUnavailableView(
                "Choose a location",
                systemImage: "key",
                description: Text("Pick a server folder on the left to manage its .env files.")
            )
        }
    }
    
    private func select (_ id: EnvLocation.ID) {
        guard id != selection else { return }
        if let selection, drafts.hasDrafts(in: [selection]) {
            pendingSelection = id
        } else {
            selection = id
        }
    }
}

private struct EnvFileViewer: View {
    let locationID: String
    let serverName: String
    let folder: String
    let target: SSHTarget
    let restart: EnvLocation.Restart
    
    private enum Phase {
        case loading
        case loaded
        case failed(String)
    }
    
    private struct LoadKey: Hashable {
        let name: String?
        let reload: Int
    }
    
    private enum Mode: String, CaseIterable, Identifiable {
        case table = "Table"
        case raw = "Raw"
        
        var id: String { rawValue }
    }
    
    private enum PendingAction {
        case switchFile(String?)
        case reload
    }
    
    @State private var phase: Phase = .loading
    @State private var files: [EnvFileInfo] = []
    @State private var selectedName: String?
    @State private var content: EnvFileContent?
    @State private var original: EnvDocument?
    @State private var document: EnvDocument?
    @State private var rawText: String?
    @State private var needsListing = true
    @State private var reloadCount = 0
    @State private var mode: Mode = .table
    @State private var showAll = false
    @State private var isEditing = false
    @State private var restorable: EnvDraft?
    @State private var droppedDraft = false
    @State private var pendingAction: PendingAction?
    @State private var applyRequest: EnvApplyRequest?
    @State private var appliedFile: String?
    @State private var editStart: EnvDocument?
    @State private var restartRequest: DeployRequest?
    @State private var copied = false
    
    private let drafts = EnvDraftStore.shared
    
    private var selectedFile: EnvFileInfo? {
        files.first { $0.name == selectedName }
    }
    
    private var draftKey: EnvDraftKey? {
        content.map { EnvDraftKey(locationID: locationID, fileName: $0.name) }
    }
    
    private var liveDocument: EnvDocument? {
        if let rawText, let original {
            return EnvDocument(parsing: rawText, comparedTo: original)
        }
        return document
    }
    
    private var isModified: Bool {
        guard let content, let liveDocument else { return false }
        return liveDocument.serialized() != content.text
    }
    
    private var hasEditChanges: Bool {
        guard let liveDocument else { return false }
        guard let editStart else { return isModified }
        return liveDocument.serialized() != editStart.serialized()
    }
    
    private var changeCount: Int {
        liveDocument?.changeCount ?? 0
    }
    
    private var canEdit: Bool {
        content != nil && document != nil && restorable == nil && !(selectedFile?.isTemplate ?? true)
    }
    
    private var isLoading: Bool {
        if case .loading = phase { return true }
        return false
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding()
            Divider()
            contentArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: LoadKey(name: selectedName, reload: reloadCount)) {
            await load()
        }
        .onChange(of: document) { syncDraft() }
        .onChange(of: rawText) { syncDraft() }
        .confirmationDialog(
            "Discard \(max(changeCount, 1)) \(changeCount == 1 ? "change" : "changes") in \(content?.name ?? "this file")?",
            isPresented: Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } }),
            titleVisibility: .visible
        ) {
            Button("Discard Changes", role: .destructive) {
                performPendingAction()
            }
            Button("Keep Editing", role: .cancel) {
                pendingAction = nil
            }
        } message: {
            Text("These changes aren't on the server yet.")
        }
        .sheet(item: $applyRequest) { request in
            EnvApplySheet(
                request: request,
                onApplied: { applied($0) },
                onReload: {
                    pendingAction = .reload
                    performPendingAction()
                }
            )
        }
        .sheet(item: $restartRequest) { request in
            DeploySheet(request: request, onFinish: {})
        }
    }
    
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(serverName).font(.title3.weight(.semibold))
                Text(folder)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            
            HStack(spacing: 8) {
                Picker("File", selection: fileSelection) {
                    if files.isEmpty {
                        Text("No .env files").tag(String?.none)
                    }
                    ForEach(files) { file in
                        Text(file.name).tag(Optional(file.name))
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(files.isEmpty || isLoading)
                .pointerStyle(.link)
                
                if let file = selectedFile {
                    if file.isTemplate {
                        EnvBadge(text: "Template · read-only", color: .secondary)
                    }
                    if file.isTracked {
                        EnvBadge(text: "Tracked by git", color: .orange)
                            .help("This file is committed to the repository. Editing it on the server can conflict with the next pull.")
                    }
                }
                
                Spacer()
                
                if isLoading {
                    ProgressView().controlSize(.small)
                }
                
                if content != nil {
                    if mode == .table {
                        Toggle(isOn: $showAll) {
                            Label(showAll ? "Hide All" : "Show All", systemImage: showAll ? "eye.slash" : "eye")
                        }
                        .toggleStyle(.button)
                        .help(showAll ? "Hide all values" : "Show all values")
                        .pointerStyle(.link)
                    }
                    
                    Picker("View", selection: modeSelection) {
                        ForEach(Mode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .disabled(restorable != nil)
                    .pointerStyle(.link)
                }
                
                if canEdit, !isEditing {
                    Button("Edit", systemImage: "pencil") {
                        startEditing()
                    }
                    .keyboardShortcut("e", modifiers: .command)
                    .help("Edit (⌘E)")
                    .disabled(isLoading)
                    .pointerStyle(.link)
                }
                
                if let content {
                    Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        copyFile(content)
                    }
                    .labelStyle(.iconOnly)
                    .help(isModified ? "Copy the whole file, including values (includes your changes not yet on the server). Cleared from the clipboard after 60 seconds." : "Copy the whole file, including values. Cleared from the clipboard after 60 seconds.")
                    .disabled(isLoading)
                    .pointerStyle(.link)
                }
                
                Button("Reload", systemImage: "arrow.clockwise") {
                    request(.reload)
                }
                .labelStyle(.iconOnly)
                .help("Reload from the server")
                .disabled(isLoading)
                .pointerStyle(.link)
            }
            
            if let restorable {
                restoreBanner(restorable)
            } else if droppedDraft {
                droppedBanner
            } else if isEditing || isModified {
                editBar
            } else if let appliedFile {
                appliedBanner(appliedFile)
            }
        }
    }
    
    private func appliedBanner (_ name: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("Saved to the server. The previous version is in \(name).bak. Restart the app to use the new values.")
                    .lineLimit(2)
                if case .unavailable(let reason) = restart, !reason.isEmpty {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("OK") {
                appliedFile = nil
            }
            .pointerStyle(.link)
            if case .ready(let request) = restart {
                Button("Restart PM2…") {
                    restartRequest = request
                }
                .buttonStyle(.borderedProminent)
                .pointerStyle(.link)
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.green.opacity(0.12), in: .rect(cornerRadius: 8))
    }
    
    private var fileSelection: Binding<String?> {
        Binding(
            get: { selectedName },
            set: { name in
                guard name != selectedName else { return }
                if isModified {
                    pendingAction = .switchFile(name)
                } else {
                    discardCurrentDraft()
                    selectedName = name
                }
            }
        )
    }
    
    private var modeSelection: Binding<Mode> {
        Binding(get: { mode }, set: { switchMode(to: $0) })
    }
    
    private func restoreBanner (_ draft: EnvDraft) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(.orange)
            Text("You have changes to this file from earlier that aren't on the server yet\(draft.changeCount > 0 ? " (\(draft.changeCount) \(draft.changeCount == 1 ? "change" : "changes"))" : "").")
            Spacer()
            Button("Discard") {
                discardCurrentDraft()
                self.restorable = nil
            }
            .pointerStyle(.link)
            Button("Continue Editing") {
                restore(draft)
            }
            .buttonStyle(.borderedProminent)
            .pointerStyle(.link)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
    }
    
    private var droppedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("Your earlier changes to this file were dropped because the file changed on the server.")
            Spacer()
            Button("OK") {
                droppedDraft = false
            }
            .pointerStyle(.link)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
    }
    
    private var editBar: some View {
        let issues = liveDocument?.validationErrors.count ?? 0
        let changes: String
        if changeCount > 0 {
            changes = "\(changeCount) \(changeCount == 1 ? "change" : "changes")"
        } else if isModified {
            changes = "Comments or formatting changed"
        } else {
            changes = "No changes yet"
        }
        let summary = isEditing || !isModified ? changes : "\(changes) saved · not on the server yet"
        
        return HStack(spacing: 10) {
            Image(systemName: isEditing ? "pencil.circle.fill" : "tray.full.fill")
                .foregroundStyle(.tint)
            Text(summary)
                .foregroundStyle(isModified ? .primary : .secondary)
            if issues > 0 {
                Text("\(issues) \(issues == 1 ? "issue" : "issues") to fix")
                    .foregroundStyle(.red)
            }
            
            Spacer()
            
            Button("Revert") {
                revert()
            }
            .disabled(!isModified)
            .pointerStyle(.link)
            
            if isEditing {
                Button("Cancel") {
                    cancelEditing()
                }
                .keyboardShortcut(.cancelAction)
                .help("Stop editing and undo the changes made since you clicked Edit. (Esc)")
                .pointerStyle(.link)
                
                Button("Save") {
                    applyRaw()
                    isEditing = false
                    editStart = nil
                }
                .keyboardShortcut("s", modifiers: .command)
                .help("Keep these changes in MayDesk. They aren't sent to the server yet. (⌘S)")
                .buttonStyle(.borderedProminent)
                .disabled(!hasEditChanges)
                .pointerStyle(.link)
            } else {
                Button("Edit") {
                    startEditing()
                }
                .pointerStyle(.link)
                
                if isModified {
                    Button("Apply to Server…") {
                        prepareApply()
                    }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .help(issues > 0 ? "Fix the issues before applying." : "Write these changes to \(content?.name ?? "the file") on the server. (⇧⌘A)")
                    .buttonStyle(.borderedProminent)
                    .disabled(issues > 0 || isLoading)
                    .pointerStyle(.link)
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.tint.opacity(0.08), in: .rect(cornerRadius: 8))
    }
    
    @ViewBuilder
    private var contentArea: some View {
        switch phase {
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't read the file", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") {
                    needsListing = files.isEmpty
                    reloadCount += 1
                }
                .pointerStyle(.link)
            }
        case .loading where content == nil:
            ProgressView("Reading .env files…")
        case .loading, .loaded:
            if let content {
                Group {
                    if mode == .table, document != nil {
                        EnvTableView(document: documentBinding, showAll: showAll, isEditing: isEditing)
                            .id("\(content.name)|\(content.hash)")
                    } else if isEditing, rawText != nil {
                        rawEditor(rawTextBinding)
                    } else {
                        rawPreview(document?.serialized() ?? content.text)
                    }
                }
                .opacity(isLoading ? 0.5 : 1)
            } else {
                ContentUnavailableView(
                    "No .env file in this folder",
                    systemImage: "doc",
                    description: Text("This folder has no .env files yet.")
                )
            }
        }
    }
    
    private var documentBinding: Binding<EnvDocument> {
        Binding(
            get: { document ?? EnvDocument(parsing: "") },
            set: { newValue in
                if document != nil {
                    document = newValue
                }
            }
        )
    }
    
    private var rawTextBinding: Binding<String> {
        Binding(
            get: { rawText ?? "" },
            set: { newValue in
                if rawText != nil {
                    rawText = newValue
                }
            }
        )
    }
    
    private func rawEditor (_ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("Values are visible in Raw mode.", systemImage: "eye")
                .font(.caption)
                .foregroundStyle(.orange)
                .padding([.horizontal, .top])
                .padding(.bottom, 6)
            PlainTextEditor(text: text)
        }
    }
    
    private func rawPreview (_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if isModified {
                Text("Preview of the file with your changes. Not on the server yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding([.horizontal, .top])
            }
            ScrollView {
                Text(text.isEmpty ? " " : text)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
    }
    
    private func copyFile (_ content: EnvFileContent) {
        Clipboard.copySecret(rawText ?? liveDocument?.serialized() ?? content.text)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
    
    private func startEditing () {
        editStart = document
        isEditing = true
        if mode == .raw {
            rawText = document?.serialized() ?? content?.text
        }
    }
    
    private func cancelEditing () {
        if let editStart {
            document = editStart
        }
        rawText = nil
        editStart = nil
        isEditing = false
    }
    
    private func switchMode (to newMode: Mode) {
        guard newMode != mode else { return }
        if newMode == .raw, isEditing {
            rawText = document?.serialized() ?? content?.text
        } else if newMode == .table {
            applyRaw()
        }
        mode = newMode
    }
    
    private func applyRaw () {
        guard let rawText, let original else { return }
        document = EnvDocument(parsing: rawText, comparedTo: original)
        self.rawText = nil
    }
    
    private func revert () {
        guard let content, let original else { return }
        document = original
        rawText = isEditing && mode == .raw ? content.text : nil
    }
    
    private func restore (_ draft: EnvDraft) {
        restorable = nil
        document = draft.document
        rawText = draft.rawText
        mode = draft.rawText == nil ? .table : .raw
        editStart = liveDocument
        isEditing = true
        syncDraft()
    }
    
    private func syncDraft () {
        guard restorable == nil, let key = draftKey, let content else { return }
        guard isModified, let document else {
            drafts.discard(key)
            return
        }
        drafts.save(
            EnvDraft(baseHash: content.hash, document: document, rawText: rawText, changeCount: changeCount),
            for: key
        )
    }
    
    private func prepareApply () {
        guard let content, let liveDocument, liveDocument.validationErrors.isEmpty else { return }
        let summary = liveDocument.changeSummary
        applyRequest = EnvApplyRequest(
            serverName: serverName,
            folder: folder,
            fileName: content.name,
            target: target,
            baseHash: content.hash,
            text: liveDocument.serialized(),
            added: summary.added,
            changed: summary.changed,
            removed: summary.removed,
            isTracked: selectedFile?.isTracked ?? false
        )
    }
    
    private func applied (_ newContent: EnvFileContent) {
        drafts.discard(EnvDraftKey(locationID: locationID, fileName: newContent.name))
        setContent(newContent)
        appliedFile = newContent.name
    }
    
    private func discardCurrentDraft () {
        if let key = draftKey {
            drafts.discard(key)
        }
    }
    
    private func request (_ action: PendingAction) {
        if isModified {
            pendingAction = action
        } else {
            pendingAction = action
            performPendingAction()
        }
    }
    
    private func performPendingAction () {
        guard let action = pendingAction else { return }
        pendingAction = nil
        discardCurrentDraft()
        
        switch action {
        case .switchFile(let name):
            selectedName = name
        case .reload:
            needsListing = true
            reloadCount += 1
        }
    }
    
    private func load () async {
        if !needsListing, let content, content.name == selectedName {
            phase = .loaded
            return
        }
        
        phase = .loading
        
        do {
            if needsListing {
                let result = try await SSHService.openEnvFolder(target, folder: folder, preferred: selectedName)
                files = result.files
                setContent(result.opened)
                needsListing = false
                
                let name = result.opened?.name ?? SSHService.defaultEnvFile(in: result.files)?.name
                if name != selectedName {
                    selectedName = name
                    return
                }
                if result.opened != nil || name == nil {
                    phase = .loaded
                    return
                }
            }
            
            guard let name = selectedName else {
                phase = .loaded
                return
            }
            setContent(try await SSHService.readEnvFile(target, folder: folder, name: name))
            phase = .loaded
        } catch {
            guard !Task.isCancelled else { return }
            setContent(nil)
            phase = .failed(message(for: error))
        }
    }
    
    private func setContent (_ newContent: EnvFileContent?) {
        if newContent?.name != content?.name {
            showAll = false
        }
        isEditing = false
        rawText = nil
        droppedDraft = false
        restorable = nil
        appliedFile = nil
        editStart = nil
        
        if let newContent, let draft = drafts.draft(for: EnvDraftKey(locationID: locationID, fileName: newContent.name)) {
            if draft.baseHash == newContent.hash {
                restorable = draft
            } else {
                drafts.discard(EnvDraftKey(locationID: locationID, fileName: newContent.name))
                droppedDraft = true
            }
        }
        
        content = newContent
        original = newContent.map { EnvDocument(parsing: $0.text) }
        document = original
    }
    
    private func message (for error: Error) -> String {
        if case EnvError.notReadable = error, !target.useSudo {
            return "\(error.localizedDescription) Turn on Use sudo for this server."
        }
        return error.localizedDescription
    }
}

private struct EnvBadge: View {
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

private struct LocationRow: View {
    let location: EnvLocation
    let isSelected: Bool
    let hasDraft: Bool
    
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            icon
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(location.serverName)
                    .fontWeight(.medium)
                    .foregroundStyle(location.isReady ? .primary : .secondary)
                detailText
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if hasDraft {
                Circle()
                    .fill(.orange)
                    .frame(width: 8, height: 8)
                    .help("Changes not on the server yet")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(isSelected ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .pointerStyle(location.isReady ? .link : nil)
    }
    
    @ViewBuilder
    private var icon: some View {
        switch location.availability {
        case .ready:
            Image(systemName: "folder").foregroundStyle(.secondary)
        case .busy:
            ProgressView().controlSize(.mini)
        case .unavailable:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
    
    @ViewBuilder
    private var detailText: some View {
        switch location.availability {
        case .ready:
            Text(location.path ?? "")
                .monospaced()
                .foregroundStyle(.secondary)
                .help(location.path ?? "")
        case .busy(let message):
            Text(message).foregroundStyle(.secondary)
        case .unavailable(let message):
            Text(message).foregroundStyle(.orange).help(message)
        }
    }
}

#Preview {
    EnvironmentView(locations: [
        EnvLocation(id: "1", serverName: "Primary MIFA", host: "10.11.10.11", path: "/var/www/html/api/maydesk-api", target: nil, availability: .ready, restart: .unavailable("")),
        EnvLocation(id: "2", serverName: "Staging", host: "10.11.10.12", path: nil, target: nil, availability: .busy("Scanning…"), restart: .unavailable("")),
        EnvLocation(id: "3", serverName: "Backup", host: "10.11.10.13", path: nil, target: nil, availability: .unavailable("Projects path not set"), restart: .unavailable(""))
    ])
    .frame(width: 800, height: 400)
}
