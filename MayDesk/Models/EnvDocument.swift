//
//  EnvDocument.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import Foundation

nonisolated struct EnvEntry: Sendable, Equatable, Identifiable {
    enum Quote: Sendable, Equatable {
        case none
        case single
        case double
        case backtick
    }
    
    let id = UUID()
    var key: String
    var value: String
    var quote: Quote
    var hasExport: Bool
    var comment: String?
    var raw: String
    var parsedKey: String? = nil
    var parsedValue: String? = nil
    var rawKey: String? = nil
    var rawValue: String? = nil
    var isDeleted = false
    
    var isMultiline: Bool {
        raw.contains("\n") || value.contains("\n")
    }
    
    var isNew: Bool {
        parsedKey == nil
    }
    
    var isEdited: Bool {
        !isNew && (key != parsedKey || value != parsedValue)
    }
    
    var isChanged: Bool {
        isNew || isEdited || isDeleted
    }
    
    var output: String {
        rawKey != nil && key == rawKey && value == rawValue ? raw : rendered
    }
    
    var rendered: String {
        var line = (hasExport ? "export " : "") + key + "=" + Self.encode(value, preferring: quote)
        if let comment {
            line += " " + comment
        }
        return line
    }
    
    static func encode (_ value: String, preferring quote: Quote) -> String {
        let hasNewline = value.contains("\n") || value.contains("\r")
        
        switch quote {
        case .single where !value.contains("'") && !hasNewline:
            return "'\(value)'"
        case .backtick where !value.contains("`") && !hasNewline:
            return "`\(value)`"
        case .double:
            return doubleQuoted(value)
        default:
            return needsQuoting(value) ? doubleQuoted(value) : value
        }
    }
    
    private static func needsQuoting (_ value: String) -> Bool {
        if value.isEmpty { return false }
        if value != value.trimmingCharacters(in: .whitespaces) { return true }
        if value.hasPrefix("#") || value.contains(" #") || value.contains("\t#") { return true }
        return value.contains { "\"'`\n\r".contains($0) }
    }
    
    private static func doubleQuoted (_ value: String) -> String {
        var result = "\""
        for character in value {
            switch character {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\r\n": result += "\\r\\n"
            default: result.append(character)
            }
        }
        return result + "\""
    }
}

