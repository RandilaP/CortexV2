//
//  ContentView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// Top-level navigation destinations in the Liquid Glass sidebar.
enum NavigationSection: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case network = "Node Net"
    case tasks = "AI Chat"
    case analytics = "Analytics"
    case database = "Database"
    
    var id: String { rawValue }
    
    var icon: String {
        switch self {
        case .dashboard: return "rectangle.split.2x1"
        case .network: return "point.3.connected.trianglepath.dotted"
        case .tasks: return "sparkles.rectangle.stack"
        case .analytics: return "chart.line.uptrend.xyaxis"
        case .database: return "cylinder.split.1x2"
        }
    }
}

/// Active modal sheet for the working Dashboard quick-action buttons.
enum ActiveCreationSheet: String, Identifiable {
    case newTrack
    case newTask
    case newBlock
    
    var id: String { rawValue }
}

struct ContentView: View {
    @Bindable var viewModel: CortexViewModel
    
    /// Automatically stays in sync with SettingsView (`Cmd + ,`)
    @AppStorage("gemini_api_key") private var apiKey: String = ""
    @AppStorage("max_active_tracks") private var maxActiveTracks: Int = 2
    @AppStorage("wake_minutes") private var wakeMinutes: Int = 420
    @AppStorage("sleep_minutes") private var sleepMinutes: Int = 1380
    
    // Sidebar State
    @State private var selectedSection: NavigationSection = .dashboard
    @State private var selectedTrackId: UUID? = nil
    @State private var isSidebarCollapsed: Bool = false
    @State private var isTracksExpanded: Bool = true
    @State private var searchText: String = ""
    @State private var hoveredTrackId: UUID? = nil
    
    // Modal Sheet State for Working Action Buttons
    @State private var activeSheet: ActiveCreationSheet? = nil
    
    var body: some View {
        ZStack {
            // Deep Cobalt / Sapphire Liquid Background Canvas
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.14, blue: 0.48),
                    Color(red: 0.02, green: 0.24, blue: 0.68),
                    Color(red: 0.02, green: 0.10, blue: 0.34)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            
            // Main Horizontal Layout: Collapsible Liquid Glass Sidebar + Glass Detail Workspace
            HStack(spacing: 16) {
                liquidGlassSidebar
                    .frame(width: isSidebarCollapsed ? 74 : 262)
                    .animation(.spring(response: 0.35, dampingFraction: 0.82), value: isSidebarCollapsed)
                
                detailWorkspace
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(16)
        }
        .preferredColorScheme(.dark)
        .frame(minWidth: 980, minHeight: 650)
        .sheet(item: $activeSheet) { sheet in
            QuickActionCreationSheet(
                mode: sheet,
                viewModel: viewModel
            )
        }
        .onAppear {
            viewModel.refreshDashboard()
        }
        .onChange(of: wakeMinutes) { viewModel.refreshDashboard() }
        .onChange(of: sleepMinutes) { viewModel.refreshDashboard() }
    }
    
    // MARK: - 1. Collapsible Liquid Glass Sidebar
    
    private var liquidGlassSidebar: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(spacing: 12) {
                // 1. Header: Animated Mascot Avatar + "Hello! Cortex" + Collapse/Expand Button
                sidebarHeader
                
                // 2. Search Bar ("Search... ⌘F")
                sidebarSearchBar
                
                Divider()
                    .overlay(Color.white.opacity(0.12))
                
                // 3. Main Navigation Items
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        // Dashboard Row
                        sidebarNavRow(
                            title: "Dashboard",
                            icon: NavigationSection.dashboard.icon,
                            isSelected: selectedSection == .dashboard && selectedTrackId == nil,
                            badgeText: nil,
                            badgeColor: .clear
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedSection = .dashboard
                                selectedTrackId = nil
                            }
                        }
                        
                        // Expandable "Tracks" Folder (with working "+" button to create a Track!)
                        tracksExpandableGroup
                        
