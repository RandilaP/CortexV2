//
//  SettingsView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// The native macOS Settings window (opened via `CortexV2 > Settings...` or `Cmd + ,`).
struct SettingsView: View {
    /// `@AppStorage` automatically saves and loads this string from macOS UserDefaults.
    /// Any view using `@AppStorage("gemini_api_key")` will immediately update when this changes!
    @AppStorage("gemini_api_key") private var apiKey: String = ""
    
    /// Toggles whether the API key is shown as dots (SecureField) or plain text (TextField).
    @State private var showKey: Bool = false
    
    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Gemini API Key")
                        .font(.headline)
                    
                    HStack {
                        if showKey {
                            TextField("Paste your Google AI Studio API key...", text: $apiKey)
                                .textFieldStyle(.roundedBorder)
                        } else {
                            SecureField("Paste your Google AI Studio API key...", text: $apiKey)
                                .textFieldStyle(.roundedBorder)
                        }
                        
                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                        }
                        .help(showKey ? "Hide API Key" : "Show API Key")
                    }
                    
                    HStack {
                        if apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Label("No API key saved", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.caption)
                        } else {
                            Label("API key saved automatically", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.caption)
                        }
                        
                        Spacer()
                        
                        if !apiKey.isEmpty {
                            Button("Clear", role: .destructive) {
                                apiKey = ""
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 160)
    }
}
