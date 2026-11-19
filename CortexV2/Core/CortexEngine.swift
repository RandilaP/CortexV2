//
//  CortexEngine.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation

enum CortexError: Error {
    case maxActiveTracksReached(limit: Int, current: [Track])
    case trackNotFound(available: [String])
    case invalidTimeFormat(value: String)
    case invalidTimeRange(start: String, end: String)
}

struct FreeSlot: Codable {
    let startMinutes: Int
    let endMinutes: Int
    
    var durationMinutes: Int {
        endMinutes - startMinutes
    }
}

final class CortexEngine {
    private let db: AppDatabase
    
    init(db: AppDatabase = .shared) {
        self.db = db
    }
    
    // MARK: - 1. Configurable Max Active Tracks Guardrail
    
    /// Reads the user's configured max active tracks limit from Settings (defaults to 2).
    var maxActiveTracksLimit: Int {
        let saved = UserDefaults.standard.integer(forKey: "max_active_tracks")
        return saved > 0 ? saved : 2
    }
    
    /// Reads the user's configured wake time in minutes from midnight (defaults to 420 = 07:00).
    var configuredWakeMinutes: Int {
        let saved = UserDefaults.standard.integer(forKey: "wake_minutes")
        return saved > 0 ? saved : 420
    }
    
    /// Reads the user's configured sleep time in minutes from midnight (defaults to 1380 = 23:00).
    var configuredSleepMinutes: Int {
        let saved = UserDefaults.standard.integer(forKey: "sleep_minutes")
        return saved > 0 ? saved : 1380
    }
    
