//
//  Repo.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 10/12/26.
//

import Foundation
import SwiftData

@Model
final class Repo {
    var name: String
    var remoteURL: String
    var additionalCommands: [String] = []
    var afterPullRaw: String = AfterPull.restartPM2.rawValue
    var createdAt: Date
    
    @Relationship(deleteRule: .cascade, inverse: \Deployment.repo)
    var deployments: [Deployment] = []
    
    var afterPull: AfterPull {
        get { AfterPull(rawValue: afterPullRaw) ?? .restartPM2 }
        set { afterPullRaw = newValue.rawValue }
    }
    
    var usesPM2: Bool {
        afterPull == .restartPM2
    }
    
    var pullActionTitle: String {
        usesPM2 ? "Pull & Restart" : "Pull"
    }
    
    init (name: String, remoteURL: String) {
        self.name = name
        self.remoteURL = remoteURL
        self.createdAt = .now
    }
    
    static func name (from url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        let last = trimmed.split(whereSeparator: { $0 == "/" || $0 == ":" })
            .last.map(String.init) ?? ""
        
        return last.hasSuffix(".git") ? String(last.dropLast(4)) : last
    }
    
    nonisolated static func normalizedRemote (_ url: String) -> String {
        var value = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        
        if let scheme = value.range(of: "://") {
            value = String(value[scheme.upperBound...])
        }
        if let at = value.firstIndex(of: "@"), at < (value.firstIndex(of: "/") ?? value.endIndex) {
            value = String(value[value.index(after: at)...])
        }
        
        value = value.replacingOccurrences(of: ":", with: "/")
        while value.hasSuffix("/") {
            value.removeLast()
        }
        if value.hasSuffix(".git") {
            value.removeLast(4)
        }
        return value
    }
}

nonisolated enum AfterPull: String, CaseIterable, Identifiable, Sendable {
    case restartPM2 = "pm2"
    case nothing = "none"
    
    var id: String { rawValue }
    
    var title: String {
        switch self {
        case .restartPM2: "Restart PM2"
        case .nothing: "Nothing"
        }
    }
}
