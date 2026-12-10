//
//  RepoListView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 10/12/26.
//

import SwiftUI
import SwiftData

struct RepoListView: View {
    @Query(sort: \Repo.createdAt) private var repos: [Repo]
    @Environment(\.modelContext) private var context
    
    @State private var isAdding = false
    @State private var editingRepo: Repo?
    @State private var deletingRepo: Repo?
    @State private var showDeleteAlert = false
    
    var body: some View {
        List {
            ForEach(repos) { repo in
                HStack {
                    VStack(alignment: .leading) {
                        Text(repo.name).font(.headline)
                        Text("\(repo.remoteURL) · \(repo.deployments.count) deploy \(repo.deployments.count == 1 ? "location" : "locations")").font(.caption).foregroundStyle(.secondary)
                    }
                    
                    Spacer()
                    
                    Button("Edit", systemImage: "pencil") { editingRepo = repo }
                        .pointerStyle(.link)
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        deletingRepo = repo
                        showDeleteAlert = true
                    }
                    .pointerStyle(.link)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
        }
        .overlay {
            if repos.isEmpty {
                ContentUnavailableView("There is no repository yet", systemImage: "shippingbox", description: Text("Click + to add new repository"))
            }
        }
        .toolbar { Button("Add Repo", systemImage: "plus") { isAdding = true }.labelStyle(.titleAndIcon).pointingHandCursor() }
        .sheet (isPresented: $isAdding) { RepoFormView(repo: nil) }
        .sheet (item: $editingRepo) { repo in RepoFormView(repo: repo) }
        .alert ("Delete this repository?", isPresented: $showDeleteAlert, presenting: deletingRepo) { repo in
            Button("Delete", role: .destructive) { context.delete(repo) }
            Button("Cancel", role: .cancel) { }
        } message: { repo in
            Text("Repository \"\(repo.name)\" along with its deployment locations will be deleted")
        }
    }
}
