//
//  ServerTransferTests.swift
//  MayDeskTests
//
//  Created by Galih Dapa Imanda on 16/12/26.
//

import Foundation
import Testing
@testable import MayDesk

struct ServerTransferTests {
    private let entry = ServerExportFile.Entry(
        name: "primary",
        host: "10.0.0.5",
        port: 22,
        username: "deploy",
        projectsPath: "/var/www/html",
        useSudo: true,
        password: "s3cret-p@ss"
    )
    
    @Test func withoutPassphraseDropsPasswords () throws {
        let file = try ServerTransfer.makeFile([entry], passphrase: nil, iterations: 1_000, exportedAt: .now)
        #expect(file.encryption == nil)
        #expect(file.servers.first?.password == nil)
        #expect(file.servers.first?.host == "10.0.0.5")
    }
    
    @Test func encryptedPasswordRoundTrips () throws {
        let file = try ServerTransfer.makeFile([entry], passphrase: "correct horse", iterations: 1_000, exportedAt: .now)
        let stored = try #require(file.servers.first?.password)
        #expect(stored != entry.password)
        #expect(file.encryption?.iterations == 1_000)
        
        let decoded = try ServerTransfer.decode(ServerTransfer.encode(file))
        let password = try ServerTransfer.decryptPassword(stored, in: decoded, passphrase: "correct horse")
        #expect(password == "s3cret-p@ss")
    }
    
    @Test func wrongPassphraseFails () throws {
        let file = try ServerTransfer.makeFile([entry], passphrase: "correct horse", iterations: 1_000, exportedAt: .now)
        let stored = try #require(file.servers.first?.password)
        #expect(throws: ServerTransferError.self) {
            try ServerTransfer.decryptPassword(stored, in: file, passphrase: "wrong horse")
        }
    }
    
    @Test func plainTextPasswordNeverAppearsInFile () throws {
        let file = try ServerTransfer.makeFile([entry], passphrase: "correct horse", iterations: 1_000, exportedAt: .now)
        let json = try #require(String(data: ServerTransfer.encode(file), encoding: .utf8))
        #expect(!json.contains("s3cret-p@ss"))
        #expect(json.contains("\"format\" : \"maydesk-servers\""))
    }
}
