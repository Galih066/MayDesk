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
    var password: String
    var createdAt: Date
    var credentialId: UUID = UUID()
    
    init(name: String, host: String, port: Int = 22, username: String, password: String, identityFile: String? = nil) {
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.createdAt = .now
        self.credentialId = UUID()
    }
}
