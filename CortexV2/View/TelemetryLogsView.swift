//
//  TelemetryLogsView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// Dedicated System Logs & Token Usage dashboard.
/// Shows cumulative Input, Output, Thought, and Total tokens alongside an expandable per-turn log inspector.
struct TelemetryLogsView: View {
    @Bindable var viewModel: CortexViewModel
    @State private var selectedLogId: UUID? = nil
    
    var body: some View {
        VStack(spacing: 0) {
            // 1. Top Cumulative Token Summary Bar
            HStack(spacing: 14) {
                tokenSummaryCard(
                    title: "Total Tokens",
                    value: "\(viewModel.totalTokensUsed)",
                    subtitle: "\(viewModel.interactionLogs.count) API turns",
                    icon: "cpu.fill",
                    color: .blue
                )
                tokenSummaryCard(
                    title: "Input (Prompt)",
                    value: "\(viewModel.totalInputTokensUsed)",
                    subtitle: "System + User + Tools",
                    icon: "arrow.up.doc.fill",
                    color: .indigo
                )
                tokenSummaryCard(
                    title: "Output (Reply)",
                    value: "\(viewModel.totalOutputTokensUsed)",
                    subtitle: "Generated tokens",
                    icon: "arrow.down.doc.fill",
                    color: .green
                )
                tokenSummaryCard(
                    title: "Thought Tokens",
                    value: "\(viewModel.totalThoughtTokensUsed)",
                    subtitle: "Internal reasoning",
                    icon: "brain",
                    color: .purple
                )
            }
            .padding(16)
            .background(Color(nsColor: .windowBackgroundColor))
            
            Divider()
            
            // 2. Log Feed Table / List
            if viewModel.interactionLogs.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "waveform.path.ecg.rectangle")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("No AI interactions logged yet.")
                        .font(.headline)
                    Text("Send a message in the Chat or MenuBar to record token counts, tool calls, and latency.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.interactionLogs) { log in
                            logRowCard(log)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("System Logs & Token Usage")
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button {
                    viewModel.refreshDashboard()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                
                if !viewModel.interactionLogs.isEmpty {
                    Button(role: .destructive) {
                        viewModel.clearLogs()
                    } label: {
                        Label("Clear Logs", systemImage: "trash")
                    }
                }
            }
        }
    }
    
    private func tokenSummaryCard(
        title: String,
        value: String,
        subtitle: String,
        icon: String,
        color: Color
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 40, height: 40)
                .background(color.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.title3.bold().monospacedDigit())
                Text(title)
                    .font(.caption.bold())
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
    
    private func logRowCard(_ log: AIInteractionLog) -> some View {
        let isExpanded = (selectedLogId == log.id)
        
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: log.isError ? "exclamationmark.octagon.fill" : "checkmark.circle.fill")
                    .foregroundStyle(log.isError ? .red : .green)
                
                Text(log.createdAt.formatted(date: .abbreviated, time: .standard))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                
                Text(log.model)
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15))
                    .clipShape(Capsule())
                
                if let tools = log.toolCallsSummary {
                    Label(tools, systemImage: "wrench.and.screwdriver.fill")
                        .font(.caption2.monospaced())
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.14))
                        .foregroundStyle(.blue)
                        .clipShape(Capsule())
                }
                
                Spacer()
                
                // Token Pills
                HStack(spacing: 6) {
                    Text("In: \(log.inputTokens)")
                    Text("•")
                    Text("Out: \(log.outputTokens)")
                    if log.thoughtTokens > 0 {
                        Text("•")
                        Text("Thought: \(log.thoughtTokens)")
                    }
                    Text("•")
                    Text("Total: \(log.totalTokens) tok")
                        .fontWeight(.bold)
                        .foregroundStyle(Color.accentColor)
                }
                .font(.caption.monospacedDigit())
                
                Text("\(log.latencyMs)ms")
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Capsule())
            }
            
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("User: \(log.userPrompt)")
                        .font(.subheadline.weight(.medium))
                    Text("Cortex: \(log.responseText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(isExpanded ? nil : 2)
                }
                Spacer()
                Button(isExpanded ? "Less" : "Details") {
                    selectedLogId = isExpanded ? nil : log.id
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            
            if isExpanded {
                Divider()
                HStack {
                    Text("Interaction ID: \(log.interactionId ?? "none")")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer()
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(log.isError ? Color.red.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
