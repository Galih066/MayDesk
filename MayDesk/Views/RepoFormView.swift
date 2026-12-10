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
    
    init (repo: Repo?) {
        self.repo = repo
        _remoteURL = State(initialValue: repo?.remoteURL ?? "")
        _name = State(initialValue: repo?.name ?? "")
    }
    
    private var isValid: Bool {
        !remoteURL.trimmingCharacters(in: .whitespaces).isEmpty && !name.trimmingCharacters(in: .whitespaces).isEmpty
    }
    
    private func save () {
        if let repo {
            repo.remoteURL = remoteURL
            repo.name = name
        } else {
            context.insert(Repo(name: name, remoteURL: remoteURL))
        }
        
        dismiss()
    }
    
    var body: some View {
        Form {
            Section(repo == nil ? "Add repository" : "Edit repository") {
                TextField("Remote URL", text: $remoteURL, prompt: Text("git@github.com:org/repo.git"))
                TextField("Name", text: $name, prompt: Text("Automatically generate by remote url"))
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

