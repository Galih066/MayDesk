//
//  CommandChipsField.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import SwiftUI

private struct CommandItem: Identifiable, Equatable {
    let id = UUID()
    var text: String
}

struct CommandChipsField: View {
    @Binding var commands: [String]
    var prompt = "Type a command and press Enter"
    
    @State private var items: [CommandItem] = []
    @State private var draft = ""
    @State private var editingID: CommandItem.ID?
    @FocusState private var isFieldFocused: Bool
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !items.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(items) { item in
                        CommandChip(
                            number: (items.firstIndex(of: item) ?? 0) + 1,
                            text: item.text,
                            isEditing: editingID == item.id,
                            onEdit: { startEditing(item) },
                            onRemove: { remove(item) }
                        )
                    }
                    .reorderable()
                }
                .reorderContainer(for: CommandItem.self) { difference in
                    move(difference)
                }
            }
            
            TextField(
                "Command",
                text: $draft,
                prompt: Text(editingID == nil ? prompt : "Edit command and press Enter")
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .font(.callout.monospaced())
            .focused($isFieldFocused)
            .onSubmit(commit)
            .onExitCommand(perform: cancelEditing)
        }
        .onAppear {
            items = commands.map { CommandItem(text: $0) }
        }
        .onChange(of: items) { _, newItems in
            commands = newItems.map(\.text)
        }
    }
    
    private func commit () {
        let lines = draft
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        
        if let editingID, let index = items.firstIndex(where: { $0.id == editingID }) {
            if lines.isEmpty {
                items.remove(at: index)
            } else {
                items[index].text = lines[0]
                items.insert(contentsOf: lines.dropFirst().map { CommandItem(text: $0) }, at: index + 1)
            }
        } else {
            items.append(contentsOf: lines.map { CommandItem(text: $0) })
        }
        
        draft = ""
        editingID = nil
        isFieldFocused = true
    }
    
    private func startEditing (_ item: CommandItem) {
        editingID = item.id
        draft = item.text
        isFieldFocused = true
    }
    
    private func cancelEditing () {
        editingID = nil
        draft = ""
    }
    
    private func remove (_ item: CommandItem) {
        if editingID == item.id {
            cancelEditing()
        }
        items.removeAll { $0.id == item.id }
    }
    
    private func move (_ difference: ReorderDifference<CommandItem.ID, ReorderableSingleCollectionIdentifier>) {
        let sources = Set(difference.sources)
        let moving = items.filter { sources.contains($0.id) }
        items.removeAll { sources.contains($0.id) }
        
        switch difference.destination.position {
        case .before(let id):
            let index = items.firstIndex { $0.id == id } ?? items.endIndex
            items.insert(contentsOf: moving, at: index)
        case .end:
            items.append(contentsOf: moving)
        }
    }
}

private struct CommandChip: View {
    let number: Int
    let text: String
    let isEditing: Bool
    let onEdit: () -> Void
    let onRemove: () -> Void
    
    var body: some View {
        HStack(spacing: 6) {
            Text("\(number)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
            Button("Remove", systemImage: "xmark.circle.fill", action: onRemove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .pointerStyle(.link)
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(isEditing ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.fill.tertiary), in: .capsule)
        .overlay {
            Capsule().strokeBorder(isEditing ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear))
        }
        .contentShape(.capsule)
        .onTapGesture(perform: onEdit)
        .help(text)
    }
}

#Preview {
    @Previewable @State var commands = ["npm ci", "npm run build", "php artisan migrate --force"]
    Form {
        CommandChipsField(commands: $commands)
    }
    .formStyle(.grouped)
    .frame(width: 440)
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    
    func sizeThatFits (proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = arrange(subviews: subviews, maxWidth: maxWidth)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: min(width, maxWidth), height: height)
    }
    
    func placeSubviews (in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews: subviews, maxWidth: bounds.width) {
            var x = bounds.minX
            for (index, size) in zip(row.indices, row.sizes) {
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
    
    private struct Row {
        var indices: [Int] = []
        var sizes: [CGSize] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }
    
    private func arrange (subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            size.width = min(size.width, maxWidth)
            
            let current = rows[rows.count - 1]
            if !current.indices.isEmpty, current.width + spacing + size.width > maxWidth {
                rows.append(Row())
            }
            
            let last = rows.count - 1
            rows[last].width += (rows[last].indices.isEmpty ? 0 : spacing) + size.width
            rows[last].height = max(rows[last].height, size.height)
            rows[last].indices.append(index)
            rows[last].sizes.append(size)
        }
        return rows
    }
}
