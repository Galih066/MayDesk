//
//  ActivityTracker.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 13/12/26.
//

import AppKit
import Observation

@MainActor
@Observable
final class ActivityTracker {
    static let shared = ActivityTracker()
    
    private(set) var running: [UUID: String] = [:]
    
    var isBusy: Bool {
        !running.isEmpty
    }
    
    func begin (_ label: String) -> UUID {
        let id = UUID()
        running[id] = label
        return id
    }
    
    func end (_ id: UUID) {
        running[id] = nil
    }
    
    func run<T> (_ label: String, _ work: () async throws -> T) async rethrows -> T {
        let id = begin(label)
        defer { end(id) }
        return try await work()
    }
}

final class MayDeskAppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate (_ notification: Notification) {
        Clipboard.clearSecretIfUnchanged()
    }
    
    func applicationShouldTerminate (_ sender: NSApplication) -> NSApplication.TerminateReply {
        let labels = Array(Set(ActivityTracker.shared.running.values)).sorted()
        guard !labels.isEmpty else { return .terminateNow }
        
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = labels.count == 1 ? "\(labels[0]) is still running." : "\(labels.count) tasks are still running."
        alert.informativeText = (labels.count > 1 ? labels.map { "• \($0)" }.joined(separator: "\n") + "\n\n" : "")
            + "Quitting now stops it on this Mac, and the server can be left halfway, for example with a pull done but the app not restarted."
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: "Quit Anyway")
        alert.buttons.last?.hasDestructiveAction = true
        
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}
