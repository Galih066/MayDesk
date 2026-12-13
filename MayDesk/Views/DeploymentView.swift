//
//  DeploymentView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import SwiftUI
import SwiftData

struct DeploymentView: View {
    @Query(sort: \Repo.createdAt) private var storedRepos: [Repo]
    
    private var repos: [Repo] {
        storedRepos.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    
    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 16)]
    
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(repos) { repo in
                        NavigationLink(value: repo) {
                            RepoCard(repo: repo)
                        }
                        .buttonStyle(.plain)
                        .pointerStyle(.link)
                    }
                }
                .padding()
            }
            .overlay {
                if repos.isEmpty {
                    ContentUnavailableView(
                        "There is no repository yet",
                        systemImage: "shippingbox",
                        description: Text("Add a repository from Initialization → Repo")
                    )
                }
            }
            .navigationDestination(for: Repo.self) { repo in
                RepoDeploymentView(repo: repo)
            }
        }
    }
}

private struct RepoCard: View {
    let repo: Repo
    
    private var shortRemoteURL: String {
        var url = repo.remoteURL.trimmingCharacters(in: .whitespaces)
        for prefix in ["https://", "http://", "ssh://", "git@"] where url.hasPrefix(prefix) {
            url.removeFirst(prefix.count)
        }
        if url.hasSuffix(".git") {
            url.removeLast(4)
        }
        return url.replacingOccurrences(of: ":", with: "/")
    }
    
    private var serverCount: Int {
        repo.deployments.count
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(repo.name)
                .font(.headline)
                .lineLimit(1)
            
            Text(shortRemoteURL)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(repo.remoteURL)
            
            Spacer(minLength: 12)
            
            Label("\(serverCount) \(serverCount == 1 ? "server" : "servers")", systemImage: "server.rack")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
        .padding(14)
        .contentShape(.rect(cornerRadius: 12))
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.separator)
        }
    }
}
