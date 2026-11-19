//
//  CortexV2App.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

@main
struct CortexV2App: App {
    /// Single shared ViewModel for both the Main Dashboard Window and the MenuBar Extra.
    @State private var viewModel = CortexViewModel()
    
    var body: some Scene {
        // 1. Main Command Center Dashboard Window
        WindowGroup("Cortex Dashboard") {
            ContentView(viewModel: viewModel)
        }
        
        // 2. Always-available macOS MenuBar Chat
        MenuBarExtra {
            MenuBarChatView(viewModel: viewModel)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: viewModel.dailyMode == .survival ? "flame.fill" : "brain.head.profile")
                Text(viewModel.activeStatusSummary)
            }
        }
        .menuBarExtraStyle(.window)
        
        // 3. Native macOS Settings Window (Cmd + ,)
        Settings {
            SettingsView()
        }
    }
}
