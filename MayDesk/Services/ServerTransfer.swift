//
//  ServerTransfer.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 16/12/26.
//

import Foundation
import CryptoKit
import CommonCrypto
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct ServerExportFile: Codable, Sendable {
    struct Encryption: Codable, Sendable {
        var algorithm = "AES-256-GCM"
        var kdf = "PBKDF2-HMAC-SHA256"
        var iterations: Int
        var salt: String
    }
    
    struct Entry: Codable, Sendable, Equatable {
        var name: String
        var host: String
        var port: Int
        var username: String
        var projectsPath: String
        var useSudo: Bool
        var password: String?
        var projectsPaths: [String]? = nil
    }
    
    var format = ServerTransfer.format
    var version = ServerTransfer.version
    var exportedAt: Date
    var encryption: Encryption?
    var servers: [Entry]
}

nonisolated enum ServerTransferError: LocalizedError {
    case keyDerivationFailed
    case notEncrypted
    case wrongPassphrase
    
    var errorDescription: String? {
        switch self {
        case .keyDerivationFailed: "Couldn't prepare the encryption key."
        case .notEncrypted: "This file doesn't contain encrypted passwords."
        case .wrongPassphrase: "The passphrase is incorrect or the file is damaged."
        }
    }
}

nonisolated enum ServerTransfer {
    static let format = "maydesk-servers"
    static let version = 1
    static let iterations = 600_000
    static let minimumPassphraseLength = 8
    
    @concurrent
    static func exportData (_ entries: [ServerExportFile.Entry], passphrase: String?) async throws -> Data {
        let file = try makeFile(entries, passphrase: passphrase, iterations: iterations, exportedAt: .now)
        return try encode(file)
    }
    
    static func makeFile (
        _ entries: [ServerExportFile.Entry],
        passphrase: String?,
        iterations: Int,
        exportedAt: Date
    ) throws -> ServerExportFile {
        guard let passphrase else {
            let stripped = entries.map { entry in
                var entry = entry
                entry.password = nil
                return entry
            }
            return ServerExportFile(exportedAt: exportedAt, encryption: nil, servers: stripped)
        }
        
        let salt = randomBytes(16)
        let key = try deriveKey(passphrase: passphrase, salt: salt, iterations: iterations)
        let encrypted = try entries.map { entry in
            var entry = entry
            if let password = entry.password {
                let sealed = try AES.GCM.seal(Data(password.utf8), using: key)
                entry.password = sealed.combined?.base64EncodedString()
            }
            return entry
        }
        
        return ServerExportFile(
            exportedAt: exportedAt,
            encryption: .init(iterations: iterations, salt: salt.base64EncodedString()),
            servers: encrypted
        )
    }
    
    static func encode (_ file: ServerExportFile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(file)
    }
    
    static func decode (_ data: Data) throws -> ServerExportFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ServerExportFile.self, from: data)
    }
    
    static func decryptPassword (_ value: String, in file: ServerExportFile, passphrase: String) throws -> String {
        guard let encryption = file.encryption, let salt = Data(base64Encoded: encryption.salt) else {
            throw ServerTransferError.notEncrypted
        }
        let key = try deriveKey(passphrase: passphrase, salt: salt, iterations: encryption.iterations)
        guard
            let combined = Data(base64Encoded: value),
            let box = try? AES.GCM.SealedBox(combined: combined),
            let plain = try? AES.GCM.open(box, using: key),
            let password = String(data: plain, encoding: .utf8)
        else {
            throw ServerTransferError.wrongPassphrase
        }
        return password
    }
    
    static func deriveKey (passphrase: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let password = Array(passphrase.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        
        let status = password.withUnsafeBufferPointer { passwordBuffer in
            salt.withUnsafeBytes { saltBuffer in
                passwordBuffer.withMemoryRebound(to: CChar.self) { passwordChars in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordChars.baseAddress,
                        passwordChars.count,
                        saltBuffer.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        &derived,
                        derived.count
                    )
                }
            }
        }
        
        guard status == kCCSuccess else { throw ServerTransferError.keyDerivationFailed }
        return SymmetricKey(data: derived)
    }
    
    private static func randomBytes (_ count: Int) -> Data {
        SymmetricKey(size: SymmetricKeySize(bitCount: count * 8)).withUnsafeBytes { Data($0) }
    }
    
    static func defaultFileName (on date: Date = .now) -> String {
        "MayDesk Servers \(date.formatted(.iso8601.year().month().day()))"
    }
}

nonisolated struct ServerExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    
    let data: Data
    
    init (data: Data) {
        self.data = data
    }
    
    init (configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    
    func fileWrapper (configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
