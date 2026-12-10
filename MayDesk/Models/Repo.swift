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
    var createdAt: Date
    
    @Relationship(deleteRule: .cascade, inverse: \Deployment.repo)
    var deployments: [Deployment] = []
    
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
}
