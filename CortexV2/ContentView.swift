//
//  ContentView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// Top-level navigation destinations in the Liquid Glass sidebar (matching your reference design).
enum NavigationSection: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case tasks = "Tasks"
    case analytics = "Analytics"
    case database = "Database"
    
    var id: String { rawValue }
    
    var icon: String {
        switch self {
        case .dashboard: return "rectangle.split.2x1"
        case .tasks: return "doc.text"
        case .analytics: return "chart.line.uptrend.xyaxis"
        case .database: return "cylinder.split.1x2"
        }
    }
}

struct ContentView: View {
    @Bindable var viewModel: CortexViewModel
    
    /// Automatically stays in sync with SettingsView (`Cmd + ,`)
    @AppStorage("gemini_api_key") private var apiKey: String = ""
    @AppStorage("max_active_tracks") private var maxActiveTracks: Int = 2
    @AppStorage("wake_minutes") private var wakeMinutes: Int = 420
    @AppStorage("sleep_minutes") private var sleepMinutes: Int = 1380
    
    // Sidebar State (Matches the reference image: collapsible rail, expandable Tracks, search filter)
    @State private var selectedSection: NavigationSection = .dashboard
    @State private var selectedTrackId: UUID? = nil
    @State private var isSidebarCollapsed: Bool = false
    @State private var isTracksExpanded: Bool = true
    @State private var searchText: String = ""
    @State private var hoveredTrackId: UUID? = nil
    
    @Namespace private var glassNamespace
    
    var body: some View {
        ZStack {
            // Deep Cobalt / Sapphire Liquid Background Canvas (matches the reference image)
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
                    .frame(width: isSidebarCollapsed ? 74 : 268)
                    .animation(.spring(response: 0.35, dampingFraction: 0.82), value: isSidebarCollapsed)
                
                detailWorkspace
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(16)
        }
        .preferredColorScheme(.dark)
        .frame(minWidth: 960, minHeight: 640)
        .onAppear {
            viewModel.refreshDashboard()
        }
        .onChange(of: wakeMinutes) { viewModel.refreshDashboard() }
        .onChange(of: sleepMinutes) { viewModel.refreshDashboard() }
    }
    
    // MARK: - 1. Collapsible Liquid Glass Sidebar (Matching Reference Design)
    
    private var liquidGlassSidebar: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(spacing: 12) {
                // 1. Header: User Avatar + "Hello! Randila" + Collapse/Expand Button
                sidebarHeader
                
                // 2. Search Bar ("Search... ⌘F") or Circle Search Icon when collapsed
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
                        
                        // Expandable "Tracks" Folder (like "Projects" in the reference image)
                        tracksExpandableGroup
                        
                        // Tasks Row (with red count badge like "16" in reference image)
                        sidebarNavRow(
                            title: "Tasks",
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
                            badgeText: "+",
                            badgeColor: .black.opacity(0.35)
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
                
                // 4. Bottom Settings Link & Survival / AI Action Pill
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
                    
                    // Bottom Glowing Liquid Glass Action Pill (like "✨ Get full access →" in reference image)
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
            // Avatar Circle with Online Status Dot
            ZStack(alignment: .bottomLeading) {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.orange, .pink, .purple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 40, height: 40)
                    .overlay(
                        Image(systemName: "brain.head.profile")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                    )
                
                Circle()
                    .fill(viewModel.dailyMode == .survival ? Color.red : Color.green)
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1.5))
            }
            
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
            // Parent Row ("Tracks" folder with "-" / "+" collapse pill)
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
                .overlay(alignment: .leading) {
                    if selectedTrackId != nil {
                        Capsule()
                            .fill(Color.white)
                            .frame(width: 3.5, height: 20)
                    }
                }
                .glassEffect(
                    isTracksExpanded ? .clear : .identity,
                    in: .rect(cornerRadius: 12)
                )
            }
            .buttonStyle(.plain)
            .help("Focus Tracks (\(viewModel.activeTracks.count)/\(maxActiveTracks) active)")
            
            // Sub-items (Each Track with colored status dot + chevron, or floating glass pill when collapsed!)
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
                LiquidGlassDashboardView(
                    viewModel: viewModel,
                    maxActiveTracks: maxActiveTracks,
                    hasApiKey: !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    selectedTrackId: $selectedTrackId,
                    searchText: searchText
                )
            case .tasks:
                LiquidGlassTasksChatView(
                    viewModel: viewModel,
                    searchText: searchText
                )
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

// MARK: - 3. Simple Liquid Glass Dashboard View

