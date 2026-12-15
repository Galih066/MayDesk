//
//  LockView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 16/12/26.
//

import SwiftUI

struct LockView: View {
    let onUnlock: () -> Void
    
    private static let pin = ")"
    
    @State private var character = ""
    @State private var attempts = 0
    @State private var isWrong = false
    
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            
            Text("MayDesk is locked")
                .font(.title2.weight(.semibold))
            
            Text("Enter your PIN to continue.")
                .foregroundStyle(.secondary)
            
            CodeBox(character: $character, autofocus: true, isSecure: true)
                .modifier(ShakeEffect(animatableData: CGFloat(attempts)))
                .padding(.top, 8)
            
            Text("Wrong PIN. Try again.")
                .font(.callout)
                .foregroundStyle(.red)
                .opacity(isWrong ? 1 : 0)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .onChange(of: character) { _, newValue in
            check(newValue)
        }
    }
    
    private func check (_ value: String) {
        guard !value.isEmpty else { return }
        
        if value == Self.pin {
            isWrong = false
            onUnlock()
        } else {
            isWrong = true
            withAnimation(.linear(duration: 0.35)) {
                attempts += 1
            }
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                character = ""
            }
        }
    }
}

private struct ShakeEffect: GeometryEffect {
    var animatableData: CGFloat
    
    func effectValue (size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(animatableData * .pi * 4), y: 0))
    }
}

#Preview {
    LockView(onUnlock: {})
        .frame(width: 600, height: 400)
}
