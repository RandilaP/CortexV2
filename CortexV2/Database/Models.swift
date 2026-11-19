//
//  Models.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import GRDB
import Foundation

enum TrackStatus: String, Codable, DatabaseValueConvertible {
    case active, vault, paused
}

enum TaskStatus: String, Codable, DatabaseValueConvertible {
    case todo, inProgress, done, rolledOver
}

enum DailyMode: String, Codable, DatabaseValueConvertible {
    case normal, survival
}

enum BlockStatus: String, Codable, DatabaseValueConvertible {
    case scheduled, completed, skipped
}

struct Track: FetchableRecord, PersistableRecord, Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var status: TrackStatus
    var priority: Int
}

struct TodoTask: FetchableRecord, PersistableRecord, Codable, Identifiable {
    var id: UUID = UUID()
    var trackId: UUID
    var title: String
    var deadline: Date?
    var estimatedMinutes: Int
    var status: TaskStatus
    var isHardDeadline: Bool
}

struct DailyState: FetchableRecord, PersistableRecord, Codable, Identifiable {
    var id: UUID = UUID()
    var date: Date
    var mode: DailyMode
    var availableMinutes: Int
}

struct Routine: FetchableRecord, PersistableRecord, Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var daysOfWeek: [Int] // 1 = Sun ... 7 = Sat
    var startMinutes: Int // Minutes from midnight (e.g., 420 = 7:00 AM)
    var endMinutes: Int
    var isMovable: Bool
}

struct ScheduleBlock: FetchableRecord, PersistableRecord, Codable, Identifiable {
    var id: UUID = UUID()
    var date: Date
    var startMinutes: Int
    var endMinutes: Int
    var routineId: UUID?
    var taskId: UUID?
    var status: BlockStatus
}

struct Draft: FetchableRecord, PersistableRecord, Codable, Identifiable {
    var id: UUID = UUID()
    var taskId: UUID
    var rawNote: String
    var postDraft: String?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
}
/// Records every Gemini API interaction, tool call, latency, and token usage (`input`, `output`, `thought`, `total`)
/// so you can audit system behavior and token consumption in real time.
struct AIInteractionLog: FetchableRecord, PersistableRecord, Codable, Identifiable {
    var id: UUID = UUID()
    var interactionId: String?
    var model: String
    var userPrompt: String
    var toolCallsSummary: String?
    var responseText: String
    var inputTokens: Int
    var outputTokens: Int
    var thoughtTokens: Int
    var totalTokens: Int
    var latencyMs: Int
    var isError: Bool
    var createdAt: Date = Date()
}


