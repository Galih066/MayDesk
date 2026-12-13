//
//  KeyboardShortcutsView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 13/12/26.
//

import SwiftUI

struct KeyboardShortcutsView: View {
    private struct Shortcut: Identifiable {
        let keys: String
        let action: String
        let note: String
        
        var id: String { keys + action }
    }
    
    private struct Group: Identifiable {
        let title: String
        let shortcuts: [Shortcut]
        
        var id: String { title }
    }
    
    private let groups = [
        Group(title: "Repository page", shortcuts: [
            Shortcut(keys: "⌘R", action: "Rescan all servers", note: "Deploy and Environment tabs")
        ]),
        Group(title: ".env editor", shortcuts: [
            Shortcut(keys: "⌘E", action: "Edit the open file", note: "When a file is open"),
            Shortcut(keys: "⌘S", action: "Save changes in MayDesk", note: "While editing. Not sent to the server yet"),
            Shortcut(keys: "Esc", action: "Cancel editing", note: "Undoes the changes made since Edit"),
            Shortcut(keys: "⇧⌘A", action: "Apply to Server…", note: "When there are saved changes")
        ]),
        Group(title: "Sheets and dialogs", shortcuts: [
            Shortcut(keys: "↩", action: "Confirm the highlighted button", note: "For example Preview or Apply"),
            Shortcut(keys: "Esc", action: "Cancel or close", note: "")
        ]),
        Group(title: "App", shortcuts: [
            Shortcut(keys: "⌘,", action: "Settings", note: "GitHub token"),
            Shortcut(keys: "⌘/", action: "Show this window", note: "")
        ])
    ]
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group.title)
                            .font(.headline)
                        
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                            ForEach(group.shortcuts) { shortcut in
                                GridRow {
                                    Text(shortcut.keys)
                                        .font(.body.monospaced().weight(.medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.quaternary, in: .rect(cornerRadius: 5))
                                        .gridColumnAlignment(.trailing)
                                        .frame(minWidth: 56, alignment: .trailing)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(shortcut.action)
                                        if !shortcut.note.isEmpty {
                                            Text(shortcut.note)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                
                Text("Tip: hover over a button to see its shortcut.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 420, height: 460)
    }
}

struct KeyboardShortcutsCommand: View {
    @Environment(\.openWindow) private var openWindow
    
    var body: some View {
        Button("Keyboard Shortcuts") {
            openWindow(id: "keyboard-shortcuts")
        }
        .keyboardShortcut("/", modifiers: .command)
    }
}

#Preview {
    KeyboardShortcutsView()
}
