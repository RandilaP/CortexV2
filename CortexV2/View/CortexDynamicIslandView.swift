//
//  CortexDynamicIslandView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// Ultra-lightweight 3D sphere mascot with two pill eyes (matching the reference screenshot).
/// - **GPU Optimization**:
///   - By default (`animated: false`), it renders as a pure static vector view with **zero continuous animations** (0% idle GPU usage).
///   - When `animated: true`, it uses discrete, short blink/glance transitions every few seconds instead of a 120fps `.repeatForever` floating loop, and omits expensive offscreen `.blur()` passes.
struct MascotOrbView: View {
    var color: Color = .cyan
    var size: CGFloat = 54
    var isThinking: Bool = false
    var showThoughtBadge: Bool = false
    /// Set `true` only on the single main hero mascot so mini icons don't spin up GPU animations.
    var animated: Bool = false
    
    @State private var lookOffset: CGSize = .zero
    @State private var isBlinking: Bool = false
    
    var body: some View {
        ZStack(alignment: .topLeading) {
            // Soft outer aura using a zero-cost RadialGradient instead of an offscreen GPU .blur() pass
            Circle()
                .fill(
                    RadialGradient(
                        colors: [color.opacity(0.32), color.opacity(0.0)],
                        center: .center,
                        startRadius: size * 0.35,
                        endRadius: size * 0.68
                    )
                )
                .frame(width: size * 1.32, height: size * 1.32)
            
            // 3D Sphere Body
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white,
                                color.opacity(0.45),
                                color.opacity(0.85)
                            ],
                            center: UnitPoint(x: 0.35, y: 0.28),
                            startRadius: size * 0.04,
                            endRadius: size * 0.65
                        )
                    )
                    .frame(width: size, height: size)
                
                // Two Pill Eyes
                HStack(spacing: size * 0.14) {
                    Capsule()
                        .fill(Color.black.opacity(0.86))
                        .frame(
                            width: size * 0.13,
                            height: isBlinking ? size * 0.04 : size * 0.26
                        )
                    Capsule()
                        .fill(Color.black.opacity(0.86))
                        .frame(
                            width: size * 0.13,
                            height: isBlinking ? size * 0.04 : size * 0.26
                        )
                }
                .offset(lookOffset)
                .rotationEffect(.degrees(Double(lookOffset.width) * 1.2))
            }
            
            // Little Status / Thought Bubble Badge on top-left (like the blue "..." badge in reference image)
            if showThoughtBadge || isThinking {
                ZStack {
                    Circle()
                        .fill(isThinking ? Color.blue : Color.green)
                        .frame(width: size * 0.36, height: size * 0.36)
                    
                    if isThinking {
                        HStack(spacing: 2) {
                            ForEach(0..<3, id: \.self) { _ in
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: size * 0.06, height: size * 0.06)
                            }
                        }
                    } else {
                        Circle()
                            .fill(Color.white)
                            .frame(width: size * 0.12, height: size * 0.12)
                    }
                }
                .offset(x: -size * 0.04, y: size * 0.02)
            }
        }
        // Rasterize into a single flat bitmap so any parent container doesn't re-shade gradients
        .drawingGroup()
        .task(id: animated) {
            guard animated else { return }
            // Discrete low-power blink/glance every 4–7 seconds (0% GPU while sleeping between blinks)
            while !Task.isCancelled {
                let waitNs = UInt64.random(in: 4_000_000_000...7_000_000_000)
                try? await Task.sleep(nanoseconds: waitNs)
                
                // Quick glance
                let maxRange = size * 0.10
                let nextX = CGFloat.random(in: -maxRange...maxRange)
                let nextY = CGFloat.random(in: (-maxRange * 0.5)...(maxRange * 0.5))
                withAnimation(.easeOut(duration: 0.2)) {
                    lookOffset = CGSize(width: nextX, height: nextY)
                }
                
                // Quick blink
                withAnimation(.linear(duration: 0.07)) {
                    isBlinking = true
                }
                try? await Task.sleep(nanoseconds: 90_000_000)
                withAnimation(.linear(duration: 0.08)) {
                    isBlinking = false
                }
            }
        }
    }
}

