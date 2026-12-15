//
//  Clipboard.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 13/12/26.
//

import AppKit

enum Clipboard {
    static func copy (_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
    
    static let secretLifetime: Duration = .seconds(60)
    
    private static var secretChangeCount: Int?
    private static var clearTask: Task<Void, Never>?
    
    static func copySecret (_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        
        let changeCount = pasteboard.changeCount
        secretChangeCount = changeCount
        clearTask?.cancel()
        clearTask = Task {
            try? await Task.sleep(for: secretLifetime)
            guard !Task.isCancelled else { return }
            clearSecretIfUnchanged()
        }
    }
    
    static func clearSecretIfUnchanged () {
        clearTask?.cancel()
        clearTask = nil
        guard let secretChangeCount else { return }
        self.secretChangeCount = nil
        let pasteboard = NSPasteboard.general
        if pasteboard.changeCount == secretChangeCount {
            pasteboard.clearContents()
        }
    }
}

extension Server {
    var sshCommand: String {
        port == 22 ? "ssh \(username)@\(host)" : "ssh -p \(port) \(username)@\(host)"
    }
}

extension Repo {
    var webURL: URL? {
        URL(string: "https://" + Repo.normalizedRemote(remoteURL))
    }
}
