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
    
    static func copySecret (_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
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