                        // Interactive Node Network ("Node Net") Row
                        sidebarNavRow(
                            title: "Node Net",
                            icon: NavigationSection.network.icon,
                            isSelected: selectedSection == .network,
                            badgeText: "\(viewModel.activeTracks.count + viewModel.orderedPendingTasks.count)",
                            badgeColor: .blue.opacity(0.6)
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedSection = .network
                                selectedTrackId = nil
                            }
                        }
                        
                        // AI Chat & Tasks Row (with red count badge)
                        sidebarNavRow(
                            title: "AI Chat",
                            icon: NavigationSection.tasks.icon,
                            isSelected: selectedSection == .tasks && selectedTrackId == nil,
                            badgeText: "\(viewModel.orderedPendingTasks.count)",
                            badgeColor: .red
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedSection = .tasks
                                selectedTrackId = nil
                            }
                        }
                        
                        // Analytics / Token Logs Row
                        sidebarNavRow(
                            title: "Analytics",
                            icon: NavigationSection.analytics.icon,
                            isSelected: selectedSection == .analytics,
                            badgeText: nil,
                            badgeColor: .clear
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedSection = .analytics
                                selectedTrackId = nil
                            }
                        }
                        
                        // Database Inspector Row
                        sidebarNavRow(
                            title: "Database",
                            icon: NavigationSection.database.icon,
                            isSelected: selectedSection == .database,
                            badgeText: nil,
                            badgeColor: .clear
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedSection = .database
                                selectedTrackId = nil
                            }
                        }
                    }
                }
                
                Spacer(minLength: 0)
                
                Divider()
                    .overlay(Color.white.opacity(0.12))
                
                // 4. Bottom Settings Link & Survival Mode Action Pill
                VStack(spacing: 10) {
                    SettingsLink {
                        HStack(spacing: 12) {
                            Image(systemName: "gearshape")
                                .font(.system(size: 16, weight: .medium))
                                .frame(width: 24)
                            if !isSidebarCollapsed {
                                Text("Settings")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                            }
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .help("Settings (⌘,)")
                    
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            viewModel.toggleDailyMode()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: viewModel.dailyMode == .survival ? "flame.fill" : "sparkles")
                                .font(.subheadline.bold())
                                .foregroundStyle(viewModel.dailyMode == .survival ? .orange : .cyan)
                            
                            if !isSidebarCollapsed {
                                Text(viewModel.dailyMode == .survival ? "Survival Active" : "Survival Mode")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.white)
                                Spacer()
                            }
                            
                            Image(systemName: "arrow.right")
                                .font(.caption.bold())
                                .foregroundStyle(.white.opacity(0.9))
                        }
                        .padding(.horizontal, isSidebarCollapsed ? 12 : 16)
                        .padding(.vertical, 12)
                        .glassEffect(
                            .regular
                                .tint(viewModel.dailyMode == .survival ? .red.opacity(0.45) : .indigo.opacity(0.45))
                                .interactive(),
                            in: .capsule
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Toggle Survival Mode")
                }
            }
            .padding(14)
            .glassEffect(.regular.tint(.blue.opacity(0.28)), in: .rect(cornerRadius: 26))
        }
    }
    
    // MARK: - Sidebar Subcomponents
    
    private var sidebarHeader: some View {
        HStack(spacing: 10) {
            // Animated Mascot Orb Avatar
            MascotOrbView(
                color: viewModel.dailyMode == .survival ? .red : .cyan,
                size: 38,
                isThinking: viewModel.isSending,
                showThoughtBadge: false
            )
            
            if !isSidebarCollapsed {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Hello!")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                    Text("Cortex")
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                }
                Spacer()
            }
            
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                    isSidebarCollapsed.toggle()
                }
            } label: {
                Image(systemName: isSidebarCollapsed ? "sidebar.right" : "sidebar.left")
                    .font(.caption.bold())
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 26, height: 26)
                    .glassEffect(.clear, in: .rect(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .help(isSidebarCollapsed ? "Expand Sidebar" : "Collapse Sidebar")
        }
    }
    
    private var sidebarSearchBar: some View {
        Group {
            if isSidebarCollapsed {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                        isSidebarCollapsed = false
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 38)
                        .glassEffect(.clear.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .help("Search tasks & tracks")
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption.bold())
                        .foregroundStyle(.white.opacity(0.75))
                    
                    TextField("Search...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                    
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text("⌘F")
                            .font(.caption2.bold())
                            .foregroundStyle(.white.opacity(0.8))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.28))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassEffect(.clear, in: .capsule)
            }
        }
    }
    
    private func sidebarNavRow(
        title: String,
        icon: String,
        isSelected: Bool,
        badgeText: String?,
        badgeColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 22)
                
                if !isSidebarCollapsed {
                    Text(title)
                        .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        .lineLimit(1)
                    
                    Spacer()
                    
                    if let badgeText {
                        Text(badgeText)
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(badgeColor))
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: isSidebarCollapsed ? .center : .leading)
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 3.5, height: 20)
                }
            }
            .glassEffect(
                isSelected ? .regular.tint(.blue.opacity(0.5)).interactive() : .identity,
                in: .rect(cornerRadius: 12)
            )
        }
        .buttonStyle(.plain)
        .help(title)
    }
    
    private var tracksExpandableGroup: some View {
        let allTracks = viewModel.activeTracks + viewModel.pausedTracks
        let filteredTracks = searchText.isEmpty
            ? allTracks
            : allTracks.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        isTracksExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "folder")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 22)
                        
                        if !isSidebarCollapsed {
                            Text("Tracks")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: isTracksExpanded ? "minus" : "plus")
                                .font(.caption2.bold())
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(Color.black.opacity(0.3)))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: isSidebarCollapsed ? .center : .leading)
                }
                .buttonStyle(.plain)
                
                if !isSidebarCollapsed {
                    Button {
                        activeSheet = .newTrack
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.cyan)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 10)
                    .help("Create New Track")
                }
            }
            .glassEffect(
                isTracksExpanded ? .clear : .identity,
                in: .rect(cornerRadius: 12)
            )
            
            if isTracksExpanded {
                ForEach(filteredTracks) { track in
                    let isTrackSelected = (selectedTrackId == track.id)
                    let dotColor: Color = (track.status == .active) ? .green : .orange
                    
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if selectedTrackId == track.id {
                                selectedTrackId = nil
                            } else {
                                selectedTrackId = track.id
                                selectedSection = .dashboard
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(dotColor)
                                .frame(width: 8, height: 8)
                                .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1))
                                .frame(width: 22)
                            
                            if !isSidebarCollapsed {
                                Text(track.name)
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(track.status == .active ? 0.95 : 0.6))
                                    .lineLimit(1)
                                
                                Spacer()
                                
                                Image(systemName: "chevron.right")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.white.opacity(0.75))
                                    .frame(width: 20, height: 20)
                                    .background(Circle().fill(Color.black.opacity(0.25)))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: isSidebarCollapsed ? .center : .leading)
                        .glassEffect(
                            isTrackSelected ? .regular.tint(.blue.opacity(0.45)) : .identity,
                            in: .rect(cornerRadius: 10)
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredTrackId = hovering ? track.id : nil
                    }
                    .popover(isPresented: Binding(
                        get: { isSidebarCollapsed && hoveredTrackId == track.id },
                        set: { if !$0 { hoveredTrackId = nil } }
                    ), arrowEdge: .trailing) {
                        Text(track.name)
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                    }
                    .contextMenu {
                        if track.status == .active {
                            Button("Pause Track") {
                                viewModel.pauseTrack(track)
                            }
                        } else {
                            Button("Activate Track") {
                                viewModel.activateTrack(track, maxLimit: maxActiveTracks)
                            }
                        }
                        Divider()
                        Button("Delete Track", role: .destructive) {
                            viewModel.deleteTrack(track)
                        }
                    }
                }
            }
        }
    }
    
    // MARK: - 2. Right-Hand Liquid Glass Detail Workspace
    
    private var detailWorkspace: some View {
        Group {
            switch selectedSection {
            case .dashboard:
                SimpleLiquidGlassDashboardView(
                    viewModel: viewModel,
                    maxActiveTracks: maxActiveTracks,
                    hasApiKey: !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    selectedTrackId: $selectedTrackId,
                    activeSheet: $activeSheet,
                    onOpenNetwork: { selectedSection = .network }
                )
            case .network:
                NeuralGraphView(viewModel: viewModel)
            case .tasks:
                FullChatWorkspaceView(
                    viewModel: viewModel,
                    hasApiKey: !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
                .glassEffect(.regular, in: .rect(cornerRadius: 24))
            case .analytics:
                TelemetryLogsView(viewModel: viewModel)
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
            case .database:
                DatabaseInspectorView()
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
        }
    }
}

// MARK: - 3. Simplified Dashboard with Animated Dynamic Island + Working Action Buttons

struct SimpleLiquidGlassDashboardView: View {
    @Bindable var viewModel: CortexViewModel
    let maxActiveTracks: Int
    let hasApiKey: Bool
    @Binding var selectedTrackId: UUID?
    @Binding var activeSheet: ActiveCreationSheet?
    let onOpenNetwork: () -> Void
    
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                // 1. Animated Mascot Dynamic Island at the Top (with working buttons on the right!)
                CortexDynamicIslandView(
                    viewModel: viewModel,
                    onAddTrack: { activeSheet = .newTrack },
                    onAddTask: { activeSheet = .newTask },
                    onScheduleBlock: { activeSheet = .newBlock }
                )
                
                // 2. Working Quick-Action Toolbar Row
                HStack(spacing: 10) {
                    Button {
                        activeSheet = .newTask
                    } label: {
                        Label("New Task", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.glassProminent)
                    
                    Button {
                        activeSheet = .newBlock
                    } label: {
                        Label("Schedule Block", systemImage: "calendar.badge.plus")
                    }
                    .buttonStyle(.glass)
                    
                    Button {
                        activeSheet = .newTrack
                    } label: {
                        Label("New Track", systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(.glass)
                    
                    Button {
                        onOpenNetwork()
                    } label: {
                        Label("View Node Net", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .buttonStyle(.glass)
                    
                    Spacer()
                    
                    if let trackId = selectedTrackId {
                        Button("Clear Filter: \(viewModel.trackName(for: trackId))") {
                            selectedTrackId = nil
                        }
                        .buttonStyle(.glass)
                    }
                }
                
                // 3. Clean Single-Focus Timetable / Ordered To-Do Widget
                TodayScheduleWidgetView(viewModel: viewModel)
            }
            .padding(4)
        }
    }
}

// MARK: - 4. Modal Sheet for the Working Dashboard Buttons (+ Task, + Track, + Time Block)

struct QuickActionCreationSheet: View {
    let mode: ActiveCreationSheet
    @Bindable var viewModel: CortexViewModel
    @Environment(\.dismiss) private var dismiss
    
    // Form Fields
    @State private var trackName: String = ""
    @State private var trackPriority: Int = 1
    
    @State private var taskTitle: String = ""
    @State private var selectedTrackName: String = ""
    @State private var estimatedMinutes: Int = 30
    @State private var hasDeadline: Bool = false
    @State private var deadlineDate: Date = Date()
    @State private var isHardDeadline: Bool = false
    
    @State private var blockStartTime: String = "14:00"
    @State private var blockEndTime: String = "15:00"
    @State private var selectedTaskTitle: String = ""
    
    @State private var errorMessage: String? = nil
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                MascotOrbView(color: .cyan, size: 32, isThinking: false, showThoughtBadge: false)
                Text(sheetTitle)
                    .font(.title3.bold())
                Spacer()
            }
            
            Divider()
            
            switch mode {
            case .newTrack:
                TextField("Track Name (e.g. Law Exam, Fitness)", text: $trackName)
                    .textFieldStyle(.roundedBorder)
                
                Stepper("Priority: P\(trackPriority) (1 = Highest)", value: $trackPriority, in: 1...5)
                
            case .newTask:
                TextField("Task Title (e.g. Read Chapter 3)", text: $taskTitle)
                    .textFieldStyle(.roundedBorder)
                
                let tracks = viewModel.activeTracks + viewModel.pausedTracks
                if tracks.isEmpty {
                    Text("No tracks exist yet — create a track first!")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Picker("Track", selection: $selectedTrackName) {
                        ForEach(tracks) { track in
                            Text(track.name).tag(track.name)
                        }
                    }
                }
                
                Stepper("Estimated Duration: \(estimatedMinutes) mins", value: $estimatedMinutes, in: 5...240, step: 5)
                
                Toggle("Set Deadline Date", isOn: $hasDeadline)
                if hasDeadline {
                    DatePicker("Deadline", selection: $deadlineDate, displayedComponents: .date)
                }
                Toggle("Hard Immovable Deadline", isOn: $isHardDeadline)
                
            case .newBlock:
                HStack {
                    TextField("Start (HH:mm)", text: $blockStartTime)
                        .textFieldStyle(.roundedBorder)
                    Text("to")
                    TextField("End (HH:mm)", text: $blockEndTime)
                        .textFieldStyle(.roundedBorder)
                }
                
                Picker("Link to Task (Optional)", selection: $selectedTaskTitle) {
                    Text("None (General Focus Block)").tag("")
                    ForEach(viewModel.orderedPendingTasks) { task in
                        Text(task.title).tag(task.title)
                    }
                }
            }
            
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            
            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                
                Button("Save") {
                    save()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            if selectedTrackName.isEmpty {
                selectedTrackName = viewModel.activeTracks.first?.name
                    ?? viewModel.pausedTracks.first?.name
                    ?? ""
            }
        }
    }
    
    private var sheetTitle: String {
        switch mode {
        case .newTrack: return "Create Focus Track"
        case .newTask: return "Add New Task"
        case .newBlock: return "Schedule Time Block Today"
        }
    }
    
    private func save() {
        do {
            errorMessage = nil
            switch mode {
            case .newTrack:
                try viewModel.createTrackFromUI(name: trackName, priority: trackPriority)
            case .newTask:
                try viewModel.createTaskFromUI(
                    title: taskTitle,
                    trackName: selectedTrackName,
                    estimatedMinutes: estimatedMinutes,
                    hasDeadline: hasDeadline,
                    deadline: deadlineDate,
                    isHardDeadline: isHardDeadline
                )
            case .newBlock:
                try viewModel.createBlockFromUI(
                    startTime: blockStartTime,
                    endTime: blockEndTime,
                    taskTitle: selectedTaskTitle.isEmpty ? nil : selectedTaskTitle
                )
            }
            dismiss()
        } catch CortexError.maxActiveTracksReached(let limit, _) {
            errorMessage = "Max \(limit) active tracks reached. Pause an existing track first."
        } catch CortexError.invalidTimeFormat(let val) {
            errorMessage = "Invalid time '\(val)'. Use 24-hour HH:mm (e.g. 09:00 or 14:30)."
        } catch CortexError.invalidTimeRange {
            errorMessage = "End time must be after start time."
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 5. Full Chat Workspace

struct FullChatWorkspaceView: View {
    @Bindable var viewModel: CortexViewModel
    let hasApiKey: Bool
    
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                MascotOrbView(
                    color: .cyan,
                    size: 28,
                    isThinking: viewModel.isSending,
                    showThoughtBadge: false
                )
                Text("Cortex Assistant")
                    .font(.headline)
                Spacer()
                Button("Reset", systemImage: "arrow.counterclockwise") {
                    viewModel.resetChat()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .padding(16)
            
            Divider().overlay(Color.white.opacity(0.1))
            
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(viewModel.messages) { message in
                            HStack {
                                if message.isUser { Spacer() }
                                VStack(alignment: message.isUser ? .trailing : .leading, spacing: 4) {
                                    Text(message.text)
                                        .textSelection(.enabled)
                                        .padding(12)
                                        .background(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .fill(message.isUser ? Color.blue.opacity(0.55) : Color.white.opacity(0.10))
                                        )
                                    
                                    if let telemetry = message.telemetry {
                                        let isLocalZero = (telemetry.totalTokens == 0)
                                        HStack(spacing: 6) {
                                            Image(systemName: isLocalZero ? "apple.logo" : "cpu")
                                            Text(telemetry.modelUsed)
                                                .fontWeight(.semibold)
                                            if !isLocalZero {
                                                Text("• In: \(telemetry.inputTokens) • Out: \(telemetry.outputTokens)")
                                                if telemetry.thoughtTokens > 0 {
                                                    Text("• Thought: \(telemetry.thoughtTokens)")
                                                }
                                            }
                                            Text("• \(telemetry.totalTokens) Gemini tok")
                                                .fontWeight(.semibold)
                                            Text("(\(telemetry.latencyMs)ms)")
                                        }
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(isLocalZero ? .green.opacity(0.9) : .white.opacity(0.65))
                                        .padding(.horizontal, 4)
                                    }
                                }
                                if !message.isUser { Spacer() }
                            }
                            .id(message.id)
                        }
                    }
                    .padding(16)
                }
                .onChange(of: viewModel.messages.count) {
                    if let last = viewModel.messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            
            HStack(spacing: 10) {
                TextField("Ask Cortex to add tasks, routines, or schedule blocks...", text: $viewModel.inputText)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        viewModel.sendMessage()
                    }
                    .disabled(viewModel.isSending)
                
                Button("Send") {
                    viewModel.sendMessage()
                }
                .buttonStyle(.glassProminent)
                .disabled(viewModel.inputText.trimmingCharacters(in: .whitespaces).isEmpty || viewModel.isSending)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .glassEffect(.clear, in: .capsule)
            .padding(16)
        }
    }
}