    /// Activates an existing track by name, or creates a new one if it doesn't exist yet.
    /// Enforces the user's `maxActiveTracksLimit` guardrail.
    func activateTrack(name: String, priority: Int = 1) throws {
        let allTracks = try db.getAllTracks()
        let activeTracks = allTracks.filter { $0.status == .active }
        let limit = maxActiveTracksLimit
        
        // Check if a track with this name already exists (case-insensitive)
        let existingTrack = allTracks.first {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        
        // If we already hit the active track limit, and the track we want isn't already one of them, block it!
        let isAlreadyActive = existingTrack?.status == .active
        if activeTracks.count >= limit && !isAlreadyActive {
            throw CortexError.maxActiveTracksReached(limit: limit, current: activeTracks)
        }
        
        if var trackToUpdate = existingTrack {
            trackToUpdate.status = .active
            trackToUpdate.priority = priority
            try db.saveTrack(trackToUpdate)
        } else {
            let newTrack = Track(name: name, status: .active, priority: priority)
            try db.saveTrack(newTrack)
        }
    }
    
    /// Keeps compatibility if a Track struct is passed directly
    func activateTrack(_ track: Track) throws {
        try activateTrack(name: track.name, priority: track.priority)
    }
    
    /// Pauses or vaults an existing track by name so another track can be activated.
    func setTrackStatus(name: String, status: TrackStatus) throws -> Track {
        let allTracks = try db.getAllTracks()
        guard var track = allTracks.first(where: {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }) else {
            throw CortexError.trackNotFound(available: allTracks.map { $0.name })
        }
        
        track.status = status
        try db.saveTrack(track)
        return track
    }
    
    // MARK: - 2. Deterministic Free Time Math
    
    func getFreeSlots(
        for date: Date,
        wakeMinutes: Int? = nil,
        sleepMinutes: Int? = nil,
        respectCurrentTime: Bool = true
    ) throws -> [FreeSlot] {
        let calendar = Calendar.current
        let wake = wakeMinutes ?? configuredWakeMinutes
        let sleep = sleepMinutes ?? configuredSleepMinutes
        
        let weekday = calendar.component(.weekday, from: date)
        let routines = try db.getRoutines(forWeekday: weekday)
        // Only active scheduled blocks count as busy; completed/skipped blocks free the time back up!
        let blocks = try db.getBlocks(forDate: date).filter { $0.status == .scheduled }
        
        var busy: [(start: Int, end: Int)] = []
        busy += routines.map { ($0.startMinutes, $0.endMinutes) }
        busy += blocks.map { ($0.startMinutes, $0.endMinutes) }
        busy.sort { $0.start < $1.start }
        
        // Start from wake time, OR from the current time of day if calculating remaining slots for today
        var cursor = wake
        if respectCurrentTime && calendar.isDateInToday(date) {
            let nowComponents = calendar.dateComponents([.hour, .minute], from: Date())
            let currentMinutes = (nowComponents.hour ?? 0) * 60 + (nowComponents.minute ?? 0)
            cursor = max(wake, currentMinutes)
        }
        
        // If it is already past sleep time today, there are no free slots left
        guard cursor < sleep else {
            return []
        }
        
        var freeSlots: [FreeSlot] = []
        
        for interval in busy {
            // Skip any busy interval that already ended before our cursor
            if interval.end <= cursor {
                continue
            }
            // Stop if this busy interval starts at or after sleep time
            if interval.start >= sleep {
                break
            }
            
            let slotEnd = min(interval.start, sleep)
            if slotEnd > cursor {
                freeSlots.append(FreeSlot(startMinutes: cursor, endMinutes: slotEnd))
            }
            cursor = max(cursor, interval.end)
            if cursor >= sleep { break }
        }
        
        if cursor < sleep {
            freeSlots.append(FreeSlot(startMinutes: cursor, endMinutes: sleep))
        }
        
        return freeSlots
    }
    
    // MARK: - 3. Survival Mode & Daily Mode
    
    /// Switches the day's mode between `.normal` and `.survival`.
    func setDailyMode(_ mode: DailyMode, for date: Date = Date()) throws {
        try db.setDailyMode(mode, forDate: date)
    }
    
    /// Picks the single highest-priority pending task from active tracks (without changing the mode in SQLite).
    func pickTopSurvivalTask() throws -> TodoTask? {
        let allTracks = try db.getAllTracks()
        let activeTrackById = Dictionary(
            uniqueKeysWithValues: allTracks
                .filter { $0.status == .active }
                .map { ($0.id, $0) }
        )
        
        let allPending = try db.getAllTasks().filter { $0.status != .done }
        
        // Prefer tasks belonging to ACTIVE tracks; only fall back to all pending if no active track has tasks
        let activePending = allPending.filter { activeTrackById[$0.trackId] != nil }
        let candidates = activePending.isEmpty ? allPending : activePending
        
        return candidates.sorted { a, b in
            // 1. Hard deadlines always come first
            if a.isHardDeadline != b.isHardDeadline {
                return a.isHardDeadline
            }
            // 2. Earlier deadline comes next
            switch (a.deadline, b.deadline) {
            case let (d1?, d2?) where d1 != d2:
                return d1 < d2
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                break
            }
            // 3. Higher track priority (1 is highest, 5 is lowest)
            let priorityA = activeTrackById[a.trackId]?.priority ?? 99
            let priorityB = activeTrackById[b.trackId]?.priority ?? 99
            if priorityA != priorityB {
                return priorityA < priorityB
            }
            // 4. Tie-breaker: shorter task first for quick momentum
            return a.estimatedMinutes < b.estimatedMinutes
        }.first
    }
    
    /// Switches today to `.survival` mode and returns the single most urgent task.
    func getSurvivalTask(for date: Date = Date()) throws -> TodoTask? {
        try db.setDailyMode(.survival, forDate: date)
        return try pickTopSurvivalTask()
    }
    
    // MARK: - 4. Task Management
    
    func addTask(
        title: String,
        trackName: String,
        estimatedMinutes: Int,
        deadline: Date? = nil,
        isHardDeadline: Bool = false
    ) throws -> TodoTask {
        let tracks = try db.getAllTracks()
        guard let track = tracks.first(where: { $0.name.localizedCaseInsensitiveCompare(trackName) == .orderedSame }) else {
            throw CortexError.trackNotFound(available: tracks.map { $0.name })
        }
        
        let task = TodoTask(
            trackId: track.id,
            title: title,
            deadline: deadline,
            estimatedMinutes: estimatedMinutes,
            status: .todo,
            isHardDeadline: isHardDeadline
        )
        try db.saveTask(task)
        return task
    }
    
    func completeTask(title: String) throws -> TodoTask? {
        let pending = try db.getAllTasks().filter { $0.status != .done }
        guard var match = pending.first(where: {
            $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame ||
            $0.title.localizedCaseInsensitiveContains(title)
        }) else {
            return nil
        }
        match.status = .done
        try db.saveTask(match)
        
        // Also mark any scheduled blocks for today linked to this task as completed
        let todaysBlocks = try db.getBlocks(forDate: Date())
        for block in todaysBlocks where block.taskId == match.id {
            try db.updateBlockStatus(id: block.id, status: .completed)
        }
        
        return match
    }
    
    // MARK: - 5. Routines & Schedule Blocks (Time Math Inputs)
    
    /// Converts a 24-hour time string like `"09:30"` into minutes from midnight (`570`).
    func parseTimeToMinutes(_ timeString: String) throws -> Int {
        let trimmed = timeString.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":")
        guard parts.count == 2,
              let hours = Int(parts[0]),
              let minutes = Int(parts[1]),
              (0...23).contains(hours),
              (0...59).contains(minutes) else {
            throw CortexError.invalidTimeFormat(value: timeString)
        }
        return (hours * 60) + minutes
    }
    
