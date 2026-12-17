//
//  Server.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 09/12/26.
//

import Foundation
import SwiftData

@Model
final class Server {
    var name: String
    var host: String
    var port: Int
    var username: String
    var projectsPath: String = ""
    var projectsPaths: [String] = []
    var useSudo: Bool = false
    var createdAt: Date
    var credentialId: UUID = UUID()
    
    @Relationship(deleteRule: .cascade, inverse: \Deployment.server)
    var deployments: [Deployment] = []
    
    var scanPaths: [String] {
        let paths = projectsPaths.isEmpty ? [projectsPath] : projectsPaths
        return Server.cleanedPaths(paths)
    }
    
    func setScanPaths (_ paths: [String]) {
        let cleaned = Server.cleanedPaths(paths)
        projectsPaths = cleaned
        projectsPath = cleaned.first ?? ""
    }
    
    nonisolated static func cleanedPaths (_ paths: [String]) -> [String] {
        var seen: Set<String> = []
        return paths.compactMap { path in
            var value = path.trimmingCharacters(in: .whitespacesAndNewlines)
            while value.count > 1, value.hasSuffix("/") {
                value.removeLast()
            }
            guard !value.isEmpty, seen.insert(value).inserted else { return nil }
            return value
        }
    }
    
    init(name: String, host: String, port: Int = 22, username: String) {
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.createdAt = .now
        self.credentialId = UUID()
    }
}