/// The Dynamic Island bar at the top of the dashboard (matching the dark pill with the animated mascot,
/// 3-step activity queue, and mini agent/track status pills on the right).
struct CortexDynamicIslandView: View {
    @Bindable var viewModel: CortexViewModel
    let onAddTrack: () -> Void
    let onAddTask: () -> Void
    let onScheduleBlock: () -> Void
    
    private var mascotColor: Color {
        if viewModel.isSending { return .cyan }
        if viewModel.dailyMode == .survival { return .red }
        if viewModel.currentActiveTimetableEntry != nil { return .green }
        return .cyan
    }
    
    var body: some View {
        HStack(spacing: 14) {
            // Left Capsule: Animated Mascot + 3-Line Queue (Past / Current / Next)
            HStack(spacing: 16) {
                MascotOrbView(
                    color: mascotColor,
                    size: 56,
                    isThinking: viewModel.isSending,
                    showThoughtBadge: true,
                    animated: true // Only the single hero mascot blinks occasionally
                )
                
                VStack(alignment: .leading, spacing: 5) {
                    // Line 1: Dimmed context / previous state
                    HStack(spacing: 6) {
                        Image(systemName: "clock")
                            .font(.caption2)
                        Text(topContextLine)
                            .font(.caption)
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white.opacity(0.45))
                    
                    // Line 2: Bright Highlighted Current Action (like "> Prep workspace" in reference image)
                    HStack(spacing: 7) {
                        Image(systemName: "terminal.fill")
                            .font(.subheadline)
                            .foregroundStyle(mascotColor)
                        Text(centerPrimaryLine)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    
                    // Line 3: Dimmed next upcoming step
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.caption2)
                        Text(bottomNextLine)
                            .font(.caption)
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white.opacity(0.45))
                }
                
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.black.opacity(0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
            
            // Right Capsule: 2x2 Mini Mascot Status & Action Pills (static icons = zero GPU animation cost)
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                spacing: 8
            ) {
                miniMascotPill(
                    title: "+ New Task",
                    color: .cyan,
                    action: onAddTask
                )
                miniMascotPill(
                    title: "+ Time Block",
                    color: .orange,
                    action: onScheduleBlock
                )
                miniMascotPill(
                    title: "+ New Track",
                    color: .purple,
                    action: onAddTrack
                )
                miniMascotPill(
                    title: viewModel.dailyMode == .survival ? "Exit Survival" : "Survival Mode",
                    color: viewModel.dailyMode == .survival ? .red : .green,
                    action: { viewModel.toggleDailyMode() }
                )
            }
            .padding(12)
            .frame(width: 320)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.black.opacity(0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
        }
    }
    
    // MARK: - Dynamic Island Text Lines
    
    private var topContextLine: String {
        if viewModel.isSending {
            return "Sending request to Gemini..."
        }
        if viewModel.dailyMode == .survival {
            return "Survival Mode • Noise hidden"
        }
        return "\(viewModel.activeTracks.count) active track(s) • \(viewModel.totalFreeMinutesToday / 60)h \(viewModel.totalFreeMinutesToday % 60)m free"
    }
    
    private var centerPrimaryLine: String {
        if viewModel.isSending {
            return "Cortex is thinking..."
        }
        if let activeEntry = viewModel.currentActiveTimetableEntry {
            return activeEntry.title
        }
        if viewModel.dailyMode == .survival, let survivalTask = viewModel.survivalTask {
            return survivalTask.title
        }
        return "Free Time Window"
    }
    
    private var bottomNextLine: String {
        if let next = viewModel.nextUpcomingTimetableEntry {
            return "Next at \(CortexViewModel.formatMinutes(next.startMinutes)): \(next.title)"
        }
        if let topTask = viewModel.orderedPendingTasks.first {
            return "Up next in queue: \(topTask.title)"
        }
        return "Queue clear for today"
    }
    
    // MARK: - Mini Mascot Pill Button (Right Side of Dynamic Island)
    
    private func miniMascotPill(
        title: String,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                // Static mini mascot icon (animated: false -> zero idle GPU usage)
                MascotOrbView(
                    color: color,
                    size: 20,
                    isThinking: false,
                    showThoughtBadge: false,
                    animated: false
                )
                
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(color.opacity(0.18))
            )
            .overlay(
                Capsule()
                    .stroke(color.opacity(0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