    /// Converts minutes from midnight (`570`) back into `"09:30"`.
    func formatMinutes(_ totalMinutes: Int) -> String {
        String(format: "%02d:%02d", totalMinutes / 60, totalMinutes % 60)
    }
    
    /// Adds or updates a recurring weekly Routine (e.g., "Lectures" Mon/Wed/Fri 09:00-12:00).
    /// `daysOfWeek` uses Calendar's 1 = Sunday ... 7 = Saturday convention.
    func addRoutine(
        name: String,
        daysOfWeek: [Int],
        startTime: String,
        endTime: String,
        isMovable: Bool = false
    ) throws -> Routine {
        let startMinutes = try parseTimeToMinutes(startTime)
        let endMinutes = try parseTimeToMinutes(endTime)
        
        guard endMinutes > startMinutes else {
            throw CortexError.invalidTimeRange(start: startTime, end: endTime)
        }
        
        let validDays = Array(Set(daysOfWeek.filter { (1...7).contains($0) })).sorted()
        let finalDays = validDays.isEmpty ? [1, 2, 3, 4, 5, 6, 7] : validDays
        
        let routine = Routine(
            name: name,
            daysOfWeek: finalDays,
            startMinutes: startMinutes,
            endMinutes: endMinutes,
            isMovable: isMovable
        )
        try db.saveRoutine(routine)
        return routine
    }
    
    /// Schedules a specific time block on a date (defaults to today) and optionally links it to a pending task.
    /// Saving a `ScheduleBlock` automatically subtracts that window from `getFreeSlots(for:)`.
    func scheduleBlock(
        startTime: String,
        endTime: String,
        taskTitle: String? = nil,
        date: Date = Date()
    ) throws -> (block: ScheduleBlock, linkedTaskTitle: String?) {
        let startMinutes = try parseTimeToMinutes(startTime)
        let endMinutes = try parseTimeToMinutes(endTime)
        
        guard endMinutes > startMinutes else {
            throw CortexError.invalidTimeRange(start: startTime, end: endTime)
        }
        
        var matchedTask: TodoTask? = nil
        if let titleQuery = taskTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !titleQuery.isEmpty {
            let allTasks = try db.getAllTasks()
            matchedTask = allTasks.first {
                $0.title.localizedCaseInsensitiveCompare(titleQuery) == .orderedSame ||
                $0.title.localizedCaseInsensitiveContains(titleQuery)
            }
        }
        
        let normalizedDate = Calendar.current.startOfDay(for: date)
        let block = ScheduleBlock(
            date: normalizedDate,
            startMinutes: startMinutes,
            endMinutes: endMinutes,
            routineId: nil,
            taskId: matchedTask?.id,
            status: .scheduled
        )
        try db.saveBlock(block)
        return (block, matchedTask?.title)
    }
    
