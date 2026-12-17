//
//  ScanTests.swift
//  MayDeskTests
//
//  Created by Galih Dapa Imanda on 17/12/26.
//

import Foundation
import Testing
@testable import MayDesk

struct ScanTests {
    private func paths (_ scan: ProjectScan) -> [String]? {
        guard case .repos(let repos) = scan else { return nil }
        return repos.map(\.path)
    }
    
    @Test func findsRootAndChildRepos () {
        let output = """
        /var/www/html\tgit@github.com:acme/web.git
        /var/www/html/api/orders\tgit@github.com:acme/orders.git
        """
        #expect(paths(SSHService.parseScan(output, rootCount: 2)) == ["/var/www/html", "/var/www/html/api/orders"])
    }
    
    @Test func allRootsMissingIsMissingDirectory () {
        let output = """
        __MAYDESK_NO_DIR__\t/srv/a
        __MAYDESK_NO_DIR__\t/srv/b
        """
        guard case .missingDirectory = SSHService.parseScan(output, rootCount: 2) else {
            Issue.record("Expected missingDirectory")
            return
        }
    }
    
    @Test func partlyMissingStillReturnsRepos () {
        let output = """
        __MAYDESK_NO_DIR__\t/srv/missing
        /var/www/html/api/orders\tgit@github.com:acme/orders.git
        """
        #expect(paths(SSHService.parseScan(output, rootCount: 2)) == ["/var/www/html/api/orders"])
    }
    
    @Test func emptyButExistingFolderReturnsNoRepos () {
        #expect(paths(SSHService.parseScan("", rootCount: 1)) == [])
    }
    
    @Test func duplicatePathsAreMerged () {
        let output = """
        /var/www/html/api\tgit@github.com:acme/api.git
        /var/www/html/api\tgit@github.com:acme/api.git
        """
        #expect(paths(SSHService.parseScan(output, rootCount: 2)) == ["/var/www/html/api"])
    }
    
    @Test func cleanedPathsTrimsAndDedups () {
        let cleaned = Server.cleanedPaths([" /var/www/html/ ", "/var/www/html", "", "/var/www/html/api//", "/"])
        #expect(cleaned == ["/var/www/html", "/var/www/html/api", "/"])
    }
}
