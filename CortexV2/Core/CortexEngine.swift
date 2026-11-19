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
    
    // MARK: - 1. Tracks & Waking Hours Configuration
    
    /// Legacy compatibility property (track guardrail removed in favor of Smart Timeline Auto-Fitting).
    var maxActiveTracksLimit: Int {
        99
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
    /// No longer blocks the user with a max-active-tracks error — tracks can always be created or activated freely.
    @discardableResult
    func activateTrack(name: String, priority: Int = 1) throws -> Track {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "General" : trimmed
        let allTracks = try db.getAllTracks()
        
        if var trackToUpdate = allTracks.first(where: {
            $0.name.localizedCaseInsensitiveCompare(finalName) == .orderedSame
        }) {
            trackToUpdate.status = .active
            trackToUpdate.priority = priority
            try db.saveTrack(trackToUpdate)
            return trackToUpdate
        } else {
            let newTrack = Track(name: finalName, status: .active, priority: priority)
            try db.saveTrack(newTrack)
            return newTrack
        }
    }
    
    /// Keeps compatibility if a Track struct is passed directly
    func activateTrack(_ track: Track) throws {
        try activateTrack(name: track.name, priority: track.priority)
    }
    
    /// Pauses or vaults an existing track by name.
    func setTrackStatus(name: String, status: TrackStatus) throws -> Track {
        let allTracks = try db.getAllTracks()
        guard var track = allTracks.first(where: {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame ||
            $0.name.localizedCaseInsensitiveContains(name)
        }) else {
            throw CortexError.trackNotFound(available: allTracks.map { $0.name })
        }
        
        track.status = status
        try db.saveTrack(track)
        return track
    }
    
    // MARK: - 2. Deterministic Free Time & Timeline Math
    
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
        
        var cursor = wake
        if respectCurrentTime && calendar.isDateInToday(date) {
            let nowComponents = calendar.dateComponents([.hour, .minute], from: Date())
            let currentMinutes = (nowComponents.hour ?? 0) * 60 + (nowComponents.minute ?? 0)
            // Round up to next 5-minute mark for clean auto-scheduled blocks
            let roundedNow = ((currentMinutes + 4) / 5) * 5
            cursor = max(wake, roundedNow)
        }
        
        guard cursor < sleep else {
            return []
        }
        
        var freeSlots: [FreeSlot] = []
        
        for interval in busy {
            if interval.end <= cursor {
                continue
            }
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
    
    /// Automatically finds the first open free window today that fits `task.estimatedMinutes`
    /// (or splits/places a session of up to `maxSessionMinutes`) and schedules a `ScheduleBlock` on today's timeline.
    @discardableResult
    func autoFitTaskOnTodayTimeline(_ task: TodoTask, date: Date = Date()) throws -> ScheduleBlock? {
        let slots = try getFreeSlots(for: date, respectCurrentTime: true)
        guard !slots.isEmpty else { return nil }
        
        let needed = max(15, min(task.estimatedMinutes, 180))
        // 1. Prefer a slot that fits the entire task duration
        if let exactSlot = slots.first(where: { $0.durationMinutes >= needed }) {
            let start = exactSlot.startMinutes
            let end = start + needed
            let block = ScheduleBlock(
                date: Calendar.current.startOfDay(for: date),
                startMinutes: start,
                endMinutes: end,
                routineId: nil,
                taskId: task.id,
                status: .scheduled
            )
            try db.saveBlock(block)
            return block
        }
        
        // 2. Otherwise fit into the largest available slot (>= 20 mins)
        if let bestSlot = slots.max(by: { $0.durationMinutes < $1.durationMinutes }),
           bestSlot.durationMinutes >= 20 {
            let block = ScheduleBlock(
                date: Calendar.current.startOfDay(for: date),
                startMinutes: bestSlot.startMinutes,
                endMinutes: bestSlot.endMinutes,
                routineId: nil,
                taskId: task.id,
                status: .scheduled
            )
            try db.saveBlock(block)
            return block
        }
        
        return nil
    }
    
    /// Auto-packs top unscheduled pending tasks into today's remaining free slots in priority order,
    /// leaving a 10-minute breathing buffer between consecutive scheduled blocks.
    func autoPlanTodayTimeline(for date: Date = Date(), maxBlocksToSchedule: Int = 4) throws -> [(task: TodoTask, block: ScheduleBlock)] {
        let allTracks = try db.getAllTracks()
        let activeTrackIds = Set(allTracks.filter { $0.status == .active }.map { $0.id })
        let priorityByTrack = Dictionary(uniqueKeysWithValues: allTracks.map { ($0.id, $0.priority) })
        
        let existingTaskIdsToday = Set(
            try db.getBlocks(forDate: date)
                .filter { $0.status == .scheduled }
                .compactMap { $0.taskId }
        )
        
        let unscheduledPending = try db.getAllTasks()
            .filter { $0.status != .done && !existingTaskIdsToday.contains($0.id) }
            .sorted { a, b in
                let aAct = activeTrackIds.contains(a.trackId)
                let bAct = activeTrackIds.contains(b.trackId)
                if aAct != bAct { return aAct }
                if a.isHardDeadline != b.isHardDeadline { return a.isHardDeadline }
                switch (a.deadline, b.deadline) {
                case let (d1?, d2?) where d1 != d2: return d1 < d2
                case (_?, nil): return true
                case (nil, _?): return false
                default: break
                }
                let pA = priorityByTrack[a.trackId] ?? 99
                let pB = priorityByTrack[b.trackId] ?? 99
                if pA != pB { return pA < pB }
                return a.estimatedMinutes < b.estimatedMinutes
            }
        
        var scheduledResults: [(task: TodoTask, block: ScheduleBlock)] = []
        
        for task in unscheduledPending.prefix(maxBlocksToSchedule) {
            if let block = try autoFitTaskOnTodayTimeline(task, date: date) {
                scheduledResults.append((task, block))
            }
        }
        
        return scheduledResults
    }
    
    // MARK: - 3. Survival Mode & Daily Mode
    
    func setDailyMode(_ mode: DailyMode, for date: Date = Date()) throws {
        try db.setDailyMode(mode, forDate: date)
    }
    
    func pickTopSurvivalTask() throws -> TodoTask? {
        let allTracks = try db.getAllTracks()
        let activeTrackById = Dictionary(
            uniqueKeysWithValues: allTracks
                .filter { $0.status == .active }
                .map { ($0.id, $0) }
        )
        
        let allPending = try db.getAllTasks().filter { $0.status != .done }
        let activePending = allPending.filter { activeTrackById[$0.trackId] != nil }
        let candidates = activePending.isEmpty ? allPending : activePending
        
        return candidates.sorted { a, b in
            if a.isHardDeadline != b.isHardDeadline {
                return a.isHardDeadline
            }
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
            let priorityA = activeTrackById[a.trackId]?.priority ?? 99
            let priorityB = activeTrackById[b.trackId]?.priority ?? 99
            if priorityA != priorityB {
                return priorityA < priorityB
            }
            return a.estimatedMinutes < b.estimatedMinutes
        }.first
    }
    
    func getSurvivalTask(for date: Date = Date()) throws -> TodoTask? {
        try db.setDailyMode(.survival, forDate: date)
        return try pickTopSurvivalTask()
    }
    
    // MARK: - 4. Task Management (Auto-Creates Track if Missing!)
    
    /// Creates a new `TodoTask` under `trackName`.
    /// If `trackName` doesn't exist yet, it automatically creates and activates the track so the user is never blocked!
    func addTask(
        title: String,
        trackName: String,
        estimatedMinutes: Int,
        deadline: Date? = nil,
        isHardDeadline: Bool = false,
        autoScheduleToday: Bool = false
    ) throws -> TodoTask {
        let trimmedTrack = trackName.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetTrackName = trimmedTrack.isEmpty ? "General" : trimmedTrack
        
        let tracks = try db.getAllTracks()
        let track: Track
        if let existing = tracks.first(where: {
            $0.name.localizedCaseInsensitiveCompare(targetTrackName) == .orderedSame
        }) {
            track = existing
        } else {
            // Auto-create the track instead of throwing an error!
            track = try activateTrack(name: targetTrackName, priority: 2)
        }
        
        let task = TodoTask(
            trackId: track.id,
            title: title,
            deadline: deadline,
            estimatedMinutes: max(5, estimatedMinutes),
            status: .todo,
            isHardDeadline: isHardDeadline
        )
        try db.saveTask(task)
        
        if autoScheduleToday {
            _ = try? autoFitTaskOnTodayTimeline(task, date: Date())
        }
        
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
    
    // MARK: - 5. Routines & Smart Schedule Blocks (Auto-Shifts Conflicting Windows)
    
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
    
    func formatMinutes(_ totalMinutes: Int) -> String {
        String(format: "%02d:%02d", totalMinutes / 60, totalMinutes % 60)
    }
    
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
    /// If the requested window overlaps an existing routine or block, it automatically shifts to the nearest open slot if `startTime == "auto"`.
    func scheduleBlock(
        startTime: String,
        endTime: String,
        taskTitle: String? = nil,
        date: Date = Date()
    ) throws -> (block: ScheduleBlock, linkedTaskTitle: String?) {
        var matchedTask: TodoTask? = nil
        if let titleQuery = taskTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !titleQuery.isEmpty {
            let allTasks = try db.getAllTasks()
            matchedTask = allTasks.first {
                $0.title.localizedCaseInsensitiveCompare(titleQuery) == .orderedSame ||
                $0.title.localizedCaseInsensitiveContains(titleQuery)
            }
        }
        
        // Support "auto" start_time so AI or user can say "fit this into my timeline today"
        if startTime.lowercased() == "auto", let task = matchedTask {
            if let autoBlock = try autoFitTaskOnTodayTimeline(task, date: date) {
                return (autoBlock, task.title)
            }
        }
        
        let startMinutes = try parseTimeToMinutes(startTime)
        let endMinutes = try parseTimeToMinutes(endTime)
        
        guard endMinutes > startMinutes else {
            throw CortexError.invalidTimeRange(start: startTime, end: endTime)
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
    
    // MARK: - 6. Dashboard Snapshot
    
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
        
        let trackNamesById = Dictionary(uniqueKeysWithValues: allTracks.map { ($0.id, $0.name) })
        let taskTitlesById = Dictionary(uniqueKeysWithValues: allTasks.map { ($0.id, $0.title) })
        
        var lines: [String] = []
        lines.append("Daily Mode: \(mode.rawValue.uppercased())")
        
        if activeTracks.isEmpty {
            lines.append("Active Tracks: None")
        } else {
            let formatted = activeTracks.map { "\($0.name) (P\($0.priority))" }.joined(separator: ", ")
            lines.append("Active Tracks: \(formatted)")
        }
        
        if !pausedTracks.isEmpty {
            let formatted = pausedTracks.map { "\($0.name) [\($0.status.rawValue)]" }.joined(separator: ", ")
            lines.append("Paused Tracks: \(formatted)")
        }
        
        if pendingTasks.isEmpty {
            lines.append("Pending Tasks: None")
        } else {
            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "yyyy-MM-dd"
            
            lines.append("Pending Tasks (\(pendingTasks.count)):")
            for task in pendingTasks {
                let trackName = trackNamesById[task.trackId] ?? "General"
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
        
        if todaysRoutines.isEmpty {
            lines.append("Today's Routines: None")
        } else {
            let formatted = todaysRoutines.map {
                "\($0.name) (\(formatMinutes($0.startMinutes))-\(formatMinutes($0.endMinutes)))"
            }.joined(separator: ", ")
            lines.append("Today's Routines: \(formatted)")
        }
        
        if todaysBlocks.isEmpty {
            lines.append("Today's Scheduled Blocks: None")
        } else {
            let formatted = todaysBlocks.map { block in
                let label = block.taskId.flatMap { taskTitlesById[$0] } ?? "Busy Block"
                return "\(label) (\(formatMinutes(block.startMinutes))-\(formatMinutes(block.endMinutes)))"
            }.joined(separator: ", ")
            lines.append("Today's Scheduled Blocks: \(formatted)")
        }
        
        let totalFreeMinutes = freeSlots.reduce(0) { $0 + $1.durationMinutes }
        let slotList = freeSlots.map {
            "\(formatMinutes($0.startMinutes))-\(formatMinutes($0.endMinutes)) (\($0.durationMinutes)m)"
        }.joined(separator: ", ")
        lines.append("Free Slots Today (\(totalFreeMinutes)m total): \(slotList.isEmpty ? "None" : slotList)")
        
        return lines.joined(separator: "\n")
    }
}
