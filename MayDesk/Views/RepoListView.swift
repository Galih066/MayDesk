//
//  RepoListView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 10/12/26.
//

import SwiftUI
import SwiftData

struct RepoListView: View {
    @Query(sort: \Repo.createdAt) private var storedRepos: [Repo]
    
    private var repos: [Repo] {
        storedRepos.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    @Environment(\.modelContext) private var context
    
    @State private var isAdding = false
    @State private var editingRepo: Repo?
    @State private var deletingRepo: Repo?
    @State private var showDeleteAlert = false
    @State private var searchText = ""
    @State private var selection: Set<Repo.ID> = []
    @Environment(\.openURL) private var openURL
    
    private var filteredRepos: [Repo] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return repos }
        
        return repos.filter { repo in
            repo.name.localizedStandardContains(query)
                || repo.remoteURL.localizedStandardContains(query)
        }
    }
    
    var body: some View {
        Table(filteredRepos, selection: $selection) {
            TableColumn("Name") { repo in
                Text(repo.name).fontWeight(.medium)
            }
            .width(min: 120, ideal: 180)
            
            TableColumn("Remote URL") { repo in
                Text(repo.remoteURL)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(repo.remoteURL)
            }
            .width(min: 200, ideal: 340)
            
            TableColumn("Deploy") { repo in
                Text("\(repo.deployments.count)").monospacedDigit()
            }
            .width(min: 50, ideal: 60)
            
            TableColumn("") { repo in
                HStack(spacing: 8) {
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
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(64)
        }
        .contextMenu(forSelectionType: Repo.ID.self) { ids in
            if let repo = repo(for: ids) {
                Button("Edit…", systemImage: "pencil") {
                    editingRepo = repo
                }
                Button("Open on GitHub", systemImage: "safari") {
                    if let url = repo.webURL {
                        openURL(url)
                    }
                }
                .disabled(repo.webURL == nil)
                Divider()
                Button("Copy Remote URL", systemImage: "doc.on.doc") {
                    Clipboard.copy(repo.remoteURL)
                }
                Divider()
                Button("Delete…", systemImage: "trash", role: .destructive) {
                    deletingRepo = repo
                    showDeleteAlert = true
                }
            }
        } primaryAction: { ids in
            if let repo = repo(for: ids) {
                editingRepo = repo
            }
        }
        .overlay {
            if repos.isEmpty {
                ContentUnavailableView("There is no repository yet", systemImage: "shippingbox", description: Text("Click Add Repo to add a repository"))
            } else if filteredRepos.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .searchable(text: $searchText, prompt: "Search name or remote URL")
        .toolbar { Button("Add Repo", systemImage: "plus") { isAdding = true }.labelStyle(.titleAndIcon).pointingHandCursor() }
        .sheet (isPresented: $isAdding) { RepoFormView(repo: nil) }
        .sheet (item: $editingRepo) { repo in RepoFormView(repo: repo) }
        .alert ("Are you sure you want to delete this repository?", isPresented: $showDeleteAlert, presenting: deletingRepo) { repo in
            Button("Delete", role: .destructive) { context.delete(repo) }
            Button("Cancel", role: .cancel) { }
        } message: { repo in
            Text("Repository \"\(repo.name)\" along with its deployment locations will be deleted")
        }
    }
    
    private func repo (for ids: Set<Repo.ID>) -> Repo? {
        guard let id = ids.first else { return nil }
        return repos.first { $0.id == id }
    }
}
