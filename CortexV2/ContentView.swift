//
//  ContentView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// Top-level navigation destinations in the sidebar.
enum NavigationSection: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case tasks = "Chat"
    case analytics = "Analytics"
    case database = "Database"
    
    var id: String { rawValue }
    
    var icon: String {
        switch self {
        case .dashboard: return "rectangle.grid.1x2"
        case .tasks: return "bubble.left.and.bubble.right"
        case .analytics: return "chart.line.uptrend.xyaxis"
        case .database: return "cylinder"
        }
    }
}

/// Modal sheet for creating tracks, tasks, and schedule blocks.
enum ActiveCreationSheet: String, Identifiable {
    case newTrack
    case newTask
    case newBlock
    
    var id: String { rawValue }
}

struct ContentView: View {
    @Bindable var viewModel: CortexViewModel
    
    /// Automatically stays in sync with SettingsView (`Cmd + ,`)
    @AppStorage("max_active_tracks") private var maxActiveTracks: Int = 2
    @AppStorage("wake_minutes") private var wakeMinutes: Int = 420
    @AppStorage("sleep_minutes") private var sleepMinutes: Int = 1380
    
    // Sidebar State
    @State private var selectedSection: NavigationSection = .dashboard
    @State private var selectedTrackId: UUID? = nil
    @State private var isTracksExpanded: Bool = true
    @State private var searchText: String = ""
    @State private var defaultTaskTrackName: String? = nil
    
    // Modal Sheet State for Working Action Buttons
    @State private var activeSheet: ActiveCreationSheet? = nil
    
    var body: some View {
        NavigationSplitView {
            liquidGlassSidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 250, max: 300)
        } detail: {
            detailWorkspace
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 980, minHeight: 650)
        .sheet(item: $activeSheet, onDismiss: {
            defaultTaskTrackName = nil
        }) { sheet in
            QuickActionCreationSheet(
                mode: sheet,
                viewModel: viewModel,
                defaultTrackName: defaultTaskTrackName
            )
        }
        .onAppear {
            viewModel.refreshDashboard()
        }
        .onChange(of: wakeMinutes) { viewModel.refreshDashboard() }
        .onChange(of: sleepMinutes) { viewModel.refreshDashboard() }
    }
    
    // MARK: - Sidebar
    
    private var liquidGlassSidebar: some View {
        VStack(spacing: 12) {
            sidebarHeader

            sidebarSearchBar

            Divider()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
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

                    tracksExpandableGroup

                    sidebarNavRow(
                        title: "Chat",
                        icon: NavigationSection.tasks.icon,
                        isSelected: selectedSection == .tasks && selectedTrackId == nil,
                        badgeText: nil,
                        badgeColor: .clear
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedSection = .tasks
                            selectedTrackId = nil
                        }
                    }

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

            VStack(spacing: 10) {
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                .buttonStyle(.plain)
                .help("Settings (⌘,)")

                Button {
                    viewModel.toggleDailyMode()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: viewModel.dailyMode == .survival ? "flame" : "moon")
                            .foregroundStyle(viewModel.dailyMode == .survival ? .orange : .secondary)

                        Text(viewModel.dailyMode == .survival ? "Survival Active" : "Survival Mode")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .help("Toggle Survival Mode")
            }
        }
        .padding(12)
    }
    
    // MARK: - Sidebar Subcomponents
    
    private var sidebarHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "checklist")
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 38, height: 38)
            Text("Cortex")
                .font(.headline)
            Spacer()
        }
    }
    
    private var sidebarSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("Filter tracks...", text: $searchText)
                .textFieldStyle(.plain)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: .capsule)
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
                
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)

                Spacer()

                if let badgeText {
                    Text(badgeText)
                        .font(.caption2.bold())
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(badgeColor))
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 3, height: 18)
                }
            }
            .glassEffect(
                isSelected ? .regular.tint(.accentColor.opacity(0.14)).interactive() : .identity,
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
                        
                        Text("Tracks")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .rotationEffect(.degrees(isTracksExpanded ? 0 : -90))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                
                Button {
                    activeSheet = .newTrack
                } label: {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 10)
                .help("Create New Track")
            }
            if isTracksExpanded {
                ForEach(filteredTracks) { track in
                    let isTrackSelected = (selectedTrackId == track.id)
                    let dotColor: Color = (track.status == .active) ? .green : .secondary
                    
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedTrackId = track.id
                            selectedSection = .dashboard
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(dotColor)
                                .frame(width: 8, height: 8)
                                .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
                                .frame(width: 22)
                            
                            Text(track.name)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassEffect(
                        isTrackSelected ? .regular.tint(.accentColor.opacity(0.16)) : .identity,
                            in: .rect(cornerRadius: 10)
                        )
                    }
                    .buttonStyle(.plain)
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
                            if selectedTrackId == track.id {
                                selectedTrackId = nil
                            }
                        }
                    }
                }
            }
        }
    }
    
    // MARK: - 2. Right-Hand Liquid Glass Detail Workspace
    
    @ViewBuilder
    private var detailWorkspace: some View {
        if let selectedTrackId,
           let track = (viewModel.activeTracks + viewModel.pausedTracks).first(where: { $0.id == selectedTrackId }) {
            TrackDetailView(
                viewModel: viewModel,
                track: track,
                maxActiveTracks: maxActiveTracks,
                onAddTask: {
                    defaultTaskTrackName = track.name
                    activeSheet = .newTask
                },
                onDelete: {
                    self.selectedTrackId = nil
                }
            )
        } else {
            switch selectedSection {
            case .dashboard:
                SimpleLiquidGlassDashboardView(
                    viewModel: viewModel,
                    activeSheet: $activeSheet
                )
            case .tasks:
                FullChatWorkspaceView(
                    viewModel: viewModel
                )
            case .analytics:
                TelemetryLogsView(viewModel: viewModel)
            case .database:
                DatabaseInspectorView()
            }
        }
    }
}

