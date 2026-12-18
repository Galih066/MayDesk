//
//  EnvTableView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import SwiftUI

struct EnvTableView: View {
    @Binding var document: EnvDocument
    let showAll: Bool
    let isEditing: Bool
    
    @State private var revealed: Set<EnvEntry.ID> = []
    @State private var selection: Set<EnvEntry.ID> = []
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool
    
    private let mask = "••••••••"
    
    private struct Row: Identifiable, Equatable {
        let entry: EnvEntry
        let isVisible: Bool
        let canToggle: Bool
        let isDuplicate: Bool
        let error: String?
        
        var id: EnvEntry.ID { entry.id }
    }
    
    private var query: String {
        searchText.trimmingCharacters(in: .whitespaces)
    }
    
    private var rows: [Row] {
        let duplicates = document.duplicateKeys
        let errors = document.validationErrors
        let query = query
        let entries = query.isEmpty ? document.entries : document.entries.filter { $0.key.localizedStandardContains(query) }
        
        return entries.map { entry in
            Row(
                entry: entry,
                isVisible: showAll || revealed.contains(entry.id),
                canToggle: !showAll && !entry.value.isEmpty && !entry.isDeleted,
                isDuplicate: duplicates.contains(entry.key),
                error: errors[entry.id]
            )
        }
    }
    
