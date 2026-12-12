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
    
    let id: String
    let serverName: String
    let host: String
    let path: String?
    let target: SSHTarget?
    let availability: Availability
    
    var isReady: Bool {
        availability == .ready
    }
}

struct EnvironmentView: View {
    let locations: [EnvLocation]
    
    @State private var selection: EnvLocation.ID?
    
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
    }
    
    private var locationList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(locations) { location in
                    Button {
                        selection = location.id
                    } label: {
                        LocationRow(location: location, isSelected: location.id == selection && location.isReady)
                    }
                    .buttonStyle(.plain)
                    .disabled(!location.isReady)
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
            EnvFileViewer(serverName: location.serverName, folder: path, target: target)
                .id(location.id)
        } else {
            ContentUnavailableView(
                "Choose a location",
                systemImage: "key",
                description: Text("Pick a server folder on the left to manage its .env files.")
            )
        }
    }
}

private struct EnvFileViewer: View {
    let serverName: String
    let folder: String
    let target: SSHTarget
    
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
    
    @State private var phase: Phase = .loading
    @State private var files: [EnvFileInfo] = []
    @State private var selectedName: String?
    @State private var content: EnvFileContent?
    @State private var document: EnvDocument?
    @State private var needsListing = true
    @State private var reloadCount = 0
    @State private var mode: Mode = .table
    @State private var showAll = false
    
    private var selectedFile: EnvFileInfo? {
        files.first { $0.name == selectedName }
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
                Picker("File", selection: $selectedName) {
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
                    
                    Picker("View", selection: $mode) {
                        ForEach(Mode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .pointerStyle(.link)
                }
                
                Button("Reload", systemImage: "arrow.clockwise") {
                    needsListing = true
                    reloadCount += 1
                }
                .labelStyle(.iconOnly)
                .help("Reload from the server")
                .disabled(isLoading)
                .pointerStyle(.link)
            }
        }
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
                    if mode == .table, let document {
                        EnvTableView(document: document, showAll: showAll)
                            .id("\(content.name)|\(content.hash)")
                    } else {
                        ScrollView {
                            Text(content.text.isEmpty ? " " : content.text)
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        }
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
        content = newContent
        document = newContent.map { EnvDocument(parsing: $0.text) }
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
        EnvLocation(id: "1", serverName: "Primary MIFA", host: "10.11.10.11", path: "/var/www/html/api/maydesk-api", target: nil, availability: .ready),
        EnvLocation(id: "2", serverName: "Staging", host: "10.11.10.12", path: nil, target: nil, availability: .busy("Scanning…")),
        EnvLocation(id: "3", serverName: "Backup", host: "10.11.10.13", path: nil, target: nil, availability: .unavailable("Projects path not set"))
    ])
    .frame(width: 800, height: 400)
}
