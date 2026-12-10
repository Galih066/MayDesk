//
//  SSHService.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 09/12/26.
//

import Foundation
import Citadel
import NIOCore

enum SSHError: LocalizedError {
    case missingPassword
    
    var errorDescription: String? {
        switch self {
            case .missingPassword: return "Password not saved on Keychain"
        }
    }
}

nonisolated struct SSHTarget: Sendable {
    let host: String
    let port: Int
    let username: String
    let credentialId: String
    
    @MainActor
    init (_ server: Server) {
        host = server.host
        port = server.port
        username = server.username
        credentialId = server.credentialId.uuidString
    }
}

nonisolated enum SSHService {
    @concurrent
    static func connect (to target: SSHTarget) async throws -> SSHClient {
        guard let password = KeychainService.read(for: target.credentialId) else {
            throw SSHError.missingPassword
        }
        
        return try await SSHClient.connect(
            host: target.host,
            port: target.port,
            authenticationMethod: .passwordBased(username: target.username, password: password),
            hostKeyValidator: .acceptAnything(),
            reconnect: .never
        )
    }
    
    @MainActor
    static func testConnection (_ server: Server) async throws -> String {
        try await testConnection(SSHTarget(server))
    }
    
    @concurrent
    static func testConnection (_ target: SSHTarget) async throws -> String {
        let client = try await connect(to: target)
        
        do {
            let output = try await client.executeCommand("whoami && hostname", mergeStreams: true)
            
            try await client.close()
            
            return String(buffer: output).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            try? await client.close()
            throw error
        }
    }
}
