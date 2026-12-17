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
    @State private var afterPull: AfterPull
    
    init (repo: Repo?) {
        self.repo = repo
        _remoteURL = State(initialValue: repo?.remoteURL ?? "")
        _name = State(initialValue: repo?.name ?? "")
        _additionalCommands = State(initialValue: repo?.additionalCommands ?? [])
        _afterPull = State(initialValue: repo?.afterPull ?? .restartPM2)
    }
    
    private var isValid: Bool {
        !remoteURL.trimmingCharacters(in: .whitespaces).isEmpty && !name.trimmingCharacters(in: .whitespaces).isEmpty
    }
    
    private func save () {
        if let repo {
            repo.remoteURL = remoteURL
            repo.name = name
            repo.additionalCommands = additionalCommands
            repo.afterPull = afterPull
        } else {
            let newRepo = Repo(name: name, remoteURL: remoteURL)
            newRepo.additionalCommands = additionalCommands
            newRepo.afterPull = afterPull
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
                Text("Run in order inside the repository folder after git pull\(afterPull == .restartPM2 ? ", before PM2 restarts" : ""). Stops at the first command that fails. Drag to reorder, click to edit. Tip: use npm ci or composer install instead of npm install or composer update so the lock file stays unchanged.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Section {
                Picker("After pull", selection: $afterPull) {
                    ForEach(AfterPull.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(afterPull == .restartPM2
                     ? "For Node.js apps. The PM2 process running from the folder is restarted and checked after the pull."
                     : "For PHP projects like CodeIgniter or Laravel. Changes are live once the files are pulled, so nothing is restarted.")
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