    var body: some View {
        let rows = rows
        
        VStack(spacing: 0) {
            searchField
            
            Table(rows, selection: $selection) {
                TableColumn("") { row in
                    marker(row)
                        .frame(maxWidth: .infinity)
                }
                .width(16)
                
                TableColumn("Key") { row in
                    keyCell(row)
                }
                .width(min: 120, ideal: 200)
                
                TableColumn("Value") { row in
                    valueCell(row)
                }
                .width(min: 160, ideal: 320)
                
                TableColumn("") { row in
                    actions(row)
                        .frame(maxWidth: .infinity)
                }
                .width(56)
            }
            .contextMenu(forSelectionType: EnvEntry.ID.self) { ids in
                if let id = ids.first, let row = self.rows.first(where: { $0.id == id }) {
                    rowMenu(row)
                }
            }
            .overlay {
                if rows.isEmpty, !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if rows.isEmpty, !isEditing {
                    ContentUnavailableView(
                        "No variables",
                        systemImage: "list.bullet.rectangle",
                        description: Text("This file has no KEY=value lines.")
                    )
                }
            }
            
            if isEditing {
                HStack {
                    Button("Add Variable", systemImage: "plus") {
                        searchText = ""
                        let id = document.append()
                        revealed.insert(id)
                    }
                    .buttonStyle(.borderless)
                    .pointerStyle(.link)
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }
            
            footer
        }
    }
    
    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search keys", text: $searchText, prompt: Text("Search keys"))
                .textFieldStyle(.plain)
                .focused($isSearchFocused)
                .onKeyPress(.escape) {
                    guard !searchText.isEmpty else { return .ignored }
                    searchText = ""
                    return .handled
                }
            if !query.isEmpty {
                Text("\(rows.count) of \(document.entries.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button("Clear Search", systemImage: "xmark.circle.fill") {
                    searchText = ""
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .pointerStyle(.link)
            }
            Button("Find") {
                isSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
    
    @ViewBuilder
    private func marker (_ row: Row) -> some View {
        let entry = row.entry
        
        if entry.isDeleted {
            Image(systemName: "minus.circle.fill")
                .foregroundStyle(.red)
                .help("Will be removed")
        } else if entry.isNew {
            Image(systemName: "plus.circle.fill")
                .foregroundStyle(.green)
                .help("New")
        } else if entry.isEdited {
            Circle()
                .fill(.orange)
                .frame(width: 8, height: 8)
                .help("Changed")
        }
    }
    
    @ViewBuilder
    private func keyCell (_ row: Row) -> some View {
        let entry = row.entry
        
        HStack(spacing: 6) {
            if isEditing, !entry.isDeleted {
                TextField("KEY", text: keyBinding(row.id))
                    .textFieldStyle(.roundedBorder)
                    .monospaced()
                    .foregroundStyle(row.error == nil ? Color.primary : Color.red)
                if let error = row.error {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                        .help(error)
                }
            } else {
                Text(entry.key)
                    .monospaced()
                    .strikethrough(entry.isDeleted)
                    .foregroundStyle(entry.isDeleted ? .secondary : .primary)
                    .textSelection(.enabled)
                if row.isDuplicate, !entry.isDeleted {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help("\(entry.key) appears more than once. The app usually uses the last one.")
                }
            }
        }
    }
    
    @ViewBuilder
    private func valueCell (_ row: Row) -> some View {
        let entry = row.entry
        
        HStack(spacing: 6) {
            if isEditing, !entry.isDeleted, !entry.isMultiline {
                if row.isVisible {
                    TextField("value", text: valueBinding(row.id))
                        .textFieldStyle(.roundedBorder)
                        .monospaced()
                } else {
                    SecureField("value", text: valueBinding(row.id))
                        .textFieldStyle(.roundedBorder)
                }
            } else if entry.value.isEmpty {
                Text("empty")
                    .italic()
                    .foregroundStyle(.secondary)
            } else if row.isVisible, !entry.isDeleted {
                Text(entry.value)
                    .monospaced()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .help(entry.value)
            } else {
                Text(mask)
                    .foregroundStyle(.secondary)
                    .strikethrough(entry.isDeleted)
            }
            
            if entry.isMultiline {
                EnvTag(text: "multi-line")
                    .help(isEditing ? "Multi-line values can only be edited in Raw." : "")
            }
            if let comment = entry.comment {
                Image(systemName: "text.bubble")
                    .foregroundStyle(.secondary)
                    .help(comment)
            }
        }
    }
    
    @ViewBuilder
    private func actions (_ row: Row) -> some View {
        HStack(spacing: 6) {
            if row.canToggle {
                Button(row.isVisible ? "Hide" : "Show", systemImage: row.isVisible ? "eye.slash" : "eye") {
                    toggle(row.id)
                }
                .help(row.isVisible ? "Hide value" : "Show value")
            }
            
            if isEditing {
                if row.entry.isDeleted {
                    Button("Undo", systemImage: "arrow.uturn.backward") {
                        document.setDeleted(row.id, false)
                    }
                    .help("Keep this variable")
                } else {
                    Button("Delete", systemImage: "trash") {
                        document.setDeleted(row.id, true)
                        revealed.remove(row.id)
                    }
                    .help("Remove this variable")
                }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .pointerStyle(.link)
    }
    
    @ViewBuilder
    private func rowMenu (_ row: Row) -> some View {
        let entry = row.entry
        let canCopyValue = row.isVisible && !entry.isDeleted && !entry.value.isEmpty
        
        Button("Copy Key", systemImage: "doc.on.doc") {
            Clipboard.copy(entry.key)
        }
        Button("Copy Value", systemImage: "doc.on.doc.fill") {
            Clipboard.copySecret(entry.value)
        }
        .disabled(!canCopyValue)
        if !canCopyValue, !entry.value.isEmpty, !entry.isDeleted {
            Text("Show the value first to copy it.")
        }
        
        if row.canToggle {
            Divider()
            Button(row.isVisible ? "Hide Value" : "Show Value", systemImage: row.isVisible ? "eye.slash" : "eye") {
                toggle(row.id)
            }
        }
        
        if isEditing {
            Divider()
            if entry.isDeleted {
                Button("Undo Delete", systemImage: "arrow.uturn.backward") {
                    document.setDeleted(row.id, false)
                }
            } else {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    document.setDeleted(row.id, true)
                    revealed.remove(row.id)
                }
            }
        }
    }
    
    private func keyBinding (_ id: EnvEntry.ID) -> Binding<String> {
        Binding(
            get: { document.entry(id)?.key ?? "" },
            set: { document.update(id, key: $0) }
        )
    }
    
    private func valueBinding (_ id: EnvEntry.ID) -> Binding<String> {
        Binding(
            get: { document.entry(id)?.value ?? "" },
            set: { document.update(id, value: $0) }
        )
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
