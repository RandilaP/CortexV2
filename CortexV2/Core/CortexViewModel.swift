//
//  CortexViewModel.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import SwiftUI

/// Represents a single chat bubble in the main window or MenuBar popover.
struct ChatMessage: Identifiable {
    let id = UUID()
    let isUser: Bool
    let text: String
    let timestamp = Date()
    var telemetry: GeminiTurnTelemetry? = nil
}

/// Represents an ordered item on Today's Timetable (either a Routine, a Scheduled Task Block, or a Free Slot).
struct TimetableEntry: Identifiable {
    enum Kind {
        case routine(Routine)
        case block(ScheduleBlock, task: TodoTask?)
        case freeSlot(FreeSlot)
    }
    
    let id = UUID()
    let title: String
    let subtitle: String
    let startMinutes: Int
    let endMinutes: Int
    let kind: Kind
    
    var durationMinutes: Int {
        endMinutes - startMinutes
    }
    
    /// Checks if the given minutes-from-midnight falls inside this timetable entry's window.
    func isCurrent(at currentMinutes: Int) -> Bool {
        currentMinutes >= startMinutes && currentMinutes < endMinutes
    }
    
    /// Progress from 0.0 to 1.0 through this time block at `currentMinutes`.
    func progress(at currentMinutes: Int) -> Double {
        guard durationMinutes > 0 else { return 0 }
        let elapsed = Double(currentMinutes - startMinutes)
        return min(max(elapsed / Double(durationMinutes), 0.0), 1.0)
    }
}

/// Shared `@Observable` ViewModel that powers both the Main Dashboard Window and the macOS MenuBar Extra.
/// Because both scenes share this single instance, chatting in the MenuBar immediately updates the Dashboard!
@MainActor
@Observable
final class CortexViewModel {
    // MARK: - Services
    
    let gemini = GeminiService()
    let engine = CortexEngine()
    let db = AppDatabase.shared
    
    // MARK: - Live Dashboard State
    
    var activeTracks: [Track] = []
    var pausedTracks: [Track] = []
    var todaysRoutines: [Routine] = []
    var todaysBlocks: [ScheduleBlock] = []
    var allTasksById: [UUID: TodoTask] = [:]
    var freeSlots: [FreeSlot] = []
    var orderedPendingTasks: [TodoTask] = []
    var survivalTask: TodoTask? = nil
    var dailyMode: DailyMode = .normal
    var currentMinutesFromMidnight: Int = 0
    
    // MARK: - Token & Telemetry Logs State
    
    var interactionLogs: [AIInteractionLog] = []
    
    var totalInputTokensUsed: Int {
        interactionLogs.reduce(0) { $0 + $1.inputTokens }
    }
    
    var totalOutputTokensUsed: Int {
        interactionLogs.reduce(0) { $0 + $1.outputTokens }
    }
    
    var totalThoughtTokensUsed: Int {
        interactionLogs.reduce(0) { $0 + $1.thoughtTokens }
    }
    
    var totalTokensUsed: Int {
        interactionLogs.reduce(0) { $0 + $1.totalTokens }
    }
    
    // MARK: - Shared Chat State
    
    var messages: [ChatMessage] = [
        ChatMessage(isUser: false, text: "Cortex online. Ask me to plan your day, add tasks, or block time.")
    ]
    var inputText: String = ""
    var isSending: Bool = false
    
    init() {
        refreshDashboard()
    }
    
    // MARK: - Computed Properties for the Timetable & Active Now Widget
    
    /// Combines today's Routines and Scheduled Blocks into a single chronological timetable.
    var orderedTimetable: [TimetableEntry] {
        var entries: [TimetableEntry] = []
        
        for routine in todaysRoutines {
            entries.append(
                TimetableEntry(
                    title: routine.name,
                    subtitle: "Recurring Routine",
                    startMinutes: routine.startMinutes,
                    endMinutes: routine.endMinutes,
                    kind: .routine(routine)
                )
            )
        }
        
        for block in todaysBlocks {
            // Skip blocks whose linked task has already been completed!
            if let taskId = block.taskId,
               let linkedTask = allTasksById[taskId],
               linkedTask.status == .done {
                continue
            }
            if block.status == .completed {
                continue
            }
            
            let linkedTask = block.taskId.flatMap { allTasksById[$0] }
            let trackName = linkedTask.flatMap { task in
                (activeTracks + pausedTracks).first(where: { $0.id == task.trackId })?.name
            }
            entries.append(
                TimetableEntry(
                    title: linkedTask?.title ?? "Scheduled Focus Block",
                    subtitle: trackName ?? "Time Block",
                    startMinutes: block.startMinutes,
                    endMinutes: block.endMinutes,
                    kind: .block(block, task: linkedTask)
                )
            )
        }
        
        return entries.sorted { $0.startMinutes < $1.startMinutes }
    }
    
