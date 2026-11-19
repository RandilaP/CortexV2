//
//  CortexEngine.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation

enum CortexError: Error {
    case maxActiveTracksReached(current: [Track])
    case trackNotFound(available: [String])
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
    
    // MARK: - 1. Max 2 Active Tracks Guardrail
    
    /// Activates an existing track by name, or creates a new one if it doesn't exist yet.
    /// Enforces the rule that at most 2 tracks can be `.active` at the same time.
    func activateTrack(name: String, priority: Int = 1) throws {
        let allTracks = try db.getAllTracks()
        let activeTracks = allTracks.filter { $0.status == .active }
        
        // Check if a track with this name already exists (case-insensitive)
        let existingTrack = allTracks.first {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        
        // If we already have 2 active tracks, and the track we want isn't already one of them, block it!
        let isAlreadyActive = existingTrack?.status == .active
        if activeTracks.count >= 2 && !isAlreadyActive {
            throw CortexError.maxActiveTracksReached(current: activeTracks)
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
        wakeMinutes: Int = 420,   // 7:00 AM
        sleepMinutes: Int = 1380  // 11:00 PM
    ) throws -> [FreeSlot] {
        let weekday = Calendar.current.component(.weekday, from: date)
        let routines = try db.getRoutines(forWeekday: weekday)
        let blocks = try db.getBlocks(forDate: date)
        
        var busy: [(start: Int, end: Int)] = []
        busy += routines.map { ($0.startMinutes, $0.endMinutes) }
        busy += blocks.map { ($0.startMinutes, $0.endMinutes) }
        busy.sort { $0.start < $1.start }
        
        var freeSlots: [FreeSlot] = []
        var cursor = wakeMinutes
        
        for interval in busy {
            if interval.start > cursor {
                freeSlots.append(FreeSlot(startMinutes: cursor, endMinutes: min(interval.start, sleepMinutes)))
            }
            cursor = max(cursor, interval.end)
            if cursor >= sleepMinutes { break }
        }
        
        if cursor < sleepMinutes {
            freeSlots.append(FreeSlot(startMinutes: cursor, endMinutes: sleepMinutes))
        }
        
        return freeSlots
    }
    
    // MARK: - 3. Survival Mode
    
    func getSurvivalTask(for date: Date = Date()) throws -> TodoTask? {
        try db.setDailyMode(.survival, forDate: date)
        
        let pendingTasks = try db.getAllTasks().filter { $0.status != .done }
        
        return pendingTasks.sorted { a, b in
            if a.isHardDeadline != b.isHardDeadline {
                return a.isHardDeadline
            }
            switch (a.deadline, b.deadline) {
            case let (d1?, d2?): return d1 < d2
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return false
            }
        }.first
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
        return match
    }
    
    // MARK: - 5. Dashboard Snapshot (For Gemini's Context)
    
    /// Builds a plain-text summary of the user's current tracks, pending tasks, mode, and free slots
    /// so Gemini can see what is currently in SQLite before or during a conversation.
    func getDashboardSnapshot(for date: Date = Date()) throws -> String {
        let mode = try db.getDailyState(forDate: date)?.mode ?? .normal
        let allTracks = try db.getAllTracks()
        let activeTracks = allTracks.filter { $0.status == .active }
        let pausedTracks = allTracks.filter { $0.status != .active }
        let pendingTasks = try db.getAllTasks().filter { $0.status != .done }
        let freeSlots = try getFreeSlots(for: date)
        
        // Map track UUIDs to track names so tasks show which track they belong to
        let trackNamesById = Dictionary(uniqueKeysWithValues: allTracks.map { ($0.id, $0.name) })
        
        var lines: [String] = []
        lines.append("Daily Mode: \(mode.rawValue.uppercased())")
        
        // Active Tracks
        if activeTracks.isEmpty {
            lines.append("Active Tracks (0/2): None")
        } else {
            let formatted = activeTracks.map { "\($0.name) (P\($0.priority))" }.joined(separator: ", ")
            lines.append("Active Tracks (\(activeTracks.count)/2): \(formatted)")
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
        
        // Free Slots Today
        let totalFreeMinutes = freeSlots.reduce(0) { $0 + $1.durationMinutes }
        lines.append("Total Free Time Today: \(totalFreeMinutes) mins across \(freeSlots.count) slot(s)")
        
        return lines.joined(separator: "\n")
    }
}
