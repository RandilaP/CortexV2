//
//  NeuralGraphView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// An interactive Node Network ("Neural Graph") showing how everything in Cortex connects:
/// - **Cortex Core** (center mascot node)
/// - **Tracks** (inner ring nodes connected to Cortex Core)
/// - **Tasks** (outer ring nodes connected to their parent Track)
/// - **Today's Schedule Blocks** (linked to their assigned Task)
///
/// **GPU Optimization**: Nodes use lightweight vector fills/strokes instead of per-node real-time
/// `.glassEffect()` backdrop blur shaders, keeping panning and dragging at near-zero GPU usage.
struct NeuralGraphView: View {
    @Bindable var viewModel: CortexViewModel
    
    /// Stores user drag offsets per node ID so you can drag nodes around the net!
    @State private var dragOffsets: [String: CGSize] = [:]
    @State private var activeDragBeforeStart: [String: CGSize] = [:]
    @State private var selectedNodeInfo: SelectedNodeInfo? = nil
    
    struct SelectedNodeInfo: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let kindLabel: String
        let color: Color
        var task: TodoTask? = nil
        var track: Track? = nil
    }
    
    private struct GraphNode: Identifiable {
        enum Kind {
            case core
            case track(Track)
            case task(TodoTask)
            case block(ScheduleBlock)
        }
        let id: String
        let title: String
        let subtitle: String
        let color: Color
        let basePosition: CGPoint
        let radius: CGFloat
        let kind: Kind
    }
    
    private struct GraphEdge: Identifiable {
        let id: String
        let fromId: String
        let toId: String
        let color: Color
        let isDashed: Bool
    }
    
    var body: some View {
        VStack(spacing: 0) {
            // Top Header Bar
            HStack {
                Label("Cortex Neural Network", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.headline)
                
                Text("Drag any node to rearrange • Click a node to inspect or complete")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.leading, 8)
                
                Spacer()
                
                // Legend Pills
                HStack(spacing: 12) {
                    legendDot(label: "Active Track", color: .green)
                    legendDot(label: "Paused Track", color: .orange)
                    legendDot(label: "Pending Task", color: .cyan)
                    legendDot(label: "Hard Deadline", color: .red)
                    legendDot(label: "Scheduled Block", color: .purple)
                }
                
                if !dragOffsets.isEmpty {
                    Button("Reset Layout") {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
                            dragOffsets.removeAll()
                            activeDragBeforeStart.removeAll()
                        }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .padding(.leading, 8)
                }
            }
            .padding(16)
            
            Divider().overlay(Color.white.opacity(0.12))
            
            // Interactive Node Canvas
            GeometryReader { geo in
                let graph = buildGraph(in: geo.size)
                let nodePositions = Dictionary(
                    uniqueKeysWithValues: graph.nodes.map { node in
                        (node.id, finalPosition(for: node))
                    }
                )
                
                ZStack {
                    // 1. Connection Edges (Single Canvas pass for all lines)
                    Canvas { context, _ in
                        for edge in graph.edges {
                            guard let p1 = nodePositions[edge.fromId],
                                  let p2 = nodePositions[edge.toId] else { continue }
                            
                            var path = Path()
                            path.move(to: p1)
                            path.addLine(to: p2)
                            
                            let strokeStyle = StrokeStyle(
                                lineWidth: 2.0,
                                lineCap: .round,
                                dash: edge.isDashed ? [6, 5] : []
                            )
                            context.stroke(path, with: .color(edge.color.opacity(0.55)), style: strokeStyle)
                        }
                    }
                    
                    // 2. Interactive Draggable Nodes (Lightweight vector shapes, no per-node backdrop blur shaders)
                    ForEach(graph.nodes) { node in
                        let pos = nodePositions[node.id] ?? node.basePosition
                        
                        nodeView(for: node)
                            .position(pos)
                            .gesture(
                                DragGesture()
                                    .onChanged { value in
                                        let initial = activeDragBeforeStart[node.id] ?? dragOffsets[node.id] ?? .zero
                                        if activeDragBeforeStart[node.id] == nil {
                                            activeDragBeforeStart[node.id] = initial
                                        }
                                        dragOffsets[node.id] = CGSize(
                                            width: initial.width + value.translation.width,
                                            height: initial.height + value.translation.height
                                        )
                                    }
                                    .onEnded { _ in
                                        activeDragBeforeStart[node.id] = dragOffsets[node.id]
                                    }
                            )
                            .onTapGesture {
                                selectNode(node)
                            }
                    }
                    
                    // 3. Floating Inspector Card when a Node is Clicked
                    if let info = selectedNodeInfo {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Circle()
                                    .fill(info.color)
                                    .frame(width: 10, height: 10)
                                Text(info.kindLabel.uppercased())
                                    .font(.caption2.bold())
                                    .foregroundStyle(info.color)
                                Spacer()
                                Button {
                                    selectedNodeInfo = nil
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.white.opacity(0.7))
                                }
                                .buttonStyle(.plain)
                            }
                            
                            Text(info.title)
                                .font(.headline)
                            Text(info.subtitle)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                            
                            if let task = info.task {
                                HStack(spacing: 8) {
                                    Button("Complete Task") {
                                        viewModel.completeTask(task)
                                        selectedNodeInfo = nil
                                    }
                                    .buttonStyle(.glassProminent)
                                    .tint(.green)
                                    .controlSize(.small)
                                    
                                    Button("Delete", role: .destructive) {
                                        viewModel.deleteTask(task)
                                        selectedNodeInfo = nil
                                    }
                                    .buttonStyle(.glass)
                                    .controlSize(.small)
                                }
                            } else if let track = info.track {
                                HStack(spacing: 8) {
                                    if track.status == .active {
                                        Button("Pause Track") {
                                            viewModel.pauseTrack(track)
                                            selectedNodeInfo = nil
                                        }
                                        .buttonStyle(.glass)
                                        .controlSize(.small)
                                    } else {
                                        Button("Activate Track") {
                                            viewModel.activateTrack(track, maxLimit: 2)
                                            selectedNodeInfo = nil
                                        }
                                        .buttonStyle(.glassProminent)
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(width: 260)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.black.opacity(0.82))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(info.color.opacity(0.55), lineWidth: 1.5)
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(20)
                    }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.black.opacity(0.32))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }
    
    // MARK: - Lightweight Node Visual Builder
    
    @ViewBuilder
    private func nodeView(for node: GraphNode) -> some View {
        switch node.kind {
        case .core:
            VStack(spacing: 6) {
                MascotOrbView(
                    color: viewModel.dailyMode == .survival ? .red : .cyan,
                    size: 58,
                    isThinking: viewModel.isSending,
                    showThoughtBadge: true,
                    animated: false
                )
                Text("Cortex Core")
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.65)))
                    .overlay(Capsule().stroke(Color.cyan.opacity(0.5), lineWidth: 1))
            }
            
        case .track(let track):
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(node.color.opacity(0.22))
                        .frame(width: 44, height: 44)
                        .overlay(
                            Circle().stroke(node.color, lineWidth: 2)
                        )
                    Image(systemName: "folder.fill")
                        .font(.title3)
                        .foregroundStyle(node.color)
                }
                Text(track.name)
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                Text("P\(track.priority) • \(track.status.rawValue)")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(node.color.opacity(0.55), lineWidth: 1)
            )
            
        case .task(let task):
            HStack(spacing: 7) {
                Image(systemName: task.isHardDeadline ? "exclamationmark.triangle.fill" : "circle.inset.filled")
                    .font(.caption)
                    .foregroundStyle(node.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("\(task.estimatedMinutes)m")
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(Color.black.opacity(0.68))
            )
            .overlay(
                Capsule()
                    .stroke(node.color.opacity(0.55), lineWidth: 1)
            )
            
        case .block(let block):
            HStack(spacing: 5) {
                Image(systemName: "clock.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.purple)
                Text(CortexViewModel.formatTimeRange(start: block.startMinutes, end: block.endMinutes))
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(Color.purple.opacity(0.28))
            )
            .overlay(
                Capsule()
                    .stroke(Color.purple.opacity(0.65), lineWidth: 1)
            )
        }
    }
    
    // MARK: - Radial Graph Layout Math
    
    private func buildGraph(in size: CGSize) -> (nodes: [GraphNode], edges: [GraphEdge]) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let minDim = min(size.width, size.height)
        let trackRadius = max(minDim * 0.24, 110)
        let taskRadius = max(minDim * 0.41, 195)
        
        var nodes: [GraphNode] = []
        var edges: [GraphEdge] = []
        
        // 1. Center Cortex Core Node
        let coreId = "core"
        nodes.append(
            GraphNode(
                id: coreId,
                title: "Cortex Traffic Controller",
                subtitle: "Mode: \(viewModel.dailyMode.rawValue.capitalized) • \(viewModel.totalFreeMinutesToday)m free today",
                color: .cyan,
                basePosition: center,
                radius: 36,
                kind: .core
            )
        )
        
        // 2. Track Nodes (Inner Ring around Cortex Core)
        let allTracks = viewModel.activeTracks + viewModel.pausedTracks
        let trackCount = max(allTracks.count, 1)
        
        for (tIndex, track) in allTracks.enumerated() {
            let angle = (2 * Double.pi * Double(tIndex) / Double(trackCount)) - (Double.pi / 2)
            let tx = center.x + CGFloat(cos(angle)) * trackRadius
            let ty = center.y + CGFloat(sin(angle)) * trackRadius
            let trackNodeId = "track_\(track.id.uuidString)"
            let trackColor: Color = (track.status == .active) ? .green : .orange
            
            nodes.append(
                GraphNode(
                    id: trackNodeId,
                    title: track.name,
                    subtitle: "Priority \(track.priority) • Status: \(track.status.rawValue)",
                    color: trackColor,
                    basePosition: CGPoint(x: tx, y: ty),
                    radius: 28,
                    kind: .track(track)
                )
            )
            
            edges.append(
                GraphEdge(
                    id: "edge_core_\(track.id.uuidString)",
                    fromId: coreId,
                    toId: trackNodeId,
                    color: trackColor,
                    isDashed: track.status != .active
                )
            )
            
            // 3. Task Nodes belonging to this Track (Fanned out in an arc on the Outer Ring)
            let trackTasks = viewModel.orderedPendingTasks.filter { $0.trackId == track.id }
            let spreadAngle = Double.pi / Double(max(trackCount, 2))
            
            for (kIndex, task) in trackTasks.enumerated() {
                let offsetFraction: Double
                if trackTasks.count == 1 {
                    offsetFraction = 0
                } else {
                    offsetFraction = (Double(kIndex) / Double(trackTasks.count - 1)) - 0.5
                }
                let taskAngle = angle + (offsetFraction * spreadAngle)
                let kx = center.x + CGFloat(cos(taskAngle)) * taskRadius
                let ky = center.y + CGFloat(sin(taskAngle)) * taskRadius
                let taskNodeId = "task_\(task.id.uuidString)"
                let taskColor: Color = task.isHardDeadline ? .red : .cyan
                
                nodes.append(
                    GraphNode(
                        id: taskNodeId,
                        title: task.title,
                        subtitle: "\(task.estimatedMinutes) mins • Track: \(track.name)",
                        color: taskColor,
                        basePosition: CGPoint(x: kx, y: ky),
                        radius: 22,
                        kind: .task(task)
                    )
                )
                
                edges.append(
                    GraphEdge(
                        id: "edge_track_task_\(task.id.uuidString)",
                        fromId: trackNodeId,
                        toId: taskNodeId,
                        color: taskColor,
                        isDashed: false
                    )
                )
                
                // 4. Schedule Block Nodes linked to this Task
                let linkedBlocks = viewModel.todaysBlocks.filter { $0.taskId == task.id && $0.status == .scheduled }
                for (bIndex, block) in linkedBlocks.enumerated() {
                    let blockRadius = taskRadius + 62
                    let blockAngle = taskAngle + (Double(bIndex) * 0.15)
                    let bx = center.x + CGFloat(cos(blockAngle)) * blockRadius
                    let by = center.y + CGFloat(sin(blockAngle)) * blockRadius
                    let blockNodeId = "block_\(block.id.uuidString)"
                    
                    nodes.append(
                        GraphNode(
                            id: blockNodeId,
                            title: "Scheduled: \(task.title)",
                            subtitle: CortexViewModel.formatTimeRange(start: block.startMinutes, end: block.endMinutes),
                            color: .purple,
                            basePosition: CGPoint(x: bx, y: by),
                            radius: 18,
                            kind: .block(block)
                        )
                    )
                    
                    edges.append(
                        GraphEdge(
                            id: "edge_task_block_\(block.id.uuidString)",
                            fromId: taskNodeId,
                            toId: blockNodeId,
                            color: .purple,
                            isDashed: true
                        )
                    )
                }
            }
        }
        
        return (nodes, edges)
    }
    
    private func finalPosition(for node: GraphNode) -> CGPoint {
        let offset = dragOffsets[node.id] ?? .zero
        return CGPoint(
            x: node.basePosition.x + offset.width,
            y: node.basePosition.y + offset.height
        )
    }
    
    private func selectNode(_ node: GraphNode) {
        switch node.kind {
        case .core:
            selectedNodeInfo = SelectedNodeInfo(
                id: node.id,
                title: node.title,
                subtitle: node.subtitle,
                kindLabel: "System Core",
                color: node.color
            )
        case .track(let track):
            selectedNodeInfo = SelectedNodeInfo(
                id: node.id,
                title: node.title,
                subtitle: node.subtitle,
                kindLabel: "Focus Track",
                color: node.color,
                track: track
            )
        case .task(let task):
            selectedNodeInfo = SelectedNodeInfo(
                id: node.id,
                title: node.title,
                subtitle: node.subtitle,
                kindLabel: task.isHardDeadline ? "Hard Deadline Task" : "Todo Task",
                color: node.color,
                task: task
            )
        case .block:
            selectedNodeInfo = SelectedNodeInfo(
                id: node.id,
                title: node.title,
                subtitle: node.subtitle,
                kindLabel: "Today's Time Block",
                color: node.color
            )
        }
    }
    
    private func legendDot(label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.75))
        }
    }
}
