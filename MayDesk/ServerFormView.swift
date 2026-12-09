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
    
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    
    @State private var name = ""
    @State private var host = ""
    @State private var port = 22
    @State private var username = ""
    @State private var identityFile = ""
    
    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !host.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
            && (1...65535).contains(port)
    }
    
    private func save () {
        let key = identityFile.trimmingCharacters(in: .whitespaces)
        let keyOrNil: String? = key.isEmpty ? nil : key
        
        if let server {
            server.name = name
            server.host = host
            server.port = port
            server.username = username
            server.identityFile = identityFile
        } else {
            context.insert(Server(name: name, host: host, port: port, username: username, identityFile: keyOrNil))
        }
        
        dismiss()
    }
    
    var body: some View {
        Form {
            Section(server == nil ? "Add Server" : "Edit Server") {
                TextField("Name", text: $name, prompt: Text("Example API"))
                TextField("Host", text: $host, prompt: Text("192.168.1.10"))
                TextField("Port", value: $port, format: .number.grouping(.never))
                TextField("Username", text: $username, prompt: Text("deployment"))
                TextField("Private Key", text: $identityFile, prompt: Text("Optional. ex: ~/.ssh/id_ed25519"))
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
                identityFile = server.identityFile ?? ""
            }
        }
    }
}
