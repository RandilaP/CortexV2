//
//  DatabaseInspectorView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// Represents each of the 7 SQLite tables in `cortex.sqlite` so you can switch between them.
enum DatabaseTableTab: String, CaseIterable, Identifiable {
    case tracks = "Tracks"
    case tasks = "Tasks"
    case dailyStates = "Daily States"
    case routines = "Routines"
    case scheduleBlocks = "Blocks"
    case drafts = "Drafts"
    case aiLogs = "AI Logs"
    
    var id: String { rawValue }
    
    var icon: String {
        switch self {
        case .tracks: return "folder"
        case .tasks: return "checklist"
        case .dailyStates: return "sun.max"
        case .routines: return "repeat"
        case .scheduleBlocks: return "calendar.day.timeline.left"
        case .drafts: return "doc.text"
        case .aiLogs: return "cpu"
        }
    }
}

/// A live Database Inspector that displays every row inside your 6 SQLite tables using native macOS `Table` views.
struct DatabaseInspectorView: View {
    private let db = AppDatabase.shared
    
    @State private var selectedTab: DatabaseTableTab = .tracks
    
    // Rows loaded from each SQLite table
    @State private var tracks: [Track] = []
    @State private var tasks: [TodoTask] = []
    @State private var dailyStates: [DailyState] = []
    @State private var routines: [Routine] = []
    @State private var scheduleBlocks: [ScheduleBlock] = []
    @State private var drafts: [Draft] = []
    @State private var aiLogs: [AIInteractionLog] = []
    
    @State private var errorMessage: String?
    
