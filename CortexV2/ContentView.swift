//
//  ContentView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// Represents a single chat bubble in the right-hand chat pane.
struct ChatMessage: Identifiable {
    let id = UUID()
    let isUser: Bool
    let text: String
}

/// Lets the user switch the right-hand pane between the AI Chat and the SQLite Database Inspector.
enum DetailTab: String, CaseIterable, Identifiable {
    case chat = "Chat"
    case database = "Database"
    
    var id: String { rawValue }
}

struct ContentView: View {
    // MARK: - Services
    
    /// Automatically stays in sync with the API key saved in SettingsView (`Cmd + ,`)
    @AppStorage("gemini_api_key") private var apiKey: String = ""
    
    private let gemini = GeminiService()
    private let engine = CortexEngine()
    private let db = AppDatabase.shared

    // MARK: - Screen State (@State automatically redraws the UI when changed)
    
    /// Controls whether the right pane shows the Chat or the Database Inspector
    @State private var selectedTab: DetailTab = .chat
    
    // Left Sidebar State
    @State private var activeTracks: [Track] = []
    @State private var pausedTracks: [Track] = []
    @State private var freeSlots: [FreeSlot] = []
    @State private var pendingTasks: [TodoTask] = []
    @State private var dailyMode: DailyMode = .normal

    // Right Chat State
    @State private var messages: [ChatMessage] = [
        ChatMessage(isUser: false, text: "Cortex ready. What are we working on today?")
    ]
    @State private var inputText = ""
    @State private var isSending = false

    // MARK: - Main Layout
    
    var body: some View {
        // NavigationSplitView gives us a native macOS sidebar with a collapse button in the toolbar
        NavigationSplitView {
            DashboardSidebarView(
                dailyMode: dailyMode,
                activeTracks: activeTracks,
                pausedTracks: pausedTracks,
                freeSlots: freeSlots,
                pendingTasks: pendingTasks,
                onToggleMode: toggleDailyMode,
                onPauseTrack: pauseTrack,
                onActivateTrack: activateTrack,
                onCompleteTask: completeTask
            )
            .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)
        } detail: {
            Group {
                switch selectedTab {
                case .chat:
                    ChatPaneView(
                        messages: messages,
                        inputText: $inputText,
                        isSending: isSending,
                        hasApiKey: !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        onSend: sendMessage,
                        onResetChat: resetChat
                    )
                case .database:
                    DatabaseInspectorView()
                        .navigationTitle("SQLite Database Inspector")
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: $selectedTab) {
                        Label("Chat", systemImage: "bubble.left.and.bubble.right")
                            .tag(DetailTab.chat)
                        Label("Database", systemImage: "cylinder.split.1x2")
                            .tag(DetailTab.database)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
            }
        }
        .frame(minWidth: 780, minHeight: 500)
        .onAppear {
            refreshDashboard()
        }
    }

    // MARK: - Actions (Functions triggered by user clicks or chat)

    /// Sends the user's message to Gemini on a background task, then refreshes the dashboard.
    private func sendMessage() {
        let prompt = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        messages.append(ChatMessage(isUser: true, text: prompt))
        inputText = ""
        isSending = true

        Task {
            do {
                let reply = try await gemini.sendMessage(prompt)
                messages.append(ChatMessage(isUser: false, text: reply))
                isSending = false
                refreshDashboard()
            } catch {
                messages.append(ChatMessage(isUser: false, text: "Error: \(error.localizedDescription)"))
                isSending = false
            }
        }
    }
    
    /// Clears the chat messages and resets Gemini's conversation history.
    private func resetChat() {
        gemini.resetConversation()
        messages = [
            ChatMessage(isUser: false, text: "Conversation reset. What are we working on?")
        ]
    }

    /// Reads the latest tracks, tasks, mode, and free slots from SQLite and updates our @State properties.
    private func refreshDashboard() {
        do {
            let allTracks = try db.getAllTracks()
            activeTracks = allTracks.filter { $0.status == .active }
            pausedTracks = allTracks.filter { $0.status != .active }
            freeSlots = try engine.getFreeSlots(for: Date())
            pendingTasks = try db.getAllTasks().filter { $0.status != .done }
            dailyMode = try db.getDailyState(forDate: Date())?.mode ?? .normal
        } catch {
            print("Dashboard refresh error:", error)
        }
    }
    
    /// Lets the user click the mode badge in the sidebar to switch between Normal and Survival mode.
    private func toggleDailyMode() {
        let nextMode: DailyMode = (dailyMode == .normal) ? .survival : .normal
        try? db.setDailyMode(nextMode, forDate: Date())
        refreshDashboard()
    }
    
    /// Lets the user pause a track directly from the sidebar.
    private func pauseTrack(_ track: Track) {
        _ = try? engine.setTrackStatus(name: track.name, status: .paused)
        refreshDashboard()
    }
    
    /// Lets the user re-activate a paused track from the sidebar (if under the 2-track limit).
    private func activateTrack(_ track: Track) {
        do {
            try engine.activateTrack(track)
            refreshDashboard()
        } catch {
            messages.append(
                ChatMessage(
                    isUser: false,
                    text: "Can't activate '\(track.name)' — you already have 2 active tracks. Pause one first!"
                )
            )
        }
    }
    
    /// Lets the user check off a task directly in the sidebar.
    private func completeTask(_ task: TodoTask) {
        try? db.updateTaskStatus(id: task.id, status: .done)
        refreshDashboard()
    }
}