    // MARK: - 6. Dashboard Snapshot (For Gemini's Context)
    
    /// Builds a plain-text summary of the user's current tracks, pending tasks, mode, and free slots
    /// so Gemini can see what is currently in SQLite before or during a conversation.
    func getDashboardSnapshot(for date: Date = Date()) throws -> String {
        let mode = try db.getDailyState(forDate: date)?.mode ?? .normal
        let allTracks = try db.getAllTracks()
        let activeTracks = allTracks.filter { $0.status == .active }
        let pausedTracks = allTracks.filter { $0.status != .active }
        let allTasks = try db.getAllTasks()
        let pendingTasks = allTasks.filter { $0.status != .done }
        let weekday = Calendar.current.component(.weekday, from: date)
        let todaysRoutines = try db.getRoutines(forWeekday: weekday)
        let todaysBlocks = try db.getBlocks(forDate: date)
        let freeSlots = try getFreeSlots(for: date)
        
        // Map UUIDs to human-readable names
        let trackNamesById = Dictionary(uniqueKeysWithValues: allTracks.map { ($0.id, $0.name) })
        let taskTitlesById = Dictionary(uniqueKeysWithValues: allTasks.map { ($0.id, $0.title) })
        
        var lines: [String] = []
        let limit = maxActiveTracksLimit
        lines.append("Daily Mode: \(mode.rawValue.uppercased())")
        
        // Active Tracks
        if activeTracks.isEmpty {
            lines.append("Active Tracks (0/\(limit)): None")
        } else {
            let formatted = activeTracks.map { "\($0.name) (P\($0.priority))" }.joined(separator: ", ")
            lines.append("Active Tracks (\(activeTracks.count)/\(limit)): \(formatted)")
        }
        
        // Paused Tracks
        if !pausedTracks.isEmpty {
            let formatted = pausedTracks.map { "\($0.name) [\($0.status.rawValue)]" }.joined(separator: ", ")
            lines.append("Paused/Vaulted Tracks: \(formatted)")
        }
        
        // Pending Tasks
        if pendingTasks.isEmpty {
            lines.append("Pending Tasks: None")
        } else {
            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "yyyy-MM-dd"
            
            lines.append("Pending Tasks (\(pendingTasks.count)):")
            for task in pendingTasks {
                let trackName = trackNamesById[task.trackId] ?? "Unknown Track"
                var details = "[\(trackName)] \(task.title) (\(task.estimatedMinutes)m)"
                if let deadline = task.deadline {
                    details += ", due \(dateFormatter.string(from: deadline))"
                }
                if task.isHardDeadline {
                    details += " [HARD DEADLINE]"
                }
                lines.append("- \(details)")
            }
        }
        
        // Today's Routines
        if todaysRoutines.isEmpty {
            lines.append("Today's Routines: None")
        } else {
            let formatted = todaysRoutines.map {
                "\($0.name) (\(formatMinutes($0.startMinutes))-\(formatMinutes($0.endMinutes)))"
            }.joined(separator: ", ")
            lines.append("Today's Routines: \(formatted)")
        }
        
        // Today's Scheduled Blocks
        if todaysBlocks.isEmpty {
            lines.append("Today's Scheduled Blocks: None")
        } else {
            let formatted = todaysBlocks.map { block in
                let label = block.taskId.flatMap { taskTitlesById[$0] } ?? "Busy Block"
                return "\(label) (\(formatMinutes(block.startMinutes))-\(formatMinutes(block.endMinutes)))"
            }.joined(separator: ", ")
            lines.append("Today's Scheduled Blocks: \(formatted)")
        }
        
        // Free Slots Today
        let totalFreeMinutes = freeSlots.reduce(0) { $0 + $1.durationMinutes }
        let slotList = freeSlots.map {
            "\(formatMinutes($0.startMinutes))-\(formatMinutes($0.endMinutes)) (\($0.durationMinutes)m)"
        }.joined(separator: ", ")
        lines.append("Free Slots Today (\(totalFreeMinutes)m total): \(slotList.isEmpty ? "None" : slotList)")
        
        return lines.joined(separator: "\n")
    }
}