    /// Returns the timetable entry (routine or scheduled block) happening at this exact minute, if any.
    /// If nothing is scheduled for the current minute, this returns `nil` (meaning you are in Free Time!).
    var currentActiveTimetableEntry: TimetableEntry? {
        orderedTimetable.first { $0.isCurrent(at: currentMinutesFromMidnight) }
    }
    
    /// Returns the next upcoming timetable entry today if nothing is scheduled at this exact minute.
    var nextUpcomingTimetableEntry: TimetableEntry? {
        orderedTimetable.first { $0.startMinutes > currentMinutesFromMidnight }
    }
    
    /// Returns the free slot happening at this exact minute (when no routine or block is currently scheduled).
    var currentActiveFreeSlot: FreeSlot? {
        freeSlots.first {
            currentMinutesFromMidnight >= $0.startMinutes && currentMinutesFromMidnight < $0.endMinutes
        }
    }
    
    /// Returns a task ONLY if it is explicitly scheduled in a time block happening right now,
    /// OR if you explicitly turned on Survival Mode.
    /// During normal unscheduled Free Time, this returns `nil` so completing a task doesn't auto-force the next task!
    var currentActiveTask: TodoTask? {
        if let activeEntry = currentActiveTimetableEntry,
           case .block(_, let task?) = activeEntry.kind,
           task.status != .done {
            return task
        }
        if dailyMode == .survival {
            return survivalTask
        }
        return nil
    }
    
    /// A short 1-line summary of what is active right now (used in the MenuBar pill and top bar).
    var activeStatusSummary: String {
        if let activeEntry = currentActiveTimetableEntry {
            return activeEntry.title
        }
        if dailyMode == .survival, let survivalTask {
            return "Survival: \(survivalTask.title)"
        }
        return "Free Time"
    }
    
    /// Returns the tasks to show based on Normal vs Survival Mode.
    var visibleTodoList: [TodoTask] {
        if dailyMode == .survival {
            if let survivalTask { return [survivalTask] }
            return []
        }
        return orderedPendingTasks
    }
    
    var totalFreeMinutesToday: Int {
        freeSlots.reduce(0) { $0 + $1.durationMinutes }
    }
    
    // MARK: - Actions
    
    func sendMessage() {
        let prompt = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isSending else { return }
        
        messages.append(ChatMessage(isUser: true, text: prompt))
        inputText = ""
        isSending = true
        
        Task {
            do {
                let result = try await gemini.sendMessageWithTelemetry(prompt)
                messages.append(
                    ChatMessage(
                        isUser: false,
                        text: result.reply,
                        telemetry: result.telemetry
                    )
                )
                isSending = false
                refreshDashboard()
            } catch {
                messages.append(ChatMessage(isUser: false, text: "Error: \(error.localizedDescription)"))
                isSending = false
                refreshDashboard()
            }
        }
    }
    
    func sendQuickPrompt(_ prompt: String) {
        inputText = prompt
        sendMessage()
    }
    
    func resetChat() {
        gemini.resetConversation()
        messages = [
            ChatMessage(isUser: false, text: "Conversation memory cleared. What's next?")
        ]
    }
    
