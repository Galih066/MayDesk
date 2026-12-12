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
    
    var isMultiline: Bool {
        raw.contains("\n")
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
        for entry in entries where !seen.insert(entry.key).inserted {
            duplicates.insert(entry.key)
        }
        return duplicates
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
    
    func serialized () -> String {
        var text = lines.map { line in
            switch line {
            case .entry(let entry): return entry.raw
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
                    lines.append(.entry(EnvEntry(
                        key: key,
                        value: quote == .double ? unescape(inner) : inner,
                        quote: quote,
                        hasExport: hasExport,
                        comment: comment(in: after),
                        raw: rawLines[index...last].joined(separator: "\n")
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
                raw: line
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
