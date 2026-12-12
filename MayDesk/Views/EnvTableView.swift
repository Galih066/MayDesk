//
//  EnvTableView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import SwiftUI

struct EnvTableView: View {
    let document: EnvDocument
    let showAll: Bool
    
    @State private var revealed: Set<EnvEntry.ID> = []
    
    private let mask = "••••••••"
    
    private struct Row: Identifiable, Equatable {
        let entry: EnvEntry
        let isVisible: Bool
        let canToggle: Bool
        let isDuplicate: Bool
        
        var id: EnvEntry.ID { entry.id }
    }
    
    private var rows: [Row] {
        let duplicates = document.duplicateKeys
        return document.entries.map { entry in
            Row(
                entry: entry,
                isVisible: showAll || revealed.contains(entry.id),
                canToggle: !showAll && !entry.value.isEmpty,
                isDuplicate: duplicates.contains(entry.key)
            )
        }
    }
    
    var body: some View {
        let rows = rows
        
        VStack(spacing: 0) {
            Table(rows) {
                TableColumn("Key") { row in
                    HStack(spacing: 6) {
                        Text(row.entry.key)
                            .monospaced()
                            .textSelection(.enabled)
                        if row.isDuplicate {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .help("\(row.entry.key) appears more than once. The app usually uses the last one.")
                        }
                    }
                }
                .width(min: 120, ideal: 200)
                
                TableColumn("Value") { row in
                    valueCell(row)
                }
                .width(min: 160, ideal: 320)
                
                TableColumn("") { row in
                    if row.canToggle {
                        Button(row.isVisible ? "Hide" : "Show", systemImage: row.isVisible ? "eye.slash" : "eye") {
                            toggle(row.id)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help(row.isVisible ? "Hide value" : "Show value")
                        .pointerStyle(.link)
                        .frame(maxWidth: .infinity)
                    }
                }
                .width(32)
            }
            .overlay {
                if rows.isEmpty {
                    ContentUnavailableView(
                        "No variables",
                        systemImage: "list.bullet.rectangle",
                        description: Text("This file has no KEY=value lines.")
                    )
                }
            }
            
            footer
        }
    }
    
    @ViewBuilder
    private func valueCell (_ row: Row) -> some View {
        let entry = row.entry
        
        HStack(spacing: 6) {
            if entry.value.isEmpty {
                Text("empty")
                    .italic()
                    .foregroundStyle(.secondary)
            } else if row.isVisible {
                Text(entry.value)
                    .monospaced()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .help(entry.value)
            } else {
                Text(mask)
                    .foregroundStyle(.secondary)
            }
            
            if entry.isMultiline {
                EnvTag(text: "multi-line")
            }
            if let comment = entry.comment {
                Image(systemName: "text.bubble")
                    .foregroundStyle(.secondary)
                    .help(comment)
            }
        }
    }
    
    private func toggle (_ id: EnvEntry.ID) {
        if revealed.contains(id) {
            revealed.remove(id)
        } else {
            revealed.insert(id)
        }
    }
    
    @ViewBuilder
    private var footer: some View {
        let kept = document.keptLineCount - document.unparsedLines.count
        let unparsed = document.unparsedLines.count
        
        if kept > 0 || unparsed > 0 {
            VStack(alignment: .leading, spacing: 4) {
                if kept > 0 {
                    Text("\(kept) \(kept == 1 ? "comment or blank line is" : "comments and blank lines are") kept in the file. Switch to Raw to see them.")
                        .foregroundStyle(.secondary)
                }
                if unparsed > 0 {
                    Text("\(unparsed) \(unparsed == 1 ? "line isn't" : "lines aren't") in KEY=value form and \(unparsed == 1 ? "is" : "are") kept as-is. Switch to Raw to see \(unparsed == 1 ? "it" : "them").")
                        .foregroundStyle(.orange)
                }
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }
}

private struct EnvTag: View {
    let text: String
    
    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(.fill.tertiary, in: .capsule)
    }
}