    var body: some View {
        VStack(spacing: 0) {
            // Top bar: Table Picker + Row Count + Refresh Button
            HStack(spacing: 12) {
                Picker("Table", selection: $selectedTab) {
                    ForEach(DatabaseTableTab.allCases) { tab in
                        Text("\(tab.rawValue) (\(count(for: tab)))")
                            .tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                
                Button {
                    reloadAllTables()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Reload all tables from SQLite")
            }
            .padding(12)
            .background(Color(nsColor: .windowBackgroundColor))
            
            Divider()
            
            if let errorMessage {
                Text("Database Error: \(errorMessage)")
                    .foregroundStyle(.red)
                    .padding()
            }
            
            // Main Table Area: switches based on which tab is selected
            Group {
                switch selectedTab {
                case .tracks:
                    tracksTableView
                case .tasks:
                    tasksTableView
                case .dailyStates:
                    dailyStatesTableView
                case .routines:
                    routinesTableView
                case .scheduleBlocks:
                    scheduleBlocksTableView
                case .drafts:
                    draftsTableView
                case .aiLogs:
                    aiLogsTableView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            reloadAllTables()
        }
    }
    
    // MARK: - 1. Tracks Table (`track`)
    
    private var tracksTableView: some View {
        Table(tracks) {
            TableColumn("Name", value: \.name)
            TableColumn("Status") { track in
                Text(track.status.rawValue)
                    .font(.caption.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(track.status == .active ? Color.green.opacity(0.2) : Color.secondary.opacity(0.2))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .width(80)
            TableColumn("Priority") { track in
                Text("\(track.priority)")
            }
            .width(60)
            TableColumn("ID (UUID)") { track in
                Text(track.id.uuidString)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            TableColumn("Actions") { track in
                Button(role: .destructive) {
                    try? db.deleteTrack(track)
                    reloadAllTables()
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .help("Delete this row from 'track'")
            }
            .width(55)
        }
    }
    
    // MARK: - 2. Tasks Table (`todoTask`)
    
    private var tasksTableView: some View {
        Table(tasks) {
            TableColumn("Title", value: \.title)
            TableColumn("Track") { task in
                Text(trackName(for: task.trackId))
            }
            TableColumn("Status") { task in
                Text(task.status.rawValue)
                    .font(.caption.bold())
            }
            .width(85)
            TableColumn("Est. Mins") { task in
                Text("\(task.estimatedMinutes)m")
            }
            .width(70)
            TableColumn("Hard Deadline") { task in
                Text(task.isHardDeadline ? "Yes" : "No")
                    .foregroundStyle(task.isHardDeadline ? .orange : .secondary)
            }
            .width(95)
            TableColumn("Deadline") { task in
                if let deadline = task.deadline {
                    Text(deadline.formatted(date: .abbreviated, time: .omitted))
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            .width(100)
            TableColumn("Actions") { task in
                Button(role: .destructive) {
                    try? db.deleteTask(task)
                    reloadAllTables()
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .help("Delete this row from 'todoTask'")
            }
            .width(55)
        }
    }
    
    // MARK: - 3. Daily States Table (`dailyState`)
    
    private var dailyStatesTableView: some View {
        Table(dailyStates) {
            TableColumn("Date") { state in
                Text(state.date.formatted(date: .abbreviated, time: .omitted))
            }
            TableColumn("Mode") { state in
                Text(state.mode.rawValue.uppercased())
                    .font(.caption.bold())
                    .foregroundStyle(state.mode == .survival ? .red : .green)
            }
            TableColumn("Available Minutes") { state in
                Text("\(state.availableMinutes)m")
            }
            TableColumn("ID (UUID)") { state in
                Text(state.id.uuidString)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            TableColumn("Actions") { state in
                Button(role: .destructive) {
                    try? db.deleteDailyState(state)
                    reloadAllTables()
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
            }
            .width(55)
        }
    }
    
    // MARK: - 4. Routines Table (`routine`)
    
    private var routinesTableView: some View {
        Table(routines) {
            TableColumn("Name", value: \.name)
            TableColumn("Days of Week") { routine in
                Text(formatWeekdays(routine.daysOfWeek))
            }
            TableColumn("Time Window") { routine in
                Text("\(formatMinutes(routine.startMinutes)) – \(formatMinutes(routine.endMinutes))")
                    .monospacedDigit()
            }
            TableColumn("Movable") { routine in
                Text(routine.isMovable ? "Yes" : "No")
            }
            .width(70)
            TableColumn("Actions") { routine in
                Button(role: .destructive) {
                    try? db.deleteRoutine(routine)
                    reloadAllTables()
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
            }
            .width(55)
        }
    }
    
    // MARK: - 5. Schedule Blocks Table (`scheduleBlock`)
    
    private var scheduleBlocksTableView: some View {
        Table(scheduleBlocks) {
            TableColumn("Date") { block in
                Text(block.date.formatted(date: .abbreviated, time: .omitted))
            }
            TableColumn("Time Window") { block in
                Text("\(formatMinutes(block.startMinutes)) – \(formatMinutes(block.endMinutes))")
                    .monospacedDigit()
            }
            TableColumn("Status") { block in
                Text(block.status.rawValue)
            }
            TableColumn("Linked Task / Routine") { block in
                if let taskId = block.taskId {
                    Text("Task: \(taskTitle(for: taskId))")
                } else if let routineId = block.routineId {
                    Text("Routine: \(routineId.uuidString.prefix(8))...")
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            TableColumn("Actions") { block in
                Button(role: .destructive) {
                    try? db.deleteBlock(block)
                    reloadAllTables()
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
            }
            .width(55)
        }
    }
    
    // MARK: - 6. Drafts Table (`draft`)
    
    private var draftsTableView: some View {
        Table(drafts) {
            TableColumn("Task") { draft in
                Text(taskTitle(for: draft.taskId))
            }
            TableColumn("Raw Note", value: \.rawNote)
            TableColumn("Post Draft") { draft in
                Text(draft.postDraft ?? "—")
                    .foregroundStyle(draft.postDraft == nil ? .secondary : .primary)
            }
            TableColumn("Updated At") { draft in
                Text(draft.updatedAt.formatted(date: .abbreviated, time: .shortened))
            }
            TableColumn("Actions") { draft in
                Button(role: .destructive) {
                    try? db.deleteDraft(draft)
                    reloadAllTables()
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
            }
            .width(55)
        }
    }
    
    // MARK: - 7. AI Interaction Logs Table (`aiInteractionLog`)
    
    private var aiLogsTableView: some View {
        Table(aiLogs) {
            TableColumn("Time") { log in
                Text(log.createdAt.formatted(date: .omitted, time: .standard))
                    .font(.caption.monospacedDigit())
            }
            .width(80)
            TableColumn("Prompt", value: \.userPrompt)
            TableColumn("Tools Called") { log in
                Text(log.toolCallsSummary ?? "—")
                    .font(.caption.monospaced())
                    .foregroundStyle(log.toolCallsSummary == nil ? Color.secondary : Color.blue)
            }
            TableColumn("In Tok") { log in
                Text("\(log.inputTokens)")
                    .monospacedDigit()
            }
            .width(58)
            TableColumn("Out Tok") { log in
                Text("\(log.outputTokens)")
                    .monospacedDigit()
            }
            .width(62)
            TableColumn("Thought") { log in
                Text("\(log.thoughtTokens)")
                    .monospacedDigit()
            }
            .width(62)
            TableColumn("Total Tok") { log in
                Text("\(log.totalTokens)")
                    .font(.caption.monospacedDigit().bold())
            }
            .width(70)
            TableColumn("Latency") { log in
                Text("\(log.latencyMs)ms")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .width(68)
            TableColumn("Actions") { log in
                Button(role: .destructive) {
                    try? db.deleteInteractionLog(log)
                    reloadAllTables()
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
            }
            .width(50)
        }
    }
    
    // MARK: - Helper Functions
    
    func reloadAllTables() {
        do {
            errorMessage = nil
            tracks = try db.getAllTracks()
            tasks = try db.getAllTasks()
            dailyStates = try db.getAllDailyStates()
            routines = try db.getAllRoutines()
            scheduleBlocks = try db.getAllBlocks()
            drafts = try db.getAllDrafts()
            aiLogs = try db.getAllInteractionLogs()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    private func count(for tab: DatabaseTableTab) -> Int {
        switch tab {
        case .tracks: return tracks.count
        case .tasks: return tasks.count
        case .dailyStates: return dailyStates.count
        case .routines: return routines.count
        case .scheduleBlocks: return scheduleBlocks.count
        case .drafts: return drafts.count
        case .aiLogs: return aiLogs.count
        }
    }
    
    private func trackName(for id: UUID) -> String {
        if let name = tracks.first(where: { $0.id == id })?.name {
            return name
        }
        return String(id.uuidString.prefix(8))
    }
    
    private func taskTitle(for id: UUID) -> String {
        if let title = tasks.first(where: { $0.id == id })?.title {
            return title
        }
        return String(id.uuidString.prefix(8))
    }
    
    private func formatMinutes(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
    
    private func formatWeekdays(_ days: [Int]) -> String {
        let names = ["", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return days
            .filter { $0 >= 1 && $0 <= 7 }
            .map { names[$0] }
            .joined(separator: ", ")
    }
}
