//
//  RepoFormView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 10/12/26.
//

import SwiftUI
import SwiftData

struct RepoFormView: View {
    let repo: Repo?
    
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    
    @State private var remoteURL: String
    @State private var name: String
    @State private var additionalCommands: [String]
    
    init (repo: Repo?) {
        self.repo = repo
        _remoteURL = State(initialValue: repo?.remoteURL ?? "")
        _name = State(initialValue: repo?.name ?? "")
        _additionalCommands = State(initialValue: repo?.additionalCommands ?? [])
    }
    
    private var isValid: Bool {
        !remoteURL.trimmingCharacters(in: .whitespaces).isEmpty && !name.trimmingCharacters(in: .whitespaces).isEmpty
    }
    
    private func save () {
        if let repo {
            repo.remoteURL = remoteURL
            repo.name = name
            repo.additionalCommands = additionalCommands
        } else {
            let newRepo = Repo(name: name, remoteURL: remoteURL)
            newRepo.additionalCommands = additionalCommands
            context.insert(newRepo)
        }
        
        dismiss()
    }
    
    var body: some View {
        Form {
            Section(repo == nil ? "Add repository" : "Edit repository") {
                TextField("Remote URL", text: $remoteURL, prompt: Text("git@github.com:org/repo.git"))
                TextField("Name", text: $name, prompt: Text("Automatically generate by remote url"))
            }
            
            Section {
                CommandChipsField(commands: $additionalCommands, prompt: "e.g. npm ci, then press Enter")
            } header: {
                Text("Additional commands")
            } footer: {
                Text("Run in order inside the repository folder after git pull, before PM2 restarts. Stops at the first command that fails. Drag to reorder, click to edit. Tip: use npm ci instead of npm install so package-lock.json stays unchanged.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .onChange(of: remoteURL) { oldValue, newValue in
            if name.isEmpty || name == Repo.name(from: oldValue) {
                name = Repo.name(from: newValue)
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!isValid) }
        }
    }
}

