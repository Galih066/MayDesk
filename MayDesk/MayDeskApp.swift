//
//  MayDeskApp.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 09/12/26.
//

import SwiftUI
import SwiftData

@main
struct MayDeskApp: App {
    @NSApplicationDelegateAdaptor(MayDeskAppDelegate.self) private var appDelegate
    
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: [Server.self, Deployment.self, Repo.self])
        .defaultWindowPlacement { content, context in
            let defaultScreenNumb = 0.9
            let screen = context.defaultDisplay.visibleRect
            let size = CGSize(width: screen.width * defaultScreenNumb, height: screen.height * defaultScreenNumb)
            
            return WindowPlacement(.center, size: size)
        }
        .commands {
            CommandGroup(replacing: .help) {
                KeyboardShortcutsCommand()
            }
        }
        
        Window("Keyboard Shortcuts", id: "keyboard-shortcuts") {
            KeyboardShortcutsView()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        
        Settings {
            SettingsView()
        }
    }
}
