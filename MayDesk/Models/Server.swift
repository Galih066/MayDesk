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
    var useSudo: Bool = false
    var createdAt: Date
    var credentialId: UUID = UUID()
    
    @Relationship(deleteRule: .cascade, inverse: \Deployment.server)
    var deployments: [Deployment] = []
    
    init(name: String, host: String, port: Int = 22, username: String) {
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.createdAt = .now
        self.credentialId = UUID()
    }
}
