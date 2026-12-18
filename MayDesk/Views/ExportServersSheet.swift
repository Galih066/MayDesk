//
//  ExportServersSheet.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 16/12/26.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ExportServersSheet: View {
    let allServers: [Server]
    let selectedServers: [Server]
    
    @Environment(\.dismiss) private var dismiss
    
    private enum Scope: Hashable {
        case all
        case selected
    }
    
    @State private var scope: Scope
    @State private var includePasswords = false
    @State private var passphrase = ""
    @State private var confirmation = ""
    @State private var isPreparing = false
    @State private var document: ServerExportDocument?
    @State private var showExporter = false
    @State private var missingPasswords: [String] = []
    @State private var errorMessage: String?
    @State private var savedTo: URL?
    
    init (allServers: [Server], selectedServers: [Server]) {
        self.allServers = allServers
        self.selectedServers = selectedServers
        _scope = State(initialValue: selectedServers.isEmpty ? .all : .selected)
    }
    
    private var servers: [Server] {
        scope == .selected ? selectedServers : allServers
    }
    
    private var passphraseIssue: String? {
        guard includePasswords else { return nil }
        if passphrase.count < ServerTransfer.minimumPassphraseLength {
            return "Use at least \(ServerTransfer.minimumPassphraseLength) characters."
        }
        if passphrase != confirmation {
            return "The passphrases don't match."
        }
        return nil
    }
    
    private var canExport: Bool {
        !servers.isEmpty && passphraseIssue == nil && !isPreparing
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let savedTo {
                done(savedTo)
            } else {
                form
            }
        }
        .frame(width: 460)
        .fileExporter(
            isPresented: $showExporter,
            document: document,
            contentTypes: [.json],
            defaultFilename: ServerTransfer.defaultFileName()
        ) { result in
            document = nil
            switch result {
            case .success(let url):
                savedTo = url
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        } onCancellation: {
            document = nil
        }
    }
    
    private var form: some View {
        Form {
            Section {
                if !selectedServers.isEmpty {
                    Picker("Servers", selection: $scope) {
                        Text("Selected (\(selectedServers.count))").tag(Scope.selected)
                        Text("All (\(allServers.count))").tag(Scope.all)
                    }
                    .pickerStyle(.segmented)
                } else {
                    LabeledContent("Servers", value: "All (\(allServers.count))")
                }
                
                Text(servers.map(\.name).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            } header: {
                Text("Export Servers")
            } footer: {
                Text("Exports name, host, port, username, projects paths and Use sudo. Deploy locations aren't included; they're found again by scanning.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Section {
                Toggle("Include passwords (encrypted)", isOn: $includePasswords)
                if includePasswords {
                    SecureField("Passphrase", text: $passphrase)
                    SecureField("Confirm", text: $confirmation)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if includePasswords {
                        if let passphraseIssue, !passphrase.isEmpty {
                            Text(passphraseIssue)
                                .foregroundStyle(.orange)
                        }
                        Text("Passwords are encrypted with AES-256 using this passphrase. You'll need it to import them. If you forget it, the passwords can't be recovered.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Without passwords the file is safe to share. Passwords are entered again after importing.")
                            .foregroundStyle(.secondary)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
                    .disabled(isPreparing)
            }
            ToolbarItem(placement: .confirmationAction) {
                if isPreparing {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Export…") { prepare() }
                        .disabled(!canExport)
                }
            }
        }
    }
    
    private func done (_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Exported \(servers.count) \(servers.count == 1 ? "server" : "servers")", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
            Text(url.path)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text(includePasswords ? "Passwords are encrypted with your passphrase." : "Passwords aren't included.")
                .font(.callout)
            if !missingPasswords.isEmpty {
                Label("No saved password for: \(missingPasswords.joined(separator: ", ")).", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            HStack {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                .pointerStyle(.link)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .pointerStyle(.link)
            }
            .padding(.top, 4)
        }
        .padding(20)
    }
    
    private func prepare () {
        errorMessage = nil
        missingPasswords = []
        
        let entries = servers.map { server in
            let password = includePasswords ? KeychainService.read(for: server.credentialId.uuidString) : nil
            if includePasswords, password == nil {
                missingPasswords.append(server.name)
            }
            return ServerExportFile.Entry(
                name: server.name,
                host: server.host,
                port: server.port,
                username: server.username,
                projectsPath: server.scanPaths.first ?? "",
                useSudo: server.useSudo,
                password: password,
                projectsPaths: server.scanPaths
            )
        }
        let secret = includePasswords ? passphrase : nil
        
        isPreparing = true
        Task {
            defer { isPreparing = false }
            do {
                let data = try await ServerTransfer.exportData(entries, passphrase: secret)
                document = ServerExportDocument(data: data)
                showExporter = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
