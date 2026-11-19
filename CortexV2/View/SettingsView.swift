//
//  SettingsView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// The native macOS Settings window (opened via `CortexV2 > Settings...` or `Cmd + ,`).
struct SettingsView: View {
    /// `@AppStorage` automatically saves and loads values from macOS UserDefaults.
    @AppStorage("gemini_api_key") private var apiKey: String = ""
    @AppStorage("max_active_tracks") private var maxActiveTracks: Int = 2
    @AppStorage("wake_minutes") private var wakeMinutes: Int = 420   // 07:00
    @AppStorage("sleep_minutes") private var sleepMinutes: Int = 1380 // 23:00
    
    /// Hybrid Token & Latency Optimization toggles
    @AppStorage("use_on_device_frontline") private var useOnDeviceFrontline: Bool = true
    @AppStorage("single_trip_tool_execution") private var singleTripToolExecution: Bool = true
    
    /// Toggles whether the API key is shown as dots (SecureField) or plain text (TextField).
    @State private var showKey: Bool = false
    
    var body: some View {
        Form {
            // 1. Gemini API Key Section
            Section("AI Assistant") {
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
            
            // 2. Hybrid Frontline & Token Optimization Section
            Section("Token & Latency Optimizations") {
                Toggle(isOn: $useOnDeviceFrontline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("On-Device Apple FoundationModel Frontline")
                            .font(.subheadline.weight(.medium))
                        Text("Handles status checks, general chat, and single actions locally for 0 Gemini tokens.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                
                Toggle(isOn: $singleTripToolExecution) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Single-Trip Gemini Tool Execution")
                            .font(.subheadline.weight(.medium))
                        Text("Skips the 2nd Gemini network roundtrip when tools succeed cleanly (saves ~50% tokens & latency).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            
            // 3. Guardrails & Waking Hours Section
            Section("Engine Guardrails & Schedule") {
                Stepper(value: $maxActiveTracks, in: 1...5) {
                    HStack {
                        Text("Max Active Tracks")
                        Spacer()
                        Text("\(maxActiveTracks)")
                            .font(.headline.monospacedDigit())
                    }
                }
                
                Picker("Day Starts (Wake Time)", selection: $wakeMinutes) {
                    ForEach(5...11, id: \.self) { hour in
                        Text(String(format: "%02d:00", hour)).tag(hour * 60)
                    }
                }
                
                Picker("Day Ends (Sleep Time)", selection: $sleepMinutes) {
                    ForEach(19...23, id: \.self) { hour in
                        Text(String(format: "%02d:00", hour)).tag(hour * 60)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 420)
    }
}
