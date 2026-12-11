//
//  GitHubService.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import Foundation

enum GitHubError: LocalizedError {
    case notGitHubRepo
    case invalidToken
    case notFound
    case rateLimited
    case http(Int)
    
    var errorDescription: String? {
        switch self {
        case .notGitHubRepo: return "Remote is not a GitHub repository"
        case .invalidToken: return "GitHub token is invalid or expired"
        case .notFound: return "Not found on GitHub (commit not pushed, or no access to this repo)"
        case .rateLimited: return "GitHub rate limit reached. Add a token in Settings."
        case .http(let code): return "GitHub request failed (HTTP \(code))"
        }
    }
}

extension Notification.Name {
    static let gitHubTokenDidChange = Notification.Name("gitHubTokenDidChange")
}

nonisolated struct GitHubComparison: Decodable, Sendable {
    struct File: Decodable, Sendable {
        let filename: String
        let status: String
    }
    
    let status: String
    let aheadBy: Int
    let behindBy: Int
    let files: [File]?
    
    enum CodingKeys: String, CodingKey {
        case status
        case aheadBy = "ahead_by"
        case behindBy = "behind_by"
        case files
    }
}

nonisolated enum GitHubService {
    static let tokenAccount = "github-token"
    
    private struct User: Decodable {
        let login: String
    }
    
    static func savedToken () -> String? {
        KeychainService.read(for: tokenAccount)
    }
    
    @concurrent
    static func currentUser (token: String) async throws -> String {
        let data = try await get("/user", token: token)
        return try JSONDecoder().decode(User.self, from: data).login
    }
    
    @concurrent
    static func compare (remoteURL: String, base: String, head: String, token: String?) async throws -> GitHubComparison {
        guard let repoPath = repoPath(from: remoteURL) else {
            throw GitHubError.notGitHubRepo
        }
        let range = "\(base)...\(head)".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "\(base)...\(head)"
        let data = try await get("/repos/\(repoPath)/compare/\(range)", token: token)
        return try JSONDecoder().decode(GitHubComparison.self, from: data)
    }
    
    @concurrent
    static func canAccessRepo (remoteURL: String, token: String?) async -> Bool {
        guard let repoPath = repoPath(from: remoteURL) else { return false }
        return (try? await get("/repos/\(repoPath)", token: token)) != nil
    }
    
    private static func repoPath (from remoteURL: String) -> String? {
        let parts = Repo.normalizedRemote(remoteURL).split(separator: "/")
        guard parts.count >= 3, parts[0] == "github.com" else { return nil }
        return "\(parts[1])/\(parts[2])"
    }
    
    private static func get (_ path: String, token: String?) async throws -> Data {
        guard let url = URL(string: "https://api.github.com" + path) else {
            throw GitHubError.notFound
        }
        
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        
        switch status {
        case 200..<300:
            return data
        case 401:
            throw GitHubError.invalidToken
        case 404:
            throw GitHubError.notFound
        case 403, 429:
            let remaining = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "x-ratelimit-remaining")
            throw remaining == "0" ? GitHubError.rateLimited : GitHubError.http(status)
        default:
            throw GitHubError.http(status)
        }
    }
}