nonisolated struct EnvDocument: Sendable, Equatable {
    enum Line: Sendable, Equatable {
        case entry(EnvEntry)
        case other(String)
    }
    
    var lines: [Line]
    var usesCRLF: Bool
    var endsWithNewline: Bool
    
    var entries: [EnvEntry] {
        lines.compactMap { line in
            if case .entry(let entry) = line { return entry }
            return nil
        }
    }
    
    var keptLineCount: Int {
        lines.filter { if case .other = $0 { true } else { false } }.count
    }
    
    var unparsedLines: [String] {
        lines.compactMap { line in
            guard case .other(let text) = line else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty || trimmed.hasPrefix("#") ? nil : text
        }
    }
    
    var duplicateKeys: Set<String> {
        var seen: Set<String> = []
        var duplicates: Set<String> = []
        for entry in entries where !entry.isDeleted && !seen.insert(entry.key).inserted {
            duplicates.insert(entry.key)
        }
        return duplicates
    }
    
    var changeCount: Int {
        entries.filter(\.isChanged).count
    }
    
    var changeSummary: (added: [String], changed: [String], removed: [String]) {
        var added: [String] = []
        var changed: [String] = []
        var removed: [String] = []
        
        for entry in entries {
            if entry.isDeleted {
                if !entry.isNew { removed.append(entry.parsedKey ?? entry.key) }
            } else if entry.isNew {
                added.append(entry.key)
            } else if entry.isEdited {
                if let parsedKey = entry.parsedKey, parsedKey != entry.key {
                    changed.append("\(parsedKey) → \(entry.key)")
                } else {
                    changed.append(entry.key)
                }
            }
        }
        return (added, changed, removed)
    }
    
    var validationErrors: [EnvEntry.ID: String] {
        let duplicates = duplicateKeys
        var errors: [EnvEntry.ID: String] = [:]
        
        for entry in entries where !entry.isDeleted && (entry.isNew || entry.isEdited) {
            if entry.key.isEmpty {
                errors[entry.id] = "Key is required."
            } else if entry.key.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_.\-]*/) == nil {
                errors[entry.id] = "Use letters, numbers, _ . or - only, and don't start with a number."
            } else if duplicates.contains(entry.key) {
                errors[entry.id] = "\(entry.key) is already used in this file."
            }
        }
        return errors
    }
    
    func entry (_ id: EnvEntry.ID) -> EnvEntry? {
        entries.first { $0.id == id }
    }
    
    mutating func update (_ id: EnvEntry.ID, key: String? = nil, value: String? = nil) {
        modify(id) { entry in
            if let key { entry.key = key }
            if let value { entry.value = value }
        }
    }
    
    mutating func setDeleted (_ id: EnvEntry.ID, _ isDeleted: Bool) {
        if isDeleted, entry(id)?.isNew == true {
            lines.removeAll { line in
                if case .entry(let entry) = line { return entry.id == id }
                return false
            }
            return
        }
        modify(id) { $0.isDeleted = isDeleted }
    }
    
    @discardableResult
    mutating func append (key: String = "", value: String = "") -> EnvEntry.ID {
        let entry = EnvEntry(key: key, value: value, quote: .none, hasExport: false, comment: nil, raw: "")
        lines.append(.entry(entry))
        return entry.id
    }
    
    private mutating func modify (_ id: EnvEntry.ID, _ change: (inout EnvEntry) -> Void) {
        guard let index = lines.firstIndex(where: { line in
            if case .entry(let entry) = line { return entry.id == id }
            return false
        }), case .entry(var entry) = lines[index] else { return }
        
        change(&entry)
        lines[index] = .entry(entry)
    }
    
    init (parsing text: String) {
        let withoutCR = text.replacingOccurrences(of: "\r\n", with: "\n")
        usesCRLF = text.contains("\r\n") && !withoutCR.contains("\r")
            && text.components(separatedBy: "\n").count == text.components(separatedBy: "\r\n").count
        
        let source = usesCRLF ? withoutCR : text
        endsWithNewline = source.hasSuffix("\n")
        
        var rawLines = source.isEmpty ? [] : source.components(separatedBy: "\n")
        if endsWithNewline {
            rawLines.removeLast()
        }
        
        lines = Self.parse(rawLines)
    }
    
    init (parsing text: String, comparedTo original: EnvDocument) {
        self.init(parsing: text)
        
        var unmatched = original.entries.filter { !$0.isDeleted && !$0.isNew }
        
        for index in lines.indices {
            guard case .entry(var entry) = lines[index] else { continue }
            
            if let match = unmatched.firstIndex(where: { $0.parsedKey == entry.key }) {
                entry.parsedKey = unmatched[match].parsedKey
                entry.parsedValue = unmatched[match].parsedValue
                unmatched.remove(at: match)
            } else {
                entry.parsedKey = nil
                entry.parsedValue = nil
            }
            lines[index] = .entry(entry)
        }
        
        for var removed in unmatched {
            removed.key = removed.parsedKey ?? removed.key
            removed.value = removed.parsedValue ?? removed.value
            removed.isDeleted = true
            lines.append(.entry(removed))
        }
    }
    
    func serialized () -> String {
        var text = lines.compactMap { line -> String? in
            switch line {
            case .entry(let entry): return entry.isDeleted ? nil : entry.output
            case .other(let text): return text
            }
        }
        .joined(separator: "\n")
        
        if endsWithNewline {
            text += "\n"
        }
        return usesCRLF ? text.replacingOccurrences(of: "\n", with: "\r\n") : text
    }
    
    private static func parse (_ rawLines: [String]) -> [Line] {
        var lines: [Line] = []
        var index = 0
        
        while index < rawLines.count {
            let line = rawLines[index]
            
            guard let match = line.wholeMatch(of: /\s*(export\s+)?([A-Za-z_][A-Za-z0-9_.\-]*)\s*=[ \t]*(.*)/) else {
                lines.append(.other(line))
                index += 1
                continue
            }
            
            let hasExport = match.output.1 != nil
            let key = String(match.output.2)
            let rest = String(match.output.3)
            
            if let quoteCharacter = rest.first, let quote = quoteKind(quoteCharacter) {
                var body = String(rest.dropFirst())
                var last = index
                var closing = closingIndex(in: body, quote: quoteCharacter)
                
                while closing == nil, last + 1 < rawLines.count {
                    last += 1
                    body += "\n" + rawLines[last]
                    closing = closingIndex(in: body, quote: quoteCharacter)
                }
                
                if let closing {
                    let inner = String(body[..<closing])
                    let after = String(body[body.index(after: closing)...])
                    let value = quote == .double ? unescape(inner) : inner
                    lines.append(.entry(EnvEntry(
                        key: key,
                        value: value,
                        quote: quote,
                        hasExport: hasExport,
                        comment: comment(in: after),
                        raw: rawLines[index...last].joined(separator: "\n"),
                        parsedKey: key,
                        parsedValue: value,
                        rawKey: key,
                        rawValue: value
                    )))
                    index = last + 1
                    continue
                }
            }
            
            let (value, comment) = splitUnquoted(rest)
            lines.append(.entry(EnvEntry(
                key: key,
                value: value,
                quote: .none,
                hasExport: hasExport,
                comment: comment,
                raw: line,
                parsedKey: key,
                parsedValue: value,
                rawKey: key,
                rawValue: value
            )))
            index += 1
        }
        
        return lines
    }
    
    private static func quoteKind (_ character: Character) -> EnvEntry.Quote? {
        switch character {
        case "\"": return .double
        case "'": return .single
        case "`": return .backtick
        default: return nil
        }
    }
    
    private static func closingIndex (in body: String, quote: Character) -> String.Index? {
        var index = body.startIndex
        while index < body.endIndex {
            let character = body[index]
            if quote == "\"", character == "\\" {
                index = body.index(after: index)
                if index < body.endIndex {
                    index = body.index(after: index)
                }
                continue
            }
            if character == quote {
                return index
            }
            index = body.index(after: index)
        }
        return nil
    }
    
    private static func unescape (_ text: String) -> String {
        var result = ""
        var iterator = text.makeIterator()
        while let character = iterator.next() {
            guard character == "\\", let next = iterator.next() else {
                result.append(character)
                continue
            }
            switch next {
            case "n": result.append("\n")
            case "r": result.append("\r")
            case "t": result.append("\t")
            case "\"": result.append("\"")
            case "\\": result.append("\\")
            default:
                result.append("\\")
                result.append(next)
            }
        }
        return result
    }
    
    private static func comment (in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("#") ? trimmed : nil
    }
    
    private static func splitUnquoted (_ text: String) -> (String, String?) {
        if text.hasPrefix("#") {
            return ("", text)
        }
        if let match = text.firstMatch(of: /[ \t]+#/) {
            let value = String(text[..<match.range.lowerBound])
            let comment = String(text[match.range.upperBound...])
            return (value, "#" + comment)
        }
        return (text.trimmingCharacters(in: .whitespaces), nil)
    }
}
