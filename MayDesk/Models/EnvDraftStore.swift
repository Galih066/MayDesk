//
//  EnvDraftStore.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 12/12/26.
//

import Foundation
import Observation

struct EnvDraftKey: Hashable {
    let locationID: String
    let fileName: String
}

struct EnvDraft {
    let baseHash: String
    var document: EnvDocument
    var rawText: String?
    var changeCount: Int
}

@MainActor
@Observable
final class EnvDraftStore {
    static let shared = EnvDraftStore()
    
    private(set) var drafts: [EnvDraftKey: EnvDraft] = [:]
    
    private init () {}
    
    func draft (for key: EnvDraftKey) -> EnvDraft? {
        drafts[key]
    }
    
    func save (_ draft: EnvDraft, for key: EnvDraftKey) {
        drafts[key] = draft
    }
    
    func discard (_ key: EnvDraftKey) {
        drafts[key] = nil
    }
    
    func discardAll (in locationIDs: Set<String>) {
        drafts = drafts.filter { !locationIDs.contains($0.key.locationID) }
    }
    
    func hasDrafts (in locationIDs: Set<String>) -> Bool {
        drafts.keys.contains { locationIDs.contains($0.locationID) }
    }
    
    func drafts (in locationIDs: Set<String>) -> [(key: EnvDraftKey, draft: EnvDraft)] {
        drafts
            .filter { locationIDs.contains($0.key.locationID) }
            .map { (key: $0.key, draft: $0.value) }
            .sorted { $0.key.fileName < $1.key.fileName }
    }
}