struct LiquidGlassDashboardView: View {
    @Bindable var viewModel: CortexViewModel
    let maxActiveTracks: Int
    let hasApiKey: Bool
    @Binding var selectedTrackId: UUID?
    let searchText: String
    
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                // Optional Missing API Key Banner
                if !hasApiKey {
                    HStack {
                        Image(systemName: "key.fill")
                            .foregroundStyle(.orange)
                        Text("Paste your Gemini API key in Settings (⌘,) to enable AI scheduling.")
                            .font(.callout)
                        Spacer()
                        SettingsLink {
                            Text("Open Settings")
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                    }
                    .padding(14)
                    .glassEffect(.regular.tint(.orange.opacity(0.35)), in: .rect(cornerRadius: 16))
                }
                
                // 1. Top Compact Greeting + 3 Simple Liquid Glass Stat Pills
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .textCase(.uppercase)
                        
                        if let trackId = selectedTrackId {
                            HStack(spacing: 8) {
                                Text(viewModel.trackName(for: trackId))
                                    .font(.title2.bold())
                                Button("Show All") {
                                    selectedTrackId = nil
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                        } else {
                            Text(viewModel.dailyMode == .survival ? "Survival Focus" : "Today's Overview")
                                .font(.title2.bold())
                        }
                    }
                    
                    Spacer()
                    
                    HStack(spacing: 10) {
                        glassStatBadge(
                            icon: "folder.fill",
                            label: "\(viewModel.activeTracks.count)/\(maxActiveTracks) Tracks"
                        )
                        glassStatBadge(
                            icon: "clock.fill",
                            label: "\(viewModel.totalFreeMinutesToday / 60)h \(viewModel.totalFreeMinutesToday % 60)m Free"
                        )
                        glassStatBadge(
                            icon: "cpu",
                            label: "\(viewModel.totalTokensUsed) Tok"
                        )
                    }
                }
                
                // 2. Main Two-Column Liquid Glass Content:
                // Left: Timetable / Ordered To-Do + Active Now Widget
                // Right: Streamlined Cortex Chat Card + Free Time Windows
                HStack(alignment: .top, spacing: 18) {
                    TodayScheduleWidgetView(viewModel: viewModel)
                        .frame(maxWidth: .infinity)
                    
                    VStack(alignment: .leading, spacing: 16) {
                        glassChatCard
                        glassFreeSlotsCard
                    }
                    .frame(width: 330)
                }
            }
            .padding(4)
        }
    }
    
    private func glassStatBadge(icon: String, label: String) -> some View {
        Label(label, systemImage: icon)
            .font(.caption.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glassEffect(.regular.tint(.blue.opacity(0.25)), in: .capsule)
    }
    
    private var glassChatCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Cortex AI", systemImage: "sparkles")
                    .font(.headline)
                Spacer()
                Button {
                    viewModel.resetChat()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Reset Conversation")
            }
            
            // Recent Messages Feed
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(viewModel.messages.suffix(5)) { message in
                            VStack(alignment: message.isUser ? .trailing : .leading, spacing: 3) {
                                HStack {
                                    if message.isUser { Spacer() }
                                    Text(message.text)
                                        .font(.callout)
                                        .textSelection(.enabled)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .glassEffect(
                                            message.isUser
                                                ? .regular.tint(.blue.opacity(0.45))
                                                : .clear,
                                            in: .rect(cornerRadius: 14)
                                        )
                                    if !message.isUser { Spacer() }
                                }
                                
                                if let tel = message.telemetry, tel.totalTokens > 0 {
                                    Text("\(tel.totalTokens) tok • \(tel.latencyMs)ms")
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.55))
                                        .padding(.horizontal, 4)
                                }
                            }
                            .id(message.id)
                        }
                        
                        if viewModel.isSending {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Thinking...")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(minHeight: 170, maxHeight: 230)
                .onChange(of: viewModel.messages.count) {
                    if let last = viewModel.messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            
            // Glass Input Pill
            HStack(spacing: 8) {
                TextField("Ask Cortex...", text: $viewModel.inputText)
                    .textFieldStyle(.plain)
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
                }
                .buttonStyle(.plain)
                .foregroundStyle(.cyan)
                .disabled(viewModel.inputText.trimmingCharacters(in: .whitespaces).isEmpty || viewModel.isSending)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .glassEffect(.clear, in: .capsule)
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
    
    private var glassFreeSlotsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Free Windows", systemImage: "clock")
                    .font(.headline)
                Spacer()
                Text("\(viewModel.totalFreeMinutesToday)m")
                    .font(.caption.monospacedDigit().bold())
                    .foregroundStyle(.cyan)
            }
            
            if viewModel.freeSlots.isEmpty {
                Text("No free slots remaining today.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.freeSlots, id: \.startMinutes) { slot in
                    HStack {
                        Text(CortexViewModel.formatTimeRange(start: slot.startMinutes, end: slot.endMinutes))
                            .font(.caption.monospacedDigit())
                        Spacer()
                        Text("\(slot.durationMinutes)m")
                            .font(.caption2.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .glassEffect(.regular.tint(.cyan.opacity(0.3)), in: .capsule)
                    }
                }
            }
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

// MARK: - 4. Liquid Glass Tasks & Full Chat View

struct LiquidGlassTasksChatView: View {
    @Bindable var viewModel: CortexViewModel
    let searchText: String
    
    var body: some View {
        HStack(spacing: 16) {
            TodayScheduleWidgetView(viewModel: viewModel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            
            FullChatWorkspaceView(viewModel: viewModel, hasApiKey: true)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                Label("Cortex Assistant", systemImage: "sparkles")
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
                                        .glassEffect(
                                            message.isUser
                                                ? .regular.tint(.blue.opacity(0.45))
                                                : .clear,
                                            in: .rect(cornerRadius: 14)
                                        )
                                    
                                    if let telemetry = message.telemetry {
                                        HStack(spacing: 6) {
                                            Image(systemName: "cpu")
                                            Text("In: \(telemetry.inputTokens) • Out: \(telemetry.outputTokens)")
                                            if telemetry.thoughtTokens > 0 {
                                                Text("• Thought: \(telemetry.thoughtTokens)")
                                            }
                                            Text("• Total: \(telemetry.totalTokens) tok")
                                                .fontWeight(.semibold)
                                            Text("(\(telemetry.latencyMs)ms)")
                                        }
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.65))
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
