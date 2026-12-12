//
//  EnvBatch.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 12/12/26.
//

import Foundation

nonisolated struct EnvBatchOperation: Sendable, Equatable, Identifiable {
    enum Kind: String, Sendable, CaseIterable, Identifiable {
        case set = "Set"
        case remove = "Remove"
        
        var id: String { rawValue }
    }
    
    let id = UUID()
    var kind: Kind = .set
    var key = ""
    var value = ""
    
    var trimmedKey: String {
        key.trimmingCharacters(in: .whitespaces)
    }
}

nonisolated enum EnvKeyChange: Sendable, Equatable {
    case add
    case update
    case same
    case remove
    case notPresent
    
    var isChange: Bool {
        switch self {
        case .add, .update, .remove: true
        case .same, .notPresent: false
        }
    }
    
    var label: String {
        switch self {
        case .add: "add"
        case .update: "update"
        case .same: "same"
        case .remove: "remove"
        case .notPresent: "not present"
        }
    }
}

nonisolated struct EnvBatchResult: Sendable {
    let changes: [String: EnvKeyChange]
    let text: String
    
    var hasChanges: Bool {
        changes.values.contains(where: \.isChange)
    }
}

nonisolated enum EnvBatch {
    static func validationErrors (_ operations: [EnvBatchOperation]) -> [EnvBatchOperation.ID: String] {
        var errors: [EnvBatchOperation.ID: String] = [:]
        var seen: Set<String> = []
        
        for operation in operations {
            let key = operation.trimmedKey
            if key.isEmpty {
                errors[operation.id] = "Key is required."
            } else if key.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_.\-]*/) == nil {
                errors[operation.id] = "Use letters, numbers, _ . or - only, and don't start with a number."
            } else if !seen.insert(key).inserted {
                errors[operation.id] = "\(key) is used more than once."
            }
        }
        return errors
    }
    
    static func apply (_ operations: [EnvBatchOperation], to text: String) -> EnvBatchResult {
        var document = EnvDocument(parsing: text)
        if text.isEmpty {
            document.endsWithNewline = true
        }
        var changes: [String: EnvKeyChange] = [:]
        
        for operation in operations {
            let key = operation.trimmedKey
            let existing = document.entries.filter { !$0.isDeleted && $0.key == key }
            
            switch operation.kind {
            case .set:
                if existing.isEmpty {
                    document.append(key: key, value: operation.value)
                    changes[key] = .add
                } else if existing.allSatisfy({ $0.value == operation.value }) {
                    changes[key] = .same
                } else {
                    for entry in existing {
                        document.update(entry.id, value: operation.value)
                    }
                    changes[key] = .update
                }
            case .remove:
                if existing.isEmpty {
                    changes[key] = .notPresent
                } else {
                    for entry in existing {
                        document.setDeleted(entry.id, true)
                    }
                    changes[key] = .remove
                }
            }
        }
        
        let hasChanges = changes.values.contains(where: \.isChange)
        return EnvBatchResult(changes: changes, text: hasChanges ? document.serialized() : text)
    }
    
    static func duplicateKeys (in text: String, among operations: [EnvBatchOperation]) -> [String] {
        let duplicates = EnvDocument(parsing: text).duplicateKeys
        return operations.map(\.trimmedKey).filter { duplicates.contains($0) }
    }
}