// MARK: - Subview 1: Left Sidebar (Dashboard)

/// Displays the user's status, active tracks, free time slots, and pending tasks.
struct DashboardSidebarView: View {
    let dailyMode: DailyMode
    let activeTracks: [Track]
    let pausedTracks: [Track]
    let freeSlots: [FreeSlot]
    let pendingTasks: [TodoTask]
    
    // Callbacks that tell ContentView when the user clicks something
    let onToggleMode: () -> Void
    let onPauseTrack: (Track) -> Void
    let onActivateTrack: (Track) -> Void
    let onCompleteTask: (TodoTask) -> Void
    
    var body: some View {
        List {
            // 1. Daily Mode Section
            Section("Status") {
                HStack {
                    Text("Mode")
                    Spacer()
                    Button(action: onToggleMode) {
                        Text(dailyMode == .survival ? "SURVIVAL" : "Normal")
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                dailyMode == .survival
                                    ? Color.red.opacity(0.2)
                                    : Color.green.opacity(0.2)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("Click to toggle between Normal and Survival mode")
                }
            }

            // 2. Active Tracks Section (Max 2)
            Section("Active Tracks (\(activeTracks.count)/2)") {
                if activeTracks.isEmpty {
                    Text("No active tracks")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(activeTracks) { track in
                        HStack {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 8, height: 8)
                            Text(track.name)
                            Spacer()
                            Button("Pause") {
                                onPauseTrack(track)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            
            // 3. Paused / Vaulted Tracks Section (Only shown if you have paused tracks)
            if !pausedTracks.isEmpty {
                Section("Paused Tracks") {
                    ForEach(pausedTracks) { track in
                        HStack {
                            Text(track.name)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Activate") {
                                onActivateTrack(track)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                    }
                }
            }

            // 4. Free Time Slots Section
            Section("Free Slots Today") {
                if freeSlots.isEmpty {
                    Text("No free slots left")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(freeSlots, id: \.startMinutes) { slot in
                        HStack {
                            Text(formatSlot(slot))
                            Spacer()
                            Text("\(slot.durationMinutes)m")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            // 5. Pending Tasks Section
            Section("Pending Tasks") {
                if pendingTasks.isEmpty {
                    Text("All clear")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(pendingTasks) { task in
                        HStack(spacing: 8) {
                            // Checkbox button to mark task as done
                            Button {
                                onCompleteTask(task)
                            } label: {
                                Image(systemName: "circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Mark '\(task.title)' as done")
                            
                            VStack(alignment: .leading) {
                                Text(task.title)
                                Text("\(task.estimatedMinutes) mins")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            
                            Spacer()
                            
                            if task.isHardDeadline {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .help("Hard Deadline")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Today's Plan")
    }
    
    /// Converts minutes-from-midnight (e.g. 420) into "07:00 - 23:00"
    private func formatSlot(_ slot: FreeSlot) -> String {
        let startHour = slot.startMinutes / 60
        let startMinute = slot.startMinutes % 60
        let endHour = slot.endMinutes / 60
        let endMinute = slot.endMinutes % 60
        return String(format: "%02d:%02d - %02d:%02d", startHour, startMinute, endHour, endMinute)
    }
}

// MARK: - Subview 2: Right Pane (Chat with Cortex)

/// Displays the scrollable message history and the bottom text input bar.
struct ChatPaneView: View {
    let messages: [ChatMessage]
    /// `@Binding` means this view can read AND edit `inputText` owned by `ContentView`
    @Binding var inputText: String
    let isSending: Bool
    let hasApiKey: Bool
    let onSend: () -> Void
    let onResetChat: () -> Void
    
    var body: some View {
        VStack(spacing: 0) {
            // Warning banner if no API key is set in Settings
            if !hasApiKey {
                HStack {
                    Image(systemName: "key.fill")
                        .foregroundStyle(.orange)
                    Text("No Gemini API key configured.")
                        .font(.callout)
                    Spacer()
                    SettingsLink {
                        Text("Open Settings (⌘,)")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.orange.opacity(0.15))
                Divider()
            }
            
            // Message History
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(messages) { message in
                            ChatBubbleView(message: message)
                                .id(message.id)
                        }
                        
                        if isSending {
                            HStack {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Cortex is thinking...")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                        }
                    }
                    .padding()
                }
                .onChange(of: messages.count) {
                    if let last = messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }

            Divider()

            // Bottom Input Bar
            HStack {
                TextField("Tell Cortex what you need...", text: $inputText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(onSend)
                    .disabled(isSending)

                Button("Send", action: onSend)
                    .disabled(inputText.trimmingCharacters(in: .whitespaces).isEmpty || isSending)
            }
            .padding()
        }
        .navigationTitle("Cortex Assistant")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button("New Chat", systemImage: "arrow.counterclockwise", action: onResetChat)
                    .help("Reset conversation memory")
            }
        }
    }
}

// MARK: - Subview 3: Single Chat Bubble

struct ChatBubbleView: View {
    let message: ChatMessage
    
    var body: some View {
        HStack {
            if message.isUser { Spacer() }
            
            Text(message.text)
                .textSelection(.enabled) // Lets you highlight & copy text on macOS
                .padding(10)
                .background(
                    message.isUser
                        ? Color.accentColor.opacity(0.2)
                        : Color.secondary.opacity(0.15)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10))
            
            if !message.isUser { Spacer() }
        }
    }
}
