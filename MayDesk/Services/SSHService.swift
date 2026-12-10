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
    
    @concurrent
    static func scanProjects (
        _ target: SSHTarget,
        in projectsPath: String?,
        onScanning: @escaping @Sendable @MainActor () -> Void
    ) async throws -> ProjectScan {
        let client = try await connect(to: target)
        
        do {
            try Task.checkCancellation()
            
            guard let projectsPath else {
                try await client.close()
                return .connected
            }
            
            await onScanning()
            let output = try await client.executeCommand(scanCommand(for: projectsPath))
            try await client.close()
            
            return parseScan(String(buffer: output))
        } catch {
            try? await client.close()
            throw error
        }
    }
    
    private static let missingDirectoryMarker = "__MAYDESK_NO_DIR__"
    
    private static func scanCommand (for projectsPath: String) -> String {
        let script = """
        cd -- "$1" 2>/dev/null || { echo "\(missingDirectoryMarker)"; exit 0; }
        for d in */; do
          [ -d "$d.git" ] || continue
          u=$(git -C "$d" -c safe.directory="*" config --get remote.origin.url 2>/dev/null)
          printf "%s\\t%s\\n" "$PWD/${d%/}" "$u"
        done
        exit 0
        """
        return "sh -c \(shellQuoted(script)) sh \(shellQuoted(projectsPath))"
    }
    
    private static func shellQuoted (_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    
    private static func parseScan (_ output: String) -> ProjectScan {
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        
        if lines.contains(missingDirectoryMarker) {
            return .missingDirectory
        }
        
        let repos = lines.compactMap { line -> DiscoveredRepo? in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard let path = parts.first, !path.isEmpty else { return nil }
            return DiscoveredRepo(path: String(path), remoteURL: parts.count > 1 ? String(parts[1]) : "")
        }
        return .repos(repos)
    }
}

nonisolated struct DiscoveredRepo: Sendable {
    let path: String
    let remoteURL: String
}

nonisolated enum ProjectScan: Sendable {
    case connected
    case missingDirectory
    case repos([DiscoveredRepo])
}
