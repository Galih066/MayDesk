//
//  ServerFormView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 09/12/26.
//

import SwiftUI
import SwiftData

struct ServerFormView: View {
    let server: Server?
    
    @Query private var allServers: [Server]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    
    @State private var name = ""
    @State private var host = ""
    @State private var port = 22
    @State private var username = ""
    @State private var password = ""
    @State private var projectsPath = ""
    @State private var useSudo = false
    @State private var showPassword = false
    
    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !host.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.trimmingCharacters(in: .whitespaces).isEmpty
            && (1...65535).contains(port)
    }
    
    private var otherServers: [Server] {
        allServers.filter { $0.persistentModelID != server?.persistentModelID }
    }
    
    private var sameConnection: Server? {
        let host = host.trimmingCharacters(in: .whitespaces).lowercased()
        let username = username.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !username.isEmpty else { return nil }
        return otherServers.first {
            $0.host.trimmingCharacters(in: .whitespaces).lowercased() == host
                && $0.port == port
                && $0.username.trimmingCharacters(in: .whitespaces) == username
        }
    }
    
    private var sameName: Server? {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return otherServers.first {
            $0.name.trimmingCharacters(in: .whitespaces).localizedCaseInsensitiveCompare(name) == .orderedSame
        }
    }
    
    private var duplicateWarnings: [String] {
        var warnings: [String] = []
        if let sameConnection {
            warnings.append("\"\(sameConnection.name)\" already uses \(username.trimmingCharacters(in: .whitespaces))@\(host.trimmingCharacters(in: .whitespaces)) on port \(port).")
        }
        if let sameName, sameName.persistentModelID != sameConnection?.persistentModelID {
            warnings.append("Another server is already named \"\(sameName.name)\".")
        }
        return warnings
    }
    
    private func save () {
        if let server {
            server.name = name
            server.host = host
            server.port = port
            server.username = username
            server.projectsPath = projectsPath.trimmingCharacters(in: .whitespaces)
            server.useSudo = useSudo
            
            KeychainService.save(password, for: server.credentialId.uuidString)
        } else {
            let newServer = Server(name: name, host: host, port: port, username: username)
            newServer.projectsPath = projectsPath.trimmingCharacters(in: .whitespaces)
            newServer.useSudo = useSudo
            context.insert(newServer)
            KeychainService.save(password, for: newServer.credentialId.uuidString)
        }
        
        dismiss()
    }
    
    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name, prompt: Text("Example API"))
                TextField("Host", text: $host, prompt: Text("192.168.1.10"))
                TextField("Port", value: $port, format: .number.grouping(.never))
                TextField("Username", text: $username, prompt: Text("deployment"))
                LabeledContent("Password") {
                    HStack(spacing: 6) {
                        Group {
                            if showPassword {
                                TextField("Password", text: $password, prompt: Text("*******"))
                            } else {
                                SecureField("Password", text: $password, prompt: Text("*******"))
                            }
                        }
                        .labelsHidden()
                        
                        Button(showPassword ? "Hide Password" : "Show Password", systemImage: showPassword ? "eye.slash" : "eye") {
                            showPassword.toggle()
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help(showPassword ? "Hide password" : "Show password")
                        .pointerStyle(.link)
                    }
                }
            } header: {
                Text(server == nil ? "Add Server" : "Edit Server")
            } footer: {
                if !duplicateWarnings.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(duplicateWarnings, id: \.self) { warning in
                            Label(warning, systemImage: "exclamationmark.triangle.fill")
                        }
                        Text("You can still save, but it may be a duplicate.")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            
            Section {
                TextField("Projects Path", text: $projectsPath, prompt: Text("/var/www/html"))
                Toggle("Use sudo", isOn: $useSudo)
            } footer: {
                Text("Folder on this server where repositories are cloned. MayDesk looks for repositories inside it. Turn on Use sudo if the folder is only readable as root; MayDesk runs the scan with sudo using this user's password.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") {dismiss()}}
            ToolbarItem(placement: .confirmationAction) { Button("Save") {save()}.disabled(!isValid)}
        }
        .onAppear {
            if let server {
                name = server.name
                host = server.host
                port = server.port
                username = server.username
                projectsPath = server.projectsPath
                useSudo = server.useSudo
                password = KeychainService.read(for: server.credentialId.uuidString) ?? ""
            }
        }
    }
}
