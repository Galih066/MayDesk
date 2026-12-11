//
//  SettingsView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import SwiftUI

private enum TokenStatus {
    case notSet
    case checking
    case connected(String)
    case failed(String)
}

struct SettingsView: View {
    @State private var token = ""
    @State private var hasSavedToken = false
    @State private var status: TokenStatus = .notSet
    
    var body: some View {
        Form {
            Section {
                SecureField(
                    "GitHub Token",
                    text: $token,
                    prompt: Text(hasSavedToken ? "Saved. Enter a new token to replace it" : "ghp_…")
                )
                
                HStack {
                    statusView
                    Spacer()
                    if hasSavedToken {
                        Button("Remove", role: .destructive) { remove() }
                    }
                    Button("Save") { Task { await save() } }
                        .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("GitHub")
            } footer: {
                Text("Personal access token (classic) with repo scope. Stored only in this Mac's Keychain and used to compare server commits with GitHub.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .task { await loadSavedToken() }
    }
    
    @ViewBuilder
    private var statusView: some View {
        switch status {
        case .notSet:
            Label("Not set", systemImage: "circle.dashed").foregroundStyle(.secondary)
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking…").foregroundStyle(.secondary)
            }
        case .connected(let login):
            Label("Connected as \(login)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
    
    private func loadSavedToken () async {
        guard let saved = GitHubService.savedToken() else { return }
        hasSavedToken = true
        await verify(saved)
    }
    
    private func save () async {
        let newToken = token.trimmingCharacters(in: .whitespaces)
        await verify(newToken)
        
        if case .connected = status {
            KeychainService.save(newToken, for: GitHubService.tokenAccount)
            hasSavedToken = true
            token = ""
            NotificationCenter.default.post(name: .gitHubTokenDidChange, object: nil)
        }
    }
    
    private func verify (_ value: String) async {
        status = .checking
        do {
            let login = try await GitHubService.currentUser(token: value)
            status = .connected(login)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }
    
    private func remove () {
        KeychainService.delete(for: GitHubService.tokenAccount)
        hasSavedToken = false
        token = ""
        status = .notSet
        NotificationCenter.default.post(name: .gitHubTokenDidChange, object: nil)
    }
}
