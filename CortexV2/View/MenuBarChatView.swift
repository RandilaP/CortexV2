//
//  MenuBarChatView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// A compact chat popover styled with native macOS materials and controls.
struct MenuBarChatView: View {
    @Bindable var viewModel: CortexViewModel
    @AppStorage("gemini_api_key") private var apiKey: String = ""
    
    var body: some View {
        VStack(spacing: 10) {
                // 1. Top Header + Little "Active Now" Status Pill
                VStack(spacing: 8) {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .foregroundStyle(.tint)
                            Text("Chat")
                                .font(.headline)
                        }
                        
                        Spacer()
                        
                        Button {
                            viewModel.resetChat()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.caption)
                                .foregroundStyle(.secondary)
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
                                            .foregroundStyle(.primary)
                                            .textSelection(.enabled)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .fill(message.isUser ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                                            )
                                        if !message.isUser { Spacer() }
                                    }
                                }
                                .id(message.id)
                            }
                            
                            if viewModel.isSending {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Sending…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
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
                                .foregroundStyle(.secondary)
                            Text("No Gemini key (Local Frontline active)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            SettingsLink {
                                Text("Settings (⌘,)")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.plain)
                            .controlSize(.mini)
                        }
                        .padding(.horizontal, 4)
                    }
                    
                    HStack(spacing: 8) {
                        TextField("Message Cortex...", text: $viewModel.inputText)
                            .textFieldStyle(.roundedBorder)
                            .font(.subheadline)
                            .onSubmit {
                                viewModel.sendMessage()
                            }
                            .disabled(viewModel.isSending)
                        
                        Button {
                            viewModel.sendMessage()
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.tint)
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.inputText.trimmingCharacters(in: .whitespaces).isEmpty || viewModel.isSending)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
        }
        .frame(width: 360, height: 460)
        .onAppear {
            viewModel.refreshDashboard()
        }
    }
    
    // MARK: - Compact "What's Active" Status Pill
    
    private var activeStatusPill: some View {
        let isScheduledActive = (viewModel.currentActiveTimetableEntry != nil)
        let dotColor: Color = isScheduledActive ? .green : (viewModel.dailyMode == .survival ? .orange : .secondary)
        
        return HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            
            if let entry = viewModel.currentActiveTimetableEntry {
                Text("Active: \(entry.title)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text(CortexViewModel.formatTimeRange(start: entry.startMinutes, end: entry.endMinutes))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else if viewModel.dailyMode == .survival, let survivalTask = viewModel.survivalTask {
                Text("Survival: \(survivalTask.title)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text("\(survivalTask.estimatedMinutes)m")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("Now: Free Time")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if let next = viewModel.nextUpcomingTimetableEntry {
                    Text("Next \(CortexViewModel.formatMinutes(next.startMinutes)): \(next.title)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("\(viewModel.totalFreeMinutesToday / 60)h \(viewModel.totalFreeMinutesToday % 60)m free")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: .capsule)
    }
}
