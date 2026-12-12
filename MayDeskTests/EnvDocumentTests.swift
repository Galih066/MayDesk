//
//  EnvDocumentTests.swift
//  MayDeskTests
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import Testing
@testable import MayDesk

struct EnvDocumentTests {
    private func entry (_ key: String, in document: EnvDocument) -> EnvEntry? {
        document.entries.first { $0.key == key }
    }
    
    @Test func parsesBasicEntries () {
        let document = EnvDocument(parsing: "A=1\nB = two\nexport C=3\n")
        
        #expect(document.entries.map(\.key) == ["A", "B", "C"])
        #expect(entry("A", in: document)?.value == "1")
        #expect(entry("B", in: document)?.value == "two")
        #expect(entry("C", in: document)?.value == "3")
        #expect(entry("C", in: document)?.hasExport == true)
    }
    
    @Test func keepsCommentsAndBlankLines () {
        let document = EnvDocument(parsing: "# header\n\nA=1\n  # indented\n")
        
        #expect(document.entries.count == 1)
        #expect(document.keptLineCount == 3)
        #expect(document.unparsedLines.isEmpty)
    }
    
    @Test func parsesQuotedValues () {
        let document = EnvDocument(parsing: #"""
        D="hello world"
        S='literal $HOME \n'
        E="line\nnext \"q\""
        H="a # not comment" # real comment
        """#)
        
        #expect(entry("D", in: document)?.value == "hello world")
        #expect(entry("D", in: document)?.quote == .double)
        #expect(entry("S", in: document)?.value == #"literal $HOME \n"#)
        #expect(entry("S", in: document)?.quote == .single)
        #expect(entry("E", in: document)?.value == "line\nnext \"q\"")
        #expect(entry("H", in: document)?.value == "a # not comment")
        #expect(entry("H", in: document)?.comment == "# real comment")
    }
    
    @Test func parsesInlineCommentsOnUnquotedValues () {
        let document = EnvDocument(parsing: "A=value # note\nB=pa#ss\nC=\nD= # only comment\n")
        
        #expect(entry("A", in: document)?.value == "value")
        #expect(entry("A", in: document)?.comment == "# note")
        #expect(entry("B", in: document)?.value == "pa#ss")
        #expect(entry("C", in: document)?.value == "")
        #expect(entry("D", in: document)?.value == "")
        #expect(entry("D", in: document)?.comment == "# only comment")
    }
    
    @Test func parsesMultilineQuotedValues () {
        let text = "KEY=\"-----BEGIN-----\nabc\n-----END-----\"\nNEXT=1\n"
        let document = EnvDocument(parsing: text)
        
        #expect(document.entries.map(\.key) == ["KEY", "NEXT"])
        #expect(entry("KEY", in: document)?.value == "-----BEGIN-----\nabc\n-----END-----")
        #expect(entry("KEY", in: document)?.isMultiline == true)
    }
    
    @Test func unterminatedQuoteFallsBackToSingleLine () {
        let document = EnvDocument(parsing: "A=\"open\nB=2\n")
        
        #expect(document.entries.map(\.key) == ["A", "B"])
        #expect(entry("A", in: document)?.value == "\"open")
    }
    
    @Test func reportsUnparsedLinesAndDuplicates () {
        let document = EnvDocument(parsing: "A=1\nnot a variable\nMY KEY=x\nA=2\n")
        
        #expect(document.unparsedLines == ["not a variable", "MY KEY=x"])
        #expect(document.duplicateKeys == ["A"])
    }
    
    @Test func editingValueKeepsStyleAndOtherLines () throws {
        var document = EnvDocument(parsing: "# db\nexport HOST='old' # main\nPORT=5432\n")
        let host = try #require(entry("HOST", in: document))
        
        document.update(host.id, value: "new")
        
        #expect(document.serialized() == "# db\nexport HOST='new' # main\nPORT=5432\n")
        #expect(document.changeCount == 1)
    }
    
    @Test func revertingValueRestoresOriginalLine () throws {
        var document = EnvDocument(parsing: "A=\"x\"   # spaced\n")
        let a = try #require(entry("A", in: document))
        
        document.update(a.id, value: "y")
        document.update(a.id, value: "x")
        
        #expect(document.serialized() == "A=\"x\"   # spaced\n")
        #expect(document.changeCount == 0)
    }
    
    @Test func quotesValuesThatNeedIt () throws {
        var document = EnvDocument(parsing: "A=1\n")
        let a = try #require(entry("A", in: document))
        
        document.update(a.id, value: "has space # and \"quote\"\nline2")
        
        #expect(document.serialized() == "A=\"has space # and \\\"quote\\\"\\nline2\"\n")
        #expect(EnvDocument(parsing: document.serialized()).entries.first?.value == "has space # and \"quote\"\nline2")
    }
    
    @Test func addAndDeleteEntries () throws {
        var document = EnvDocument(parsing: "A=1\nB=2")
        let b = try #require(entry("B", in: document))
        
        document.setDeleted(b.id, true)
        let added = document.append(key: "C", value: "3")
        
        #expect(document.serialized() == "A=1\nC=3")
        #expect(document.changeCount == 2)
        
        document.setDeleted(b.id, false)
        document.setDeleted(added, true)
        
        #expect(document.serialized() == "A=1\nB=2")
        #expect(document.changeCount == 0)
    }
    
    @Test func rawEditComparesWithOriginalByKey () throws {
        let original = EnvDocument(parsing: "A=1\nB=2\nC=3\n")
        let edited = EnvDocument(parsing: "A=1\nB=changed\nD=4\n", comparedTo: original)
        
        #expect(entry("A", in: edited)?.isChanged == false)
        #expect(entry("B", in: edited)?.isEdited == true)
        #expect(entry("D", in: edited)?.isNew == true)
        #expect(entry("C", in: edited)?.isDeleted == true)
        #expect(edited.changeCount == 3)
        #expect(edited.serialized() == "A=1\nB=changed\nD=4\n")
    }
    
    @Test func rawEditKeepsHandWrittenFormatting () throws {
        let original = EnvDocument(parsing: "A=1\n")
        let edited = EnvDocument(parsing: "A='two words'   # note\n", comparedTo: original)
        
        #expect(edited.serialized() == "A='two words'   # note\n")
        #expect(entry("A", in: edited)?.isEdited == true)
    }
    
    @Test func undoingRemovalFromRawRestoresOriginalLine () throws {
        let original = EnvDocument(parsing: "A=1\nB=\"x y\"\n")
        var edited = EnvDocument(parsing: "A=1\n", comparedTo: original)
        let b = try #require(entry("B", in: edited))
        
        edited.setDeleted(b.id, false)
        
        #expect(edited.serialized() == "A=1\nB=\"x y\"\n")
        #expect(edited.changeCount == 0)
    }
    
    @Test func validatesEditedKeys () throws {
        var document = EnvDocument(parsing: "A=1\n")
        let empty = document.append()
        let invalid = document.append(key: "1BAD", value: "x")
        let duplicate = document.append(key: "A", value: "2")
        
        let errors = document.validationErrors
        #expect(errors[empty] != nil)
        #expect(errors[invalid] != nil)
        #expect(errors[duplicate] != nil)
        #expect(errors.count == 3)
    }
    
    @Test(arguments: [
        "",
        "A=1",
        "A=1\n",
        "# c\n\nA=1 # x\nexport B='y'\nC=\"m\nl\"\n",
        "A=1\r\nB=2\r\n",
        "A=1\nB=2\r\nC=3",
        "  weird line\n\n\n",
        "KEY=\"unterminated\nOTHER=1"
    ])
    func roundTripsUnchanged (_ text: String) {
        #expect(EnvDocument(parsing: text).serialized() == text)
    }
}