struct TrackDetailView: View {
    @Bindable var viewModel: CortexViewModel
    let track: Track
    let maxActiveTracks: Int
    let onAddTask: () -> Void
    let onDelete: () -> Void

    private var tasks: [TodoTask] {
        viewModel.orderedPendingTasks.filter { $0.trackId == track.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(track.name)
                        .font(.largeTitle.weight(.semibold))
                    Label(
                        track.status.rawValue.capitalized,
                        systemImage: track.status == .active ? "circle.fill" : "circle"
                    )
                    .font(.subheadline)
                    .foregroundStyle(track.status == .active ? .green : .secondary)
                    Text("Priority \(track.priority) · \(tasks.count) open \(tasks.count == 1 ? "task" : "tasks")")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Add Task", systemImage: "plus", action: onAddTask)
                    .buttonStyle(.borderedProminent)

                Menu {
                    if track.status == .active {
                        Button("Pause Track", systemImage: "pause") {
                            viewModel.pauseTrack(track)
                        }
                    } else {
                        Button("Activate Track", systemImage: "play") {
                            viewModel.activateTrack(track, maxLimit: maxActiveTracks)
                        }
                    }
                    Divider()
                    Button("Delete Track", systemImage: "trash", role: .destructive) {
                        viewModel.deleteTrack(track)
                        onDelete()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                }
                .menuStyle(.borderlessButton)
                .help("Track actions")
            }
            .padding(22)

            Divider()

            if tasks.isEmpty {
                ContentUnavailableView(
                    "No Open Tasks",
                    systemImage: "checklist",
                    description: Text("Add a task to start organizing this track.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(tasks) { task in
                    HStack(spacing: 12) {
                        Button {
                            viewModel.completeTask(task)
                        } label: {
                            Image(systemName: "circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Complete task")

                        VStack(alignment: .leading, spacing: 3) {
                            Text(task.title)
                                .font(.body)
                            HStack(spacing: 8) {
                                Text("\(task.estimatedMinutes) min")
                                if let deadline = task.deadline {
                                    Text("Due \(deadline.formatted(date: .abbreviated, time: .omitted))")
                                }
                                if task.isHardDeadline {
                                    Label("Hard deadline", systemImage: "exclamationmark.triangle")
                                        .foregroundStyle(.orange)
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button(role: .destructive) {
                            viewModel.deleteTask(task)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Delete task")
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            }
        }
    }
}

// MARK: - Dashboard

struct SimpleLiquidGlassDashboardView: View {
    @Bindable var viewModel: CortexViewModel
    @Binding var activeSheet: ActiveCreationSheet?
    
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Today")
                            .font(.largeTitle.weight(.semibold))
                        Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("New Task", systemImage: "plus") {
                        activeSheet = .newTask
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Schedule", systemImage: "calendar.badge.plus") {
                        activeSheet = .newBlock
                    }
                    .buttonStyle(.bordered)

                    Button("Track", systemImage: "folder.badge.plus") {
                        activeSheet = .newTrack
                    }
                    .buttonStyle(.bordered)
                }
                
                TodayScheduleWidgetView(viewModel: viewModel)
            }
            .padding(20)
        }
    }
}

// MARK: - Creation Sheet

struct QuickActionCreationSheet: View {
    let mode: ActiveCreationSheet
    @Bindable var viewModel: CortexViewModel
    let defaultTrackName: String?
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
                Image(systemName: sheetIcon)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Text(sheetTitle)
                    .font(.title3.weight(.semibold))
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
            selectedTrackName = defaultTrackName
                ?? viewModel.activeTracks.first?.name
                ?? viewModel.pausedTracks.first?.name
                ?? ""
        }
    }
    
    private var sheetTitle: String {
        switch mode {
        case .newTrack: return "New Track"
        case .newTask: return "Add New Task"
        case .newBlock: return "Schedule Time"
        }
    }

    private var sheetIcon: String {
        switch mode {
        case .newTrack: return "folder"
        case .newTask: return "checklist"
        case .newBlock: return "calendar"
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

// MARK: - Chat

struct FullChatWorkspaceView: View {
    @Bindable var viewModel: CortexViewModel
    
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Chat", systemImage: "bubble.left.and.bubble.right")
                    .font(.headline)
                Spacer()
                Button("Reset", systemImage: "arrow.counterclockwise") {
                    viewModel.resetChat()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(16)
            
            Divider()
            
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
                                                .fill(message.isUser ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                                        )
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
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        viewModel.sendMessage()
                    }
                    .disabled(viewModel.isSending)
                
                Button("Send") {
                    viewModel.sendMessage()
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.inputText.trimmingCharacters(in: .whitespaces).isEmpty || viewModel.isSending)
            }
            .padding(16)
        }
    }
}