    func refreshDashboard() {
        do {
            let now = Date()
            let calendar = Calendar.current
            let weekday = calendar.component(.weekday, from: now)
            let comp = calendar.dateComponents([.hour, .minute], from: now)
            currentMinutesFromMidnight = (comp.hour ?? 0) * 60 + (comp.minute ?? 0)
            
            let allTracks = try db.getAllTracks()
            activeTracks = allTracks.filter { $0.status == .active }.sorted { $0.priority < $1.priority }
            pausedTracks = allTracks.filter { $0.status != .active }
            
            let trackPriorityMap = Dictionary(uniqueKeysWithValues: allTracks.map { ($0.id, $0.priority) })
            let activeTrackIds = Set(activeTracks.map { $0.id })
            
            let allTasks = try db.getAllTasks()
            allTasksById = Dictionary(uniqueKeysWithValues: allTasks.map { ($0.id, $0) })
            
            // Sort pending tasks in strict execution order:
            // 1. Active track tasks before paused track tasks
            // 2. Hard deadlines first
            // 3. Earliest deadline first
            // 4. Highest track priority (1 -> 5)
            orderedPendingTasks = allTasks
                .filter { $0.status != .done }
                .sorted { a, b in
                    let aActive = activeTrackIds.contains(a.trackId)
                    let bActive = activeTrackIds.contains(b.trackId)
                    if aActive != bActive { return aActive }
                    if a.isHardDeadline != b.isHardDeadline { return a.isHardDeadline }
                    switch (a.deadline, b.deadline) {
                    case let (d1?, d2?) where d1 != d2: return d1 < d2
                    case (_?, nil): return true
                    case (nil, _?): return false
                    default: break
                    }
                    let pA = trackPriorityMap[a.trackId] ?? 99
                    let pB = trackPriorityMap[b.trackId] ?? 99
                    if pA != pB { return pA < pB }
                    return a.estimatedMinutes < b.estimatedMinutes
                }
            
            todaysRoutines = try db.getRoutines(forWeekday: weekday)
            todaysBlocks = try db.getBlocks(forDate: now)
            freeSlots = try engine.getFreeSlots(for: now)
            dailyMode = try db.getDailyState(forDate: now)?.mode ?? .normal
            survivalTask = try engine.pickTopSurvivalTask()
            interactionLogs = (try? db.getAllInteractionLogs()) ?? []
        } catch {
            print("Dashboard refresh error:", error)
        }
    }
    
    func toggleDailyMode() {
        let nextMode: DailyMode = (dailyMode == .normal) ? .survival : .normal
        try? db.setDailyMode(nextMode, forDate: Date())
        refreshDashboard()
    }
    
    func pauseTrack(_ track: Track) {
        _ = try? engine.setTrackStatus(name: track.name, status: .paused)
        refreshDashboard()
    }
    
    func activateTrack(_ track: Track, maxLimit: Int) {
        do {
            try engine.activateTrack(track)
            refreshDashboard()
        } catch {
            messages.append(
                ChatMessage(
                    isUser: false,
                    text: "Can't activate '\(track.name)' — max \(maxLimit) active tracks reached. Pause one first!"
                )
            )
        }
    }
    
    func completeTask(_ task: TodoTask) {
        try? db.updateTaskStatus(id: task.id, status: .done)
        // Also mark any today's schedule block linked to this task as completed so that time returns to Free Time
        for block in todaysBlocks where block.taskId == task.id {
            try? db.updateBlockStatus(id: block.id, status: .completed)
        }
        refreshDashboard()
    }
    
    func deleteBlock(_ block: ScheduleBlock) {
        try? db.deleteBlock(block)
        refreshDashboard()
    }
    
    // MARK: - Direct UI Creation & Editing Actions (For Dashboard Buttons)
    
    func createTrackFromUI(name: String, priority: Int) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try engine.activateTrack(name: trimmed, priority: priority)
        refreshDashboard()
    }
    
    func createTaskFromUI(
        title: String,
        trackName: String,
        estimatedMinutes: Int,
        hasDeadline: Bool,
        deadline: Date,
        isHardDeadline: Bool
    ) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trackName.isEmpty else { return }
        _ = try engine.addTask(
            title: trimmed,
            trackName: trackName,
            estimatedMinutes: estimatedMinutes,
            deadline: hasDeadline ? deadline : nil,
            isHardDeadline: isHardDeadline
        )
        refreshDashboard()
    }
    
    func createBlockFromUI(
        startTime: String,
        endTime: String,
        taskTitle: String?
    ) throws {
        _ = try engine.scheduleBlock(
            startTime: startTime,
            endTime: endTime,
            taskTitle: taskTitle,
            date: Date()
        )
        refreshDashboard()
    }
    
    func deleteTask(_ task: TodoTask) {
        try? db.deleteTask(task)
        refreshDashboard()
    }
    
    func deleteTrack(_ track: Track) {
        try? db.deleteTrack(track)
        refreshDashboard()
    }
    
    func clearLogs() {
        try? db.clearAllInteractionLogs()
        refreshDashboard()
    }
    
    func trackName(for trackId: UUID) -> String {
        (activeTracks + pausedTracks).first(where: { $0.id == trackId })?.name ?? "Track"
    }
    
    static func formatTimeRange(start: Int, end: Int) -> String {
        String(format: "%02d:%02d – %02d:%02d", start / 60, start % 60, end / 60, end % 60)
    }
    
    static func formatMinutes(_ mins: Int) -> String {
        String(format: "%02d:%02d", mins / 60, mins % 60)
    }
}
