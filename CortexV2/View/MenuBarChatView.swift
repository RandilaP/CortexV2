//
//  MenuBarChatView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// A clean, chat-only macOS MenuBar popover in Apple's Liquid Glass style.
/// Features a compact "Active Now" status pill at the top and a full chat interface underneath.
struct MenuBarChatView: View {
    @Bindable var viewModel: CortexViewModel
    @AppStorage("gemini_api_key") private var apiKey: String = ""
    
    var body: some View {
        ZStack {
            // Deep Cobalt/Sapphire Liquid Glass Backdrop
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.14, blue: 0.48),
                    Color(red: 0.02, green: 0.22, blue: 0.62),
                    Color(red: 0.02, green: 0.10, blue: 0.34)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            
            VStack(spacing: 10) {
                // 1. Top Header + Little "Active Now" Status Pill
                VStack(spacing: 8) {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: "brain.head.profile")
                                .foregroundStyle(.cyan)
                            Text("Cortex Chat")
                                .font(.headline)
                                .foregroundStyle(.white)
                        }
                        
                        Spacer()
                        
                        Button {
                            viewModel.resetChat()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        .buttonStyle(.plain)
                        .help("Reset Chat")
                    }
                    
                    // Little Tab / Pill showing what's active right now (or Free Time)
                    activeStatusPill
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                
                // 2. Scrollable Chat Messages Area
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(viewModel.messages) { message in
                                VStack(alignment: message.isUser ? .trailing : .leading, spacing: 3) {
                                    HStack {
                                        if message.isUser { Spacer() }
                                        Text(message.text)
                                            .font(.callout)
                                            .foregroundStyle(.white)
                                            .textSelection(.enabled)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .fill(message.isUser ? Color.blue.opacity(0.55) : Color.white.opacity(0.10))
                                            )
                                        if !message.isUser { Spacer() }
                                    }
                                    
                                    if let tel = message.telemetry {
                                        let isZeroTokenLocal = (tel.totalTokens == 0)
                                        Text("\(tel.modelUsed) • \(tel.totalTokens) Gemini tok • \(tel.latencyMs)ms")
                                            .font(.system(size: 9).monospacedDigit())
                                            .foregroundStyle(isZeroTokenLocal ? .green.opacity(0.85) : .white.opacity(0.55))
                                            .padding(.horizontal, 4)
                                    }
                                }
                                .id(message.id)
                            }
                            
                            if viewModel.isSending {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Cortex is thinking...")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.75))
                                }
                                .padding(.horizontal, 6)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                    }
                    .onChange(of: viewModel.messages.count) {
                        if let last = viewModel.messages.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                
                // 3. Bottom Chat Input Bar
                VStack(spacing: 6) {
                    if apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        HStack {
                            Image(systemName: "key.fill")
                                .foregroundStyle(.orange)
                            Text("No Gemini key (Local Frontline active)")
                                .font(.caption)
                                .foregroundStyle(.white)
                            Spacer()
                            SettingsLink {
                                Text("Settings (⌘,)")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.glass)
                            .controlSize(.mini)
                        }
                        .padding(.horizontal, 4)
                    }
                    
                    HStack(spacing: 8) {
                        TextField("Message Cortex...", text: $viewModel.inputText)
                            .textFieldStyle(.plain)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .onSubmit {
                                viewModel.sendMessage()
                            }
                            .disabled(viewModel.isSending)
                        
                        Button {
                            viewModel.sendMessage()
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.cyan)
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.inputText.trimmingCharacters(in: .whitespaces).isEmpty || viewModel.isSending)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassEffect(.clear, in: .capsule)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
        .preferredColorScheme(.dark)
        .frame(width: 360, height: 460)
        .onAppear {
            viewModel.refreshDashboard()
        }
    }
    
    // MARK: - Compact "What's Active" Status Pill
    
    private var activeStatusPill: some View {
        let isScheduledActive = (viewModel.currentActiveTimetableEntry != nil)
        let dotColor: Color = isScheduledActive ? .green : (viewModel.dailyMode == .survival ? .red : .cyan)
        
        return HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            
            if let entry = viewModel.currentActiveTimetableEntry {
                Text("Active: \(entry.title)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer()
                Text(CortexViewModel.formatTimeRange(start: entry.startMinutes, end: entry.endMinutes))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
            } else if viewModel.dailyMode == .survival, let survivalTask = viewModel.survivalTask {
                Text("Survival: \(survivalTask.title)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer()
                Text("\(survivalTask.estimatedMinutes)m")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
            } else {
                Text("Now: Free Time")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                if let next = viewModel.nextUpcomingTimetableEntry {
                    Text("Next \(CortexViewModel.formatMinutes(next.startMinutes)): \(next.title)")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                } else {
                    Text("\(viewModel.totalFreeMinutesToday / 60)h \(viewModel.totalFreeMinutesToday % 60)m free")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassEffect(.regular.tint(.blue.opacity(0.35)), in: .capsule)
    }
}
