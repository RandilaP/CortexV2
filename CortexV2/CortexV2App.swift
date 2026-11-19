//
//  CortexV2App.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

@main
struct CortexV2App: App {
    var body: some Scene {
        // 1. Main Application Window
        WindowGroup {
            ContentView()
        }
        
        // 2. Native macOS Settings Window (automatically wired to Cmd + , in the menu bar)
        Settings {
            SettingsView()
        }
    }
}
