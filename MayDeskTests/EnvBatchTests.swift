//
//  EnvBatchTests.swift
//  MayDeskTests
//
//  Created by Galih Dapa Imanda on 12/12/26.
//

import Testing
@testable import MayDesk

struct EnvBatchTests {
    private func set (_ key: String, _ value: String) -> EnvBatchOperation {
        EnvBatchOperation(kind: .set, key: key, value: value)
    }
    
    private func remove (_ key: String) -> EnvBatchOperation {
        EnvBatchOperation(kind: .remove, key: key)
    }
    
    @Test func updatesExistingKeyInPlace () {
        let result = EnvBatch.apply([set("B", "new")], to: "# top\nA=1\nB=old # note\nC=3\n")
        
        #expect(result.changes["B"] == .update)
        #expect(result.text == "# top\nA=1\nB=new # note\nC=3\n")
    }
    
    @Test func addsMissingKeyAtEnd () {
        let result = EnvBatch.apply([set("NEW", "it's")], to: "A=1\n")
        
        #expect(result.changes["NEW"] == .add)
        #expect(result.text == "A=1\nNEW=\"it's\"\n")
    }
    
    @Test func addsToEmptyFileWithNewline () {
        let result = EnvBatch.apply([set("A", "1")], to: "")
        
        #expect(result.text == "A=1\n")
    }
    
    @Test func reportsSameWithoutRewriting () {
        let text = "A = 1\n"
        let result = EnvBatch.apply([set("A", "1")], to: text)
        
        #expect(result.changes["A"] == .same)
        #expect(!result.hasChanges)
        #expect(result.text == text)
    }
    
    @Test func removesKeyAndReportsMissing () {
        let result = EnvBatch.apply([remove("A"), remove("Z")], to: "A=1\nB=2\n")
        
        #expect(result.changes["A"] == .remove)
        #expect(result.changes["Z"] == .notPresent)
        #expect(result.text == "B=2\n")
    }
    
    @Test func keepsQuoteStyleOnUpdate () {
        let result = EnvBatch.apply([set("A", "x")], to: "export A='old'\n")
        
        #expect(result.text == "export A='x'\n")
    }
    
    @Test func findsDuplicateKeysAmongOperations () {
        let duplicates = EnvBatch.duplicateKeys(in: "A=1\nA=2\nB=3\n", among: [set("A", "x"), set("B", "y")])
        
        #expect(duplicates == ["A"])
    }
    
    @Test func validatesOperations () {
        let empty = set("", "x")
        let invalid = set("1BAD", "x")
        let first = set("OK", "x")
        let repeated = remove("OK")
        let errors = EnvBatch.validationErrors([empty, invalid, first, repeated])
        
        #expect(errors[empty.id] != nil)
        #expect(errors[invalid.id] != nil)
        #expect(errors[first.id] == nil)
        #expect(errors[repeated.id] != nil)
    }
}
