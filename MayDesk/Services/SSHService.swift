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

enum SSHService {
    static func connect (to server: Server) async throws -> SSHClient {
        guard let password = KeychainService.read(for: server.credentialId.uuidString) else {
            throw SSHError.missingPassword
        }
        
        return try await SSHClient.connect(
            host: server.host,
            port: server.port,
            authenticationMethod: .passwordBased(username: server.username, password: password),
            hostKeyValidator: .acceptAnything(),
            reconnect: .never
        )
    }
    
    static func testConnection (_ server: Server) async throws -> String {
        let client = try await connect(to: server)
        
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
