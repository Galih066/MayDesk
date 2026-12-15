//
//  CodeBox.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 16/12/26.
//

import SwiftUI

struct CodeBox: View {
    @Binding var character: String
    var autofocus = false
    var isSecure = false
    
    @FocusState private var isFocused: Bool
    
    private var text: Binding<String> {
        Binding(
            get: { character },
            set: { character = CodeBox.singleCharacter(from: $0, replacing: character) }
        )
    }
    
    var body: some View {
        field
            .textFieldStyle(.plain)
            .font(.title.monospaced().weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(width: 44, height: 52)
            .background(.fill.quaternary, in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isFocused ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: isFocused ? 2 : 1)
            }
            .focused($isFocused)
            .animation(.easeOut(duration: 0.12), value: isFocused)
            .onAppear {
                if autofocus {
                    isFocused = true
                }
            }
    }
    
    @ViewBuilder
    private var field: some View {
        if isSecure {
            SecureField("", text: text)
        } else {
            TextField("", text: text)
        }
    }
    
    static func singleCharacter (from newValue: String, replacing oldValue: String) -> String {
        var typed = newValue.filter { !$0.isWhitespace && !$0.isNewline }
        if typed.count > 1, let old = oldValue.first, let index = typed.firstIndex(of: old) {
            typed.remove(at: index)
        }
        return typed.last.map(String.init) ?? ""
    }
}

#Preview {
    @Previewable @State var character = ""
    
    VStack(spacing: 12) {
        CodeBox(character: $character)
        Text(character.isEmpty ? "Empty" : "Value: \(character)")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
    .padding(40)
}
